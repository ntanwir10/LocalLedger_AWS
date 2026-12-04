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

variable "ledger_routes_enabled" {
  description = "Expose routes that require the ledger identity contract."
  type        = bool
}

variable "ledger_owner_claim" {
  description = "Verified JWT claim identifying the transaction owner."
  type        = string
}

variable "ledger_read_scope" {
  description = "OAuth scope for transaction and report reads."
  type        = string
}

variable "report_write_scope" {
  description = "OAuth scope for report creation."
  type        = string
}

variable "ledger_date_index_ready" {
  description = "Whether the transaction date index has been verified for date-based requests."
  type        = bool
}

variable "transactions_table_arn" {
  description = "ARN of the environment's DynamoDB transactions table."
  type        = string
}

variable "transactions_table_name" {
  description = "Name of the environment's DynamoDB transactions table."
  type        = string
}

variable "transactions_date_index_name" {
  description = "Index for owner-scoped date queries."
  type        = string
}

variable "reports_table_name" {
  description = "Name of the report jobs table."
  type        = string
}

variable "reports_table_arn" {
  description = "ARN of the report jobs table."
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

variable "archive_hash" {
  description = "Base64-encoded SHA-256 digest of the shared Lambda ZIP."
  type        = string
}

variable "archive_path" {
  description = "Path to the prebuilt Lambda ZIP, retained from plan to apply."
  type        = string
}

variable "api_capacity" {
  description = "Gateway throttle targets, Lambda memory in MiB, and p95 alarm threshold in milliseconds."
  type = object({
    rate_limit   = number
    burst_limit  = number
    memory_mib   = number
    p95_alarm_ms = number
  })
}
