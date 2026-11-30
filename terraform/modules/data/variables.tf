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
