output "raw_dataset_id" {
  value = google_bigquery_dataset.raw.dataset_id
}

output "raw_table_id" {
  value = google_bigquery_table.station_snapshots.table_id
}

output "raw_table_full_id" {
  value = "${var.project_id}.${google_bigquery_dataset.raw.dataset_id}.${google_bigquery_table.station_snapshots.table_id}"
}
