output "staging_bucket_name" {
  value = google_storage_bucket.staging.name
}

output "function_source_object" {
  value = google_storage_bucket_object.function_source.name
}
