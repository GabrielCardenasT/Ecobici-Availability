variable "project_id" {
  type = string
}

variable "location" {
  type = string
}

variable "environment" {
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

variable "data_retention_days" {
  type = number
}
