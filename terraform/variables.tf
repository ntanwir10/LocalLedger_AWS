variable "environment" {
  description = "Deployment environment and resource-name suffix."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Use dev or prod."
  }
}

variable "aws_region" {
  description = "AWS commercial region used for application resources."
  type        = string

  validation {
    condition     = can(regex("^(af|ap|ca|eu|il|me|mx|sa|us)-[a-z]+-[0-9]+$", var.aws_region))
    error_message = "Provide an AWS commercial region such as us-east-2."
  }
}

variable "aws_account_id" {
  description = "Expected AWS account ID. The AWS provider rejects credentials for any other account."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Provide a 12-digit AWS account ID as a string."
  }
}

variable "alert_email" {
  description = "Optional address for operational alarms. The recipient must confirm the SNS subscription."
  type        = string
  default     = null

  validation {
    condition     = var.alert_email == null || can(regex("^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$", var.alert_email))
    error_message = "Provide a valid alert email address or leave it unset."
  }
}

variable "custom_domain" {
  description = "Optional CloudFront alias with an issued ACM certificate in us-east-1 from the same account. DNS is managed by the domain owner."
  type = object({
    hostname        = string
    certificate_arn = string
  })
  default = null

  validation {
    condition = var.custom_domain == null ? true : (
      can(regex("^([a-z0-9][a-z0-9-]*[.])+[a-z0-9][a-z0-9-]*$", var.custom_domain.hostname)) &&
      startswith(var.custom_domain.certificate_arn, "arn:aws:acm:us-east-1:${var.aws_account_id}:certificate/")
    )
    error_message = "Provide a lower-case hostname and an ACM certificate ARN from us-east-1 in the target account."
  }
}

variable "external_identity" {
  description = "Optional existing OIDC access-token contract. Omit to provision Cognito."
  type = object({
    issuer        = string
    audiences     = set(string)
    session_scope = string
  })
  default = null

  validation {
    condition = var.external_identity == null ? true : (
      can(regex("^https://[^/?#[:space:]]+[^?#[:space:]]*$", var.external_identity.issuer)) &&
      length(var.external_identity.audiences) > 0 &&
      alltrue([for audience in var.external_identity.audiences : length(trimspace(audience)) > 0]) &&
      can(regex("^[^[:space:]]+$", var.external_identity.session_scope))
    )
    error_message = "Provide an HTTPS issuer, at least one non-empty audience, and a single access-token scope."
  }
}

variable "scheduled_job" {
  description = "Optional schedule for an existing idempotent worker in the target account and region."
  type = object({
    expression        = string
    target_lambda_arn = string
  })
  default = null

  validation {
    condition = var.scheduled_job == null ? true : (
      can(regex("^(cron|rate)\\([^()]+\\)$", var.scheduled_job.expression)) &&
      can(regex("^arn:aws:lambda:${var.aws_region}:${var.aws_account_id}:function:[A-Za-z0-9_-]+(:[A-Za-z0-9_$-]+)?$", var.scheduled_job.target_lambda_arn))
    )
    error_message = "Provide a recurring cron or rate expression and a Lambda ARN in the target account and region."
  }
}
