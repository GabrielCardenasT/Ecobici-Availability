# Cloud version of the ingestion: Cloud Scheduler -> Cloud Run function -> BigQuery.
#
# Status: checked in CI (fmt, validate and a mocked apply), never applied to a
# real project. Cloud Run and Scheduler need a billing account, and this project
# runs on BigQuery Sandbox. GitHub Actions does this job in production.
#
# To deploy it: make build, then make plan and make apply (see ../Makefile).

terraform {
  required_version = ">= 1.9.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }

  # State is local by default, which is fine for one person. Before anyone else
  # (or CI) applies, create a bucket by hand and switch to remote state:
  #
  # backend "gcs" {
  #   bucket = "ecobici-tfstate-<project-id>"
  #   prefix = "terraform/state"
  # }
}

# Credentials come from `gcloud auth application-default login`, so there are no
# JSON keys on disk.
provider "google" {
  project = var.project_id
  region  = var.region
}

locals {
  name_prefix = "${var.project_short}-${var.environment}"

  common_labels = {
    project     = var.project_short
    environment = var.environment
    managed_by  = "terraform"
  }

  required_apis = [
    "artifactregistry.googleapis.com",
    "bigquery.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudfunctions.googleapis.com",
    "cloudscheduler.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "storage.googleapis.com",
  ]
}

resource "google_project_service" "required" {
  for_each = toset(local.required_apis)

  project = var.project_id
  service = each.value

  # Other things in the project may use these APIs, so destroy leaves them on.
  disable_on_destroy = false
}

module "iam" {
  source = "./modules/iam"

  project_id  = var.project_id
  name_prefix = local.name_prefix

  depends_on = [google_project_service.required]
}

module "gcs" {
  source = "./modules/gcs"

  project_id        = var.project_id
  region            = var.region
  environment       = var.environment
  name_prefix       = local.name_prefix
  common_labels     = local.common_labels
  function_zip_path = var.function_zip_path

  depends_on = [google_project_service.required]
}

module "bigquery" {
  source = "./modules/bigquery"

  project_id          = var.project_id
  location            = var.bq_location
  environment         = var.environment
  name_prefix         = local.name_prefix
  common_labels       = local.common_labels
  pipeline_sa_email   = module.iam.pipeline_sa_email
  data_retention_days = var.bq_data_retention_days

  depends_on = [google_project_service.required]
}

module "functions" {
  source = "./modules/functions"

  project_id        = var.project_id
  region            = var.region
  name_prefix       = local.name_prefix
  common_labels     = local.common_labels
  pipeline_sa_email = module.iam.pipeline_sa_email
  source_bucket     = module.gcs.staging_bucket_name
  source_object     = module.gcs.function_source_object
  bq_dataset_id     = module.bigquery.raw_dataset_id
  bq_table_id       = module.bigquery.raw_table_id
  dry_run           = var.function_dry_run

  # The function needs its project roles in place before the first run.
  depends_on = [module.iam]
}

module "cloud_scheduler" {
  source = "./modules/cloud_scheduler"

  project_id        = var.project_id
  region            = var.region
  name_prefix       = local.name_prefix
  pipeline_sa_email = module.iam.pipeline_sa_email
  schedule_cron     = var.ingestion_schedule_cron
  function_url      = module.functions.function_url
}
