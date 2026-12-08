variable "name" {
  description = "Application and environment prefix for runtime resources."
  type        = string
}

variable "jwt_issuer" {
  description = "Exact OIDC issuer URL for access tokens."
  type        = string

  validation {
    condition     = startswith(var.jwt_issuer, "https://")
    error_message = "The JWT issuer must be an https:// URL."
  }
}

variable "jwt_audience" {
  description = "Accepted API Gateway JWT audiences or client IDs."
  type        = list(string)

  validation {
    condition     = length(var.jwt_audience) > 0 && alltrue([for audience in var.jwt_audience : trimspace(audience) != ""])
    error_message = "Provide at least one JWT audience, and no blank entries."
  }
}

variable "session_scope" {
  description = "OAuth scope required for the session endpoint."
  type        = string

  validation {
    condition     = can(regex("^[^[:space:]]+$", var.session_scope))
    error_message = "The session scope must be non-empty and contain no whitespace."
  }
}

variable "ledger_routes_enabled" {
  description = "Expose routes that require the ledger identity contract."
  type        = bool
}

variable "ledger_owner_claim" {
  description = "Verified JWT claim identifying the transaction owner."
  type        = string

  validation {
    condition     = var.ledger_owner_claim == null || can(regex("^[^[:space:]]+$", var.ledger_owner_claim))
    error_message = "ledger_owner_claim must be null or non-empty with no whitespace."
  }
}

variable "ledger_read_scope" {
  description = "OAuth scope for transaction and report reads."
  type        = string

  validation {
    condition     = var.ledger_read_scope == null || can(regex("^[^[:space:]]+$", var.ledger_read_scope))
    error_message = "ledger_read_scope must be null or non-empty with no whitespace."
  }
}

variable "report_write_scope" {
  description = "OAuth scope for report creation."
  type        = string

  validation {
    condition     = var.report_write_scope == null || can(regex("^[^[:space:]]+$", var.report_write_scope))
    error_message = "report_write_scope must be null or non-empty with no whitespace."
  }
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

variable "report_retention_days" {
  description = "Days generated reports remain downloadable."
  type        = number
}

variable "permissions_boundary_arn" {
  description = "Managed policy ARN that bounds the API Lambda role."
  type        = string
}
