output "issuer" {
  description = "Issuer for JWT validation and OIDC discovery."
  value       = "https://${aws_cognito_user_pool.this.endpoint}"
}

output "audience" {
  description = "OAuth client ID used by API Gateway to validate Cognito access tokens."
  value       = aws_cognito_user_pool_client.web.id
}

output "session_scope" {
  description = "Access-token scope required by the protected API session route."
  value       = one(aws_cognito_resource_server.this.scope_identifiers)
}

output "login_domain" {
  description = "Cognito HTTPS base URL for authorization, logout, and token exchange."
  value       = "https://${aws_cognito_user_pool_domain.this.domain}.auth.${data.aws_region.current.region}.amazoncognito.com"
}

output "user_pool_id" {
  description = "User pool ID used to manage invited users."
  value       = aws_cognito_user_pool.this.id
}
