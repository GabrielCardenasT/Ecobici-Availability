# Raw layer only. dbt creates and owns the datasets it writes to.

resource "google_bigquery_dataset" "raw" {
  project     = var.project_id
  dataset_id  = replace("${var.name_prefix}_raw", "-", "_") # hyphens are not allowed
  location    = var.location
  description = "Raw ECOBICI snapshots, exactly as ingested."
  labels      = var.common_labels
}

resource "google_bigquery_table" "station_snapshots" {
  project     = var.project_id
  dataset_id  = google_bigquery_dataset.raw.dataset_id
  table_id    = "station_snapshots"
  description = "One row per station per poll. Append-only."
  labels      = var.common_labels

  # tests/test_ingestion.py fails if this file and ingestion/schema.py differ.
  schema = file("${path.module}/station_snapshots.json")

  # Queries that filter by date read only those days, and a query without a
  # date filter is rejected instead of scanning the whole history.
  require_partition_filter = true
  time_partitioning {
    type          = "DAY"
    field         = "ingested_at_utc"
    expiration_ms = var.data_retention_days > 0 ? var.data_retention_days * 24 * 60 * 60 * 1000 : null
  }
  clustering = ["station_id"]

  deletion_protection = var.environment == "prod"
}

resource "google_bigquery_dataset_iam_member" "pipeline_writer" {
  project    = var.project_id
  dataset_id = google_bigquery_dataset.raw.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${var.pipeline_sa_email}"
}
