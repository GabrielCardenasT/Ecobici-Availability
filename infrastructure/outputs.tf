output "pipeline_service_account_email" {
  description = "Identity the function and the scheduler run as."
  value       = module.iam.pipeline_sa_email
}

output "raw_dataset_id" {
  description = "Raw dataset. Must match the dbt source in dbt/models/staging/schema.yml."
  value       = module.bigquery.raw_dataset_id
}

output "raw_table" {
  description = "Raw snapshots table as project.dataset.table."
  value       = module.bigquery.raw_table_full_id
}

output "staging_bucket_name" {
  description = "Bucket that holds the function package."
  value       = module.gcs.staging_bucket_name
}

output "function_name" {
  description = "Name of the ingestion function."
  value       = module.functions.function_name
}

output "function_url" {
  description = "HTTPS URL of the ingestion function. Private: callers need an OIDC token."
  value       = module.functions.function_url
}

output "scheduler_job_name" {
  description = "Name of the Cloud Scheduler job."
  value       = module.cloud_scheduler.job_name
}
