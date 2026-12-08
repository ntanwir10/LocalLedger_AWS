variable "name" {
  description = "Environment-specific resource prefix."
  type        = string
}

variable "environment" {
  description = "Deployment environment. Production report jobs have deletion protection."
  type        = string
}

variable "transactions_table_name" {
  description = "DynamoDB transaction table name."
  type        = string
}

variable "transactions_table_arn" {
  description = "DynamoDB transaction table ARN used to scope index queries."
  type        = string
}

variable "transactions_date_index_name" {
  description = "Owner and booking-date transaction index used by the worker."
  type        = string
}

variable "reports_bucket_name" {
  description = "Private S3 bucket for report files."
  type        = string
}

variable "reports_bucket_arn" {
  description = "Private S3 report bucket ARN used to scope writes."
  type        = string
}

variable "log_retention_days" {
  description = "Retention period for the report worker log group."
  type        = number
}

variable "alert_topic_arn" {
  description = "SNS topic for report delivery and queue alarms."
  type        = string
}

variable "archive_path" {
  description = "Path to the prebuilt shared Lambda ZIP, retained from plan to apply."
  type        = string
}

variable "archive_hash" {
  description = "Base64-encoded SHA-256 digest of the shared Lambda zip."
  type        = string
}

variable "worker_max_concurrency" {
  description = "Maximum concurrent Lambda executions for the report queue."
  type        = number
  default     = 2

  validation {
    condition     = var.worker_max_concurrency >= 2 && var.worker_max_concurrency <= 1000 && floor(var.worker_max_concurrency) == var.worker_max_concurrency
    error_message = "The report queue supports an integer concurrency limit from 2 to 1000."
  }
}

variable "permissions_boundary_arn" {
  description = "Managed policy ARN that bounds the report worker and pipe roles."
  type        = string
}
