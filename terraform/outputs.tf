output "web_url" {
  description = "CloudFront site URL used by browser clients."
  value       = module.edge.web_url
}

output "distribution_id" {
  description = "CloudFront distribution ID for operational inspection."
  value       = module.edge.distribution_id
}

output "cloudfront_domain_name" {
  description = "Default CloudFront hostname for DNS configuration and deployment smoke checks."
  value       = module.edge.distribution_domain_name
}

output "web_bucket_name" {
  description = "Private origin bucket for frontend releases."
  value       = module.edge.web_bucket_name
}

output "transactions_table_name" {
  description = "DynamoDB table for transactions."
  value       = module.data.transactions_table_name
}

output "reports_bucket_name" {
  description = "Private S3 bucket for documents and reports."
  value       = module.data.reports_bucket_name
}

output "alarm_topic_arn" {
  description = "SNS destination for application and automation alarms."
  value       = aws_sns_topic.alarms.arn
}

output "authentication" {
  description = "Public access-token settings and the Cognito login base URL, if managed here."
  value = {
    issuer        = local.identity_issuer
    audiences     = local.identity_audiences
    session_scope = local.session_scope
    login_domain  = local.use_cognito ? module.identity[0].login_domain : null
    user_pool_id  = local.use_cognito ? module.identity[0].user_pool_id : null
  }
}
