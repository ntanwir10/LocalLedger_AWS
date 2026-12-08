variable "name" {
  description = "Environment-specific resource prefix."
  type        = string
}

variable "reports_bucket_name" {
  description = "Globally unique name of the reports bucket."
  type        = string
}

variable "deletion_protection" {
  description = "Whether DynamoDB blocks table deletion."
  type        = bool
}

variable "alert_topic_arn" {
  description = "SNS topic to notify on transaction throttling."
  type        = string
}

variable "report_retention_days" {
  description = "Days before generated report objects expire."
  type        = number

  validation {
    condition     = var.report_retention_days >= 1 && floor(var.report_retention_days) == var.report_retention_days
    error_message = "Report retention must be a whole number of days, at least 1."
  }
}
