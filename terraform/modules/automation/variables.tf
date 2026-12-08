variable "name" {
  description = "Schedule and execution role name."
  type        = string
}

variable "aws_account_id" {
  description = "AWS account allowed in the scheduler execution role trust."
  type        = string
}

variable "expression" {
  description = "Recurring EventBridge Scheduler expression in UTC."
  type        = string
}

variable "target_lambda_arn" {
  description = "Existing Lambda worker to invoke, optionally qualified with an alias."
  type        = string
}

variable "alert_topic_arn" {
  description = "SNS destination for delivery alarms."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Managed policy ARN that bounds the scheduler execution role."
  type        = string
}
