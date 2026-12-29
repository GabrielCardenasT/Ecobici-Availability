output "function_name" {
  value = google_cloudfunctions2_function.ingestion.name
}

output "function_url" {
  value = google_cloudfunctions2_function.ingestion.service_config[0].uri
}
