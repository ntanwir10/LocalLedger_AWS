output "state_bucket" {
  description = "S3 bucket for this environment's Terraform state."
  value       = aws_s3_bucket.state.id
}

output "state_key" {
  description = "Object key of the environment's default workspace state."
  value       = local.state_key
}

output "github_oidc_provider_arn" {
  description = "GitHub Actions OIDC provider ARN. Reuse it if bootstrapping another environment in this account."
  value       = local.oidc_provider
}

output "plan_role_arn" {
  description = "Role for the <environment>-plan GitHub environment."
  value       = aws_iam_role.github["plan"].arn
}

output "apply_role_arn" {
  description = "Role for the <environment> GitHub environment."
  value       = aws_iam_role.github["apply"].arn
}
