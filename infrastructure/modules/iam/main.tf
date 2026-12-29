# One identity for the pipeline, with only the roles it needs.
# Write access to the raw dataset is granted on that dataset (see
# modules/bigquery), not on the whole project.

resource "google_service_account" "pipeline" {
  project      = var.project_id
  account_id   = "${var.name_prefix}-pipeline"
  display_name = "ECOBICI ingestion pipeline"
}

resource "google_project_iam_member" "pipeline" {
  for_each = toset([
    "roles/bigquery.jobUser",  # run load jobs
    "roles/logging.logWriter", # write structured logs
  ])

  project = var.project_id
  role    = each.value
  member  = google_service_account.pipeline.member
}
