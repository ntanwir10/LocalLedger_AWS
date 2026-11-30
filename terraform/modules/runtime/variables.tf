variable "name" {
  description = "Application and environment prefix for runtime resources."
  type        = string
}

variable "jwt_issuer" {
  description = "Exact OIDC issuer URL for access tokens."
  type        = string
}

variable "jwt_audience" {
  description = "Accepted API Gateway JWT audiences or client IDs."
  type        = list(string)
}

variable "session_scope" {
  description = "OAuth scope required for the session endpoint."
  type        = string
}

variable "transactions_table_arn" {
  description = "ARN of the environment's DynamoDB transactions table."
  type        = string
}

variable "transactions_table_name" {
  description = "Name of the environment's DynamoDB transactions table."
  type        = string
}

variable "reports_bucket_arn" {
  description = "ARN of the environment's private report objects bucket."
  type        = string
}

variable "reports_bucket_name" {
  description = "Name of the environment's private reports bucket."
  type        = string
}

variable "alert_topic_arn" {
  description = "SNS topic for alarms. A null value creates alarms without notifications."
  type        = string
  nullable    = true
  default     = null
}

variable "log_retention_days" {
  description = "Number of days to retain API Gateway and Lambda logs."
  type        = number
}

variable "api_source_dir" {
  description = "Directory containing the index.mjs Lambda entry point."
  type        = string
}

variable "archive_path" {
  description = "Writable path for the Lambda ZIP, retained from plan to apply."
  type        = string
}
