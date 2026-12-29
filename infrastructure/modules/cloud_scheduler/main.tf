# Calls the function on a schedule with a signed OIDC token, so the endpoint
# does not have to be public.

resource "google_cloud_scheduler_job" "ingestion" {
  project     = var.project_id
  region      = var.region
  name        = "${var.name_prefix}-ingest"
  description = "Triggers one ECOBICI ingestion."
  schedule    = var.schedule_cron
  time_zone   = "America/Mexico_City"

  # Longer than the function timeout (60 s), so the function decides first.
  attempt_deadline = "90s"

  http_target {
    uri         = var.function_url
    http_method = "POST"
    headers     = { "Content-Type" = "application/json" }
    body = base64encode(jsonencode({
      source  = "cloud_scheduler"
      feed    = "station_status"
      version = "1.0"
    }))

    oidc_token {
      service_account_email = var.pipeline_sa_email
      audience              = var.function_url
    }
  }

  retry_config {
    retry_count          = 3
    min_backoff_duration = "5s"
    max_backoff_duration = "60s"
  }
}
