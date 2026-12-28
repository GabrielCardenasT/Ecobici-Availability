"""
ingest_to_bq.py
---------------
Production entrypoint, called by GitHub Actions every 15 minutes:
fetch the live ECOBICI snapshot, enforce the data contract, append to BigQuery.
"""

import logging
import os
import sys

import pandas as pd
from google.cloud import bigquery

from ingestion.gbfs_client import get_enriched_snapshot
from ingestion.validation import enforce_contract

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(message)s"
)
logger = logging.getLogger(__name__)


def write_to_bigquery(df: pd.DataFrame, project_id: str, dataset_id: str, table_id: str) -> int:
    table_ref = f"{project_id}.{dataset_id}.{table_id}"
    client = bigquery.Client(project=project_id)

    job_config = bigquery.LoadJobConfig(
        write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
    )

    # Strip timezone info after converting to UTC — pyarrow needs naive datetimes
    df = df.copy()
    for col in df.select_dtypes(include=["datetimetz"]).columns:
        df[col] = df[col].dt.tz_convert("UTC").dt.tz_localize(None)

    logger.info("Writing %d rows to %s...", len(df), table_ref)
    job = client.load_table_from_dataframe(df, table_ref, job_config=job_config)
    job.result()
    logger.info("Done. Rows written: %d", len(df))
    return len(df)


def write_run_summary(fetched: int, written: int, errors: list[dict]) -> None:
    """Adds a small report to the GitHub Actions run page (no-op elsewhere)."""
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not path:
        return
    lines = [
        "### Ingestion",
        "| Stations fetched | Rows written | Rows rejected |",
        "|---|---|---|",
        f"| {fetched} | {written} | {len(errors)} |",
    ]
    lines += [f"- station `{e['station_id']}`: {e['error']}" for e in errors[:20]]
    with open(path, "a", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main() -> None:
    project_id = os.environ.get("GCP_PROJECT_ID")
    dataset_id = os.environ.get("BQ_DATASET_ID")
    table_id   = os.environ.get("BQ_TABLE_ID")

    if not all([project_id, dataset_id, table_id]):
        logger.error("Missing environment variables. Need: GCP_PROJECT_ID, BQ_DATASET_ID, BQ_TABLE_ID")
        sys.exit(1)

    logger.info("Fetching ECOBICI snapshot...")
    snapshot_df, _ = get_enriched_snapshot()
    logger.info("Fetched %d stations.", len(snapshot_df))

    valid_df, errors = enforce_contract(snapshot_df)
    for err in errors:
        logger.warning("Rejected station_id=%s | %s", err["station_id"], err["error"])
    logger.info("Data contract: %d valid, %d rejected.", len(valid_df), len(errors))

    rows = write_to_bigquery(valid_df, project_id, dataset_id, table_id)
    write_run_summary(len(snapshot_df), rows, errors)
    logger.info("Pipeline complete. %d rows in BigQuery.", rows)


if __name__ == "__main__":
    main()
