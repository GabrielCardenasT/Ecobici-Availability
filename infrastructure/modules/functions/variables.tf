variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "common_labels" {
  type = map(string)
}

variable "pipeline_sa_email" {
  type = string
}

variable "source_bucket" {
  type = string
}

variable "source_object" {
  type = string
}

variable "bq_dataset_id" {
  type = string
}

variable "bq_table_id" {
  type = string
}

variable "dry_run" {
  type = bool
}
