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

output "workload_boundary_policy_arn" {
  description = "Permissions boundary the platform root must set on every workload role."
  value       = aws_iam_policy.workload_boundary.arn
}

output "workload_roles_policy_arn" {
  description = "Policy attached to the apply role that confines IAM writes to the boundary-bound workload roles."
  value       = aws_iam_policy.workload_roles.arn
}
