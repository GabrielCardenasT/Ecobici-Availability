"""Run-out forecast: what SQL receives, how the model is measured, when it is refused."""

import re
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import MagicMock

import numpy as np
import pandas as pd
import pytest

from forecasting import log_forecast, train

FEATURES = ["f_bikes", "f_rate"]


@pytest.fixture
def examples():
    rng = np.random.default_rng(0)
    bikes, rate = rng.integers(1, 20, 4000), rng.random(4000)
    chance = 1 / (1 + np.exp(-(1.5 - 0.5 * bikes + 2 * rate)))
    return pd.DataFrame({
        "ingested_at_utc": np.repeat(pd.date_range("2026-12-01", periods=40, freq="15min", tz="UTC"), 100),
        "num_bikes_available": bikes, "bucket_rate": rng.random(4000),
        "minutes_left_at_current_pace": pd.array([10.0, None] * 2000, dtype="Float64"),
        "f_bikes": bikes.astype(float), "f_rate": rate,
        "ran_out": (rng.random(4000) < chance).astype(int),
    })


def test_sql_formula_gives_the_same_probability_as_the_model(examples):
    model = train.fit(examples, FEATURES)
    c = train.to_coefficients(model, FEATURES)
    by_hand = 1 / (1 + np.exp(-(c["intercept"] + sum(c[f] * examples[f] for f in FEATURES))))
    np.testing.assert_allclose(by_hand, model.predict_proba(examples[FEATURES])[:, 1], atol=1e-9)


def test_a_useful_model_is_accepted(examples):
    probability = train.fit(examples, FEATURES).predict_proba(examples[FEATURES])[:, 1]
    metrics = train.evaluate(examples, probability)
    train.check(metrics)
    assert metrics["top20_precision"] > metrics["actual_rate"]


def test_a_model_worse_than_the_simple_rule_is_refused(examples):
    metrics = train.evaluate(examples, np.random.default_rng(1).random(len(examples)))
    metrics["average_precision_simple_rule"] = metrics["average_precision"] + 0.01
    with pytest.raises(train.ModelRejectedError, match="does not beat"):
        train.check(metrics)


def test_exaggerated_probabilities_are_refused(examples):
    probability = train.fit(examples, FEATURES).predict_proba(examples[FEATURES])[:, 1]
    with pytest.raises(train.ModelRejectedError, match="off by"):
        train.check(train.evaluate(examples, probability * 0.5 + 0.5))


def test_top_precision_ranks_inside_each_poll():
    df = pd.DataFrame({"ingested_at_utc": [1, 1, 2, 2], "ran_out": [1, 0, 0, 1]})
    assert train.precision_at_top(df, np.array([0.9, 0.8, 0.2, 0.1]), 1) == 0.5


def test_the_last_forecast_of_the_day_is_saved_once():
    now = datetime(2026, 12, 31, 5, 30, tzinfo=timezone.utc)
    assert log_forecast.is_new(now - timedelta(minutes=1), now)
    assert not log_forecast.is_new(now - timedelta(minutes=16), now)


def test_dbt_and_python_use_the_same_alert_threshold():
    project = (Path(__file__).parents[1] / "dbt" / "dbt_project.yml").read_text(encoding="utf-8")
    assert float(re.search(r"forecast_alert_probability: ([\d.]+)", project)[1]) == train.ALERT_PROBABILITY


def test_publishing_recreates_the_table():
    """Truncating keeps the creation date, and Sandbox deletes tables by age."""
    client = MagicMock()
    train.publish(client, "p.d.t", {"intercept": -1.5, "f_a": 0.25}, datetime(2027, 1, 1, tzinfo=timezone.utc))

    sql = client.query.call_args.args[0]
    params = {p.name: p for p in client.query.call_args.kwargs["job_config"].query_parameters}
    assert "CREATE OR REPLACE TABLE `p.d.t`" in sql
    assert params["features"].values == ["intercept", "f_a"]
    assert params["coefficients"].values == [-1.5, 0.25]
    client.load_table_from_dataframe.assert_not_called()
