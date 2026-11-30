output "web_bucket_name" {
  description = "Private S3 bucket containing the site's assets."
  value       = aws_s3_bucket.web.id
}

output "distribution_id" {
  description = "CloudFront distribution ID used to invalidate cached assets."
  value       = aws_cloudfront_distribution.web.id
}

output "web_url" {
  description = "Public HTTPS URL for the static site and API."
  value       = "https://${var.custom_domain == null ? aws_cloudfront_distribution.web.domain_name : var.custom_domain.hostname}"
}

output "distribution_domain_name" {
  description = "CloudFront hostname to use as a DNS alias target."
  value       = aws_cloudfront_distribution.web.domain_name
}
