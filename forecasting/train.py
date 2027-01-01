"""
forecasting/train.py
--------------------
Learns, once a day, how likely a station is to run out of bikes within an hour.

dbt prepares the examples (ml_training_examples). This script fits a logistic
regression, measures it on days it has not seen, and saves the coefficients.
The live forecast is then computed in SQL (mart_empty_forecast), so the job
that runs every 15 minutes needs no machine learning library.

A model that does not beat the simple rule is not published: the script fails
and the previous coefficients stay in place.

    python -m forecasting.train                  # train, check and publish
    python -m forecasting.train --evaluate-only  # only print the results
"""

import logging
import os
import sys
from datetime import datetime, timezone

import numpy as np
import pandas as pd
from google.cloud import bigquery
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, brier_score_loss
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

logging.basicConfig(level=logging.INFO, format="%(asctime)s | %(levelname)s | %(message)s")
logger = logging.getLogger(__name__)

DATASET = os.environ.get("BQ_MARTS_DATASET", "ecobici_dev_marts_marts")
FEATURE_PREFIX = "f_"
STATIONS_A_CREW_CAN_VISIT = 20
ALERT_PROBABILITY = 0.4        # same value as forecast_alert_probability in dbt
MAX_CALIBRATION_GAP = 0.05     # average forecast vs share that really ran out


class ModelRejectedError(RuntimeError):
    """The new model is not good enough to replace the current one."""


def fit(examples: pd.DataFrame, features: list[str]):
    model = make_pipeline(StandardScaler(), LogisticRegression(max_iter=500))
    return model.fit(examples[features], examples["ran_out"])


def to_coefficients(model, features: list[str]) -> dict[str, float]:
    """Undoes the scaling, so SQL can use the features exactly as they are."""
    scaler, regression = model[0], model[-1]
    weights = regression.coef_[0] / scaler.scale_
    intercept = regression.intercept_[0] - (weights * scaler.mean_).sum()
    return {"intercept": float(intercept), **{f: float(w) for f, w in zip(features, weights)}}


def precision_at_top(examples: pd.DataFrame, score: np.ndarray, k: int) -> float:
    """Of the k stations ranked highest at each poll, the share that ran out."""
    ranked = examples.assign(score=score).sort_values("score", ascending=False, kind="stable")
    return float(ranked.groupby("ingested_at_utc").head(k)["ran_out"].mean())


def evaluate(holdout: pd.DataFrame, probability: np.ndarray) -> dict[str, float]:
    y = holdout["ran_out"].to_numpy()
    alert = probability >= ALERT_PROBABILITY
    pace = holdout["minutes_left_at_current_pace"].to_numpy(dtype=float, na_value=np.inf)
    pace_alert = pace <= 15
    simple = holdout["bucket_rate"].to_numpy()
    return {
        "examples": len(y),
        "actual_rate": y.mean(),
        "average_forecast": probability.mean(),
        "brier": brier_score_loss(y, probability),
        "average_precision": average_precision_score(y, probability),
        "average_precision_simple_rule": average_precision_score(y, simple),
        "average_precision_fewest_bikes": average_precision_score(y, -holdout["num_bikes_available"]),
        "top20_precision": precision_at_top(holdout, probability, STATIONS_A_CREW_CAN_VISIT),
        "alerts_per_poll": alert.sum() / holdout["ingested_at_utc"].nunique(),
        "alert_precision": y[alert].mean() if alert.any() else 0.0,
        "alert_recall": y[alert].sum() / max(y.sum(), 1),
        "pace_rule_precision": y[pace_alert].mean() if pace_alert.any() else 0.0,
        "pace_rule_recall": y[pace_alert].sum() / max(y.sum(), 1),
    }


def check(metrics: dict[str, float]) -> None:
    if metrics["average_precision"] <= metrics["average_precision_simple_rule"]:
        raise ModelRejectedError("The model does not beat the history of stations with the same bikes and hour.")
    gap = abs(metrics["average_forecast"] - metrics["actual_rate"])
    if gap > MAX_CALIBRATION_GAP:
        raise ModelRejectedError(f"The probabilities are off by {gap:.1%} on average.")


def write_summary(metrics: dict[str, float]) -> None:
    lines = ["### Run-out forecast, on days the model has not seen", "| Metric | Value |", "|---|---|"]
    lines += [f"| {name} | {value:,.4f} |" for name, value in metrics.items()]
    logger.info("Results\n%s", "\n".join(lines))
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")


def publish(client, table: str, coefficients: dict[str, float], trained_at: datetime) -> None:
    """Replaces the coefficients the live forecast reads, in one atomic step.

    CREATE OR REPLACE and not a WRITE_TRUNCATE load: Sandbox deletes a table 60
    days after its creation, and truncating keeps the old creation date. The
    table would disappear on day 60 even if it was rewritten that morning.
    """
    client.query(
        f"""
        CREATE OR REPLACE TABLE `{table}` AS
        SELECT feature, coefficient, @trained_at AS trained_at
        FROM UNNEST(@features) AS feature WITH OFFSET i
        JOIN UNNEST(@coefficients) AS coefficient WITH OFFSET i USING (i)
        """,
        job_config=bigquery.QueryJobConfig(query_parameters=[
            bigquery.ScalarQueryParameter("trained_at", "TIMESTAMP", trained_at),
            bigquery.ArrayQueryParameter("features", "STRING", list(coefficients)),
            bigquery.ArrayQueryParameter("coefficients", "FLOAT64", list(coefficients.values())),
        ]),
    ).result()


def main(evaluate_only: bool = False) -> None:
    client = bigquery.Client(project=os.environ["GCP_PROJECT_ID"])
    prefix = f"{client.project}.{DATASET}"

    examples = client.query(f"SELECT * FROM `{prefix}.ml_training_examples`").to_dataframe()
    features = sorted(c for c in examples.columns if c.startswith(FEATURE_PREFIX))
    train, holdout = examples[~examples["is_holdout"]], examples[examples["is_holdout"]]
    logger.info("%d training and %d holdout examples, %d features.", len(train), len(holdout), len(features))

    metrics = evaluate(holdout, fit(train, features).predict_proba(holdout[features])[:, 1])
    write_summary(metrics)
    if evaluate_only:
        return
    check(metrics)

    # Measured on the holdout, published with every day we have.
    trained_at = datetime.now(timezone.utc)
    coefficients = to_coefficients(fit(examples, features), features)
    publish(client, f"{prefix}.ml_forecast_coefficients", coefficients, trained_at)

    # History of every training. Partitioned because Sandbox deletes plain
    # tables 60 days after creation, but only the old partitions of these.
    client.load_table_from_dataframe(
        pd.DataFrame([{"trained_at": trained_at, **{k: float(v) for k, v in metrics.items()}}]),
        f"{prefix}.ml_forecast_evaluation",
        job_config=bigquery.LoadJobConfig(
            write_disposition="WRITE_APPEND",
            time_partitioning=bigquery.TimePartitioning(field="trained_at"),
        ),
    ).result()
    logger.info("Published %d coefficients.", len(coefficients))


if __name__ == "__main__":
    try:
        main(evaluate_only="--evaluate-only" in sys.argv[1:])
    except ModelRejectedError as e:
        logger.error("New model not published, the previous one stays: %s", e)
        sys.exit(1)
