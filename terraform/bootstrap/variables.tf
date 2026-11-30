variable "environment" {
  description = "Platform environment that owns the state bucket and deployment roles."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Use dev or prod."
  }
}

variable "aws_account_id" {
  description = "AWS account that owns this environment."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Use a 12-digit AWS account ID."
  }
}

variable "aws_region" {
  description = "AWS commercial region for state and the regional platform resources."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]+$", var.aws_region))
    error_message = "Use an AWS region such as us-east-2."
  }
}

variable "github_repository" {
  description = "Case-sensitive GitHub owner and repository used in the OIDC subject."
  type        = string
  default     = "ntanwir10/LocalLedger_AWS"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use an exact owner/repository pair."
  }
}

variable "github_owner_id" {
  description = "Immutable numeric GitHub owner ID included in the OIDC subject."
  type        = string
  default     = "9935007"

  validation {
    condition     = can(regex("^[0-9]+$", var.github_owner_id))
    error_message = "Use the GitHub repository owner's numeric ID."
  }
}

variable "github_repository_id" {
  description = "Immutable numeric GitHub repository ID included in the OIDC subject."
  type        = string
  default     = "1475412226"

  validation {
    condition     = can(regex("^[0-9]+$", var.github_repository_id))
    error_message = "Use the GitHub repository's numeric ID."
  }
}

variable "existing_oidc_provider_arn" {
  description = "ARN of the existing GitHub Actions OIDC provider in this account, if already managed elsewhere."
  type        = string
  default     = null

  validation {
    condition = var.existing_oidc_provider_arn == null ? true : (
      var.existing_oidc_provider_arn == "arn:aws:iam::${var.aws_account_id}:oidc-provider/token.actions.githubusercontent.com"
    )
    error_message = "The provider must be the GitHub Actions OIDC provider in the target account."
  }
}

variable "plan_policy_arns" {
  description = "IAM managed policies granting read access to platform resource configuration. State access is provisioned here."
  type        = set(string)

  validation {
    condition     = length(var.plan_policy_arns) > 0
    error_message = "Supply at least one platform plan policy ARN."
  }
}

variable "apply_policy_arns" {
  description = "IAM managed policies granting platform provisioning access. State access is provisioned here."
  type        = set(string)

  validation {
    condition     = length(var.apply_policy_arns) > 0
    error_message = "Supply at least one platform apply policy ARN."
  }
}
