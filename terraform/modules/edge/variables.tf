variable "name" {
  description = "Resource name prefix for this environment."
  type        = string
}

variable "api_endpoint" {
  description = "HTTPS invoke endpoint for the regional HTTP API, without a stage path."
  type        = string

  validation {
    condition     = can(regex("^https://[a-z0-9.-]+/?$", var.api_endpoint))
    error_message = "api_endpoint must be an HTTPS endpoint without a stage path."
  }
}

variable "index_file" {
  description = "Absolute path to the static HTML entry point uploaded by Terraform."
  type        = string
}

variable "custom_domain" {
  description = "Optional CloudFront alias and ARN of an issued ACM certificate in us-east-1."
  type = object({
    hostname        = string
    certificate_arn = string
  })
  default = null

  validation {
    condition = var.custom_domain == null ? true : (
      can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.custom_domain.hostname)) &&
      can(regex("^arn:aws:acm:us-east-1:[0-9]{12}:certificate/[a-z0-9-]+$", var.custom_domain.certificate_arn))
    )
    error_message = "Set a lowercase DNS hostname and a us-east-1 ACM certificate ARN."
  }
}
