"""
forecasting/log_forecast.py
---------------------------
Saves each live forecast before the next run overwrites it, so
mart_forecast_accuracy can compare it later with what really happened.

Reading a whole table and loading rows are both free in BigQuery and allowed
in Sandbox, unlike INSERT. Only four columns are kept: at 600+ stations every
15 minutes, station names alone would fill the free storage.
"""

import logging
import os
from datetime import datetime, timedelta, timezone

from google.cloud import bigquery

logging.basicConfig(level=logging.INFO, format="%(asctime)s | %(levelname)s | %(message)s")
logger = logging.getLogger(__name__)

MARTS_DATASET = os.environ.get("BQ_MARTS_DATASET", "ecobici_dev_marts_marts")
SCHEMA = [
    bigquery.SchemaField("station_id", "STRING"),
    bigquery.SchemaField("forecast_at_utc", "TIMESTAMP"),
    bigquery.SchemaField("probability_empty", "FLOAT64"),
    bigquery.SchemaField("is_forecast_alert", "BOOL"),
]


def is_new(forecast_at: datetime, now: datetime) -> bool:
    """At night the table keeps the last forecast of the day. Save it only once."""
    return now - forecast_at < timedelta(minutes=14)


def main() -> None:
    client = bigquery.Client(project=os.environ["GCP_PROJECT_ID"])
    source = f"{client.project}.{MARTS_DATASET}.mart_empty_forecast"
    target = f"{client.project}.{os.environ['BQ_DATASET_ID']}.forecast_log"

    rows = [dict(row) for row in client.list_rows(source, selected_fields=SCHEMA)]
    if not rows or not is_new(rows[0]["forecast_at_utc"], datetime.now(timezone.utc)):
        logger.info("No new forecast to save (the system is closed).")
        return

    for row in rows:
        row["forecast_at_utc"] = row["forecast_at_utc"].isoformat()
    client.load_table_from_json(
        rows, target,
        job_config=bigquery.LoadJobConfig(
            schema=SCHEMA,
            write_disposition="WRITE_APPEND",
            time_partitioning=bigquery.TimePartitioning(field="forecast_at_utc"),
        ),
    ).result()
    logger.info("Forecast for %d stations saved.", len(rows))


if __name__ == "__main__":
    main()
