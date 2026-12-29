# Private bucket for the function package.

resource "google_storage_bucket" "staging" {
  project  = var.project_id
  name     = "${var.name_prefix}-staging-${var.project_id}"
  location = var.region
  labels   = var.common_labels

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  # Dev buckets can be destroyed with files inside. Others cannot.
  force_destroy = var.environment == "dev"
}

# The hash in the name gives every build a new object, so a code change
# redeploys the function and an unchanged package does not.
resource "google_storage_bucket_object" "function_source" {
  bucket = google_storage_bucket.staging.name
  name   = "functions/function_source-${filemd5(var.function_zip_path)}.zip"
  source = var.function_zip_path
}
