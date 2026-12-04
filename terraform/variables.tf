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
    issuer             = string
    audiences          = set(string)
    session_scope      = string
    owner_claim        = optional(string)
    ledger_read_scope  = optional(string)
    report_write_scope = optional(string)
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

  validation {
    condition = var.external_identity == null ? true : (
      alltrue([for value in [var.external_identity.owner_claim, var.external_identity.ledger_read_scope, var.external_identity.report_write_scope] : value == null]) ||
      alltrue([for value in [var.external_identity.owner_claim, var.external_identity.ledger_read_scope, var.external_identity.report_write_scope] : can(regex("^[^[:space:]]+$", value))])
    )
    error_message = "Provide owner_claim, ledger_read_scope and report_write_scope together for the ledger and report routes, or omit all three for session-only access."
  }
}

variable "api_capacity" {
  description = "Gateway throttle targets, API Lambda memory in MiB, and p95 latency alarm in milliseconds."
  type = object({
    rate_limit   = optional(number, 25)
    burst_limit  = optional(number, 50)
    memory_mib   = optional(number, 128)
    p95_alarm_ms = optional(number, 500)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.api_capacity.rate_limit > 0 && var.api_capacity.burst_limit >= 1 && floor(var.api_capacity.burst_limit) == var.api_capacity.burst_limit && var.api_capacity.p95_alarm_ms > 0
    error_message = "Use a positive request rate, positive integer burst limit, and positive latency threshold."
  }

  validation {
    condition     = var.api_capacity.memory_mib >= 128 && var.api_capacity.memory_mib <= 10240 && floor(var.api_capacity.memory_mib) == var.api_capacity.memory_mib
    error_message = "Lambda memory must be an integer between 128 and 10240 MiB."
  }
}

variable "ledger_date_index_ready" {
  description = "Enable date listing and report creation after the transaction date index and booking-key backfill are verified."
  type        = bool
  default     = false
  nullable    = false
}

variable "report_worker_max_concurrency" {
  description = "Maximum concurrent SQS report worker invocations. Size using queue age and ledger-index throttles."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = var.report_worker_max_concurrency >= 2 && var.report_worker_max_concurrency <= 1000 && floor(var.report_worker_max_concurrency) == var.report_worker_max_concurrency
    error_message = "Report worker concurrency must be an integer between 2 and 1000."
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
