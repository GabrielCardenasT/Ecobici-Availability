# Applies the whole stack against a mocked Google provider: no credentials, no
# cost and nothing is created. It checks that the modules fit together.

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      email  = "ecobici-dev-pipeline@test-project.iam.gserviceaccount.com"
      member = "serviceAccount:ecobici-dev-pipeline@test-project.iam.gserviceaccount.com"
    }
  }
}

variables {
  project_id = "test-project"
}

run "stack" {
  assert {
    condition     = output.raw_dataset_id == "ecobici_dev_raw"
    error_message = "The raw dataset must match the dbt source in dbt/models/staging/schema.yml."
  }

  assert {
    condition     = output.raw_table == "test-project.ecobici_dev_raw.station_snapshots"
    error_message = "Unexpected raw table name."
  }

  assert {
    condition     = output.function_name == "ecobici-dev-ingestion"
    error_message = "Unexpected function name."
  }

  assert {
    condition     = output.staging_bucket_name == "ecobici-dev-staging-test-project"
    error_message = "Unexpected bucket name."
  }
}

run "rejects_unknown_environment" {
  command = plan

  variables {
    environment = "production"
  }

  expect_failures = [var.environment]
}
