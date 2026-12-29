# Set these in terraform.tfvars (git-ignored) or as TF_VAR_<name>.

variable "project_id" {
  description = "GCP project ID. No default, so nothing is deployed to the wrong project by accident."
  type        = string
}

variable "project_short" {
  description = "Short slug used as a prefix in resource names."
  type        = string
  default     = "ecobici"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,9}$", var.project_short))
    error_message = "project_short must be 2-10 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Deployment environment. Controls names, labels and delete protection."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "region" {
  description = "Region for the function, the scheduler and the bucket."
  type        = string
  default     = "us-central1"
}

variable "bq_location" {
  description = "BigQuery location. Must match `location` in dbt/profiles.yml."
  type        = string
  default     = "US"
}

variable "bq_data_retention_days" {
  description = "Days to keep raw snapshots. 0 keeps them forever."
  type        = number
  default     = 90

  validation {
    condition     = var.bq_data_retention_days >= 0
    error_message = "bq_data_retention_days must be 0 (no expiry) or a positive number."
  }
}

variable "ingestion_schedule_cron" {
  description = "When to ingest. dbt expects 4 polls per hour, so change both together."
  type        = string
  default     = "*/15 * * * *"
}

variable "function_zip_path" {
  description = "Package created by scripts/build_function.sh, relative to infrastructure/."
  type        = string
  default     = "../functions/dist/function_source.zip"
}

variable "function_dry_run" {
  description = "When true, the function fetches and validates but does not write to BigQuery."
  type        = bool
  default     = false
}
