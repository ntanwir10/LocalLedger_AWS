output "api_endpoint" {
  description = "Regional API Gateway HTTPS origin, independent of stage authentication."
  value       = aws_apigatewayv2_api.http.api_endpoint
}

output "api_id" {
  description = "API Gateway HTTP API ID."
  value       = aws_apigatewayv2_api.http.id
}

output "function_name" {
  description = "Name of the API Lambda function."
  value       = aws_lambda_function.api.function_name
}

output "alias_name" {
  description = "Published API alias invoked by API Gateway."
  value       = aws_lambda_alias.api.name
}
