# Cloud Run function (2nd gen) that runs one ingestion per call.

resource "google_cloudfunctions2_function" "ingestion" {
  project     = var.project_id
  location    = var.region
  name        = "${var.name_prefix}-ingestion"
  description = "Fetches, validates and stores one ECOBICI snapshot."
  labels      = var.common_labels

  build_config {
    runtime     = "python312"
    entry_point = "ingest"

    source {
      storage_source {
        bucket = var.source_bucket
        object = var.source_object
      }
    }
  }

  service_config {
    available_memory      = "512M"
    timeout_seconds       = 60
    service_account_email = var.pipeline_sa_email

    # Scale to zero between polls, and never run two ingestions at once.
    min_instance_count = 0
    max_instance_count = 1

    # Only traffic from Google Cloud, such as Cloud Scheduler in this project.
    ingress_settings = "ALLOW_INTERNAL_ONLY"

    environment_variables = {
      GCP_PROJECT_ID = var.project_id
      BQ_DATASET_ID  = var.bq_dataset_id
      BQ_TABLE_ID    = var.bq_table_id
      DRY_RUN        = tostring(var.dry_run)
    }
  }
}

# Without this, Cloud Run rejects the scheduler's token with a 403.
resource "google_cloud_run_v2_service_iam_member" "scheduler_invoker" {
  project  = var.project_id
  location = var.region
  name     = google_cloudfunctions2_function.ingestion.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${var.pipeline_sa_email}"
}
