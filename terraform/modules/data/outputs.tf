output "transactions_table_name" {
  value = aws_dynamodb_table.transactions.name
}

output "transactions_table_arn" {
  value = aws_dynamodb_table.transactions.arn
}

output "transactions_date_index_name" {
  value = local.date_index_name
}

output "reports_bucket_name" {
  value = aws_s3_bucket.reports.bucket
}

output "reports_bucket_arn" {
  value = aws_s3_bucket.reports.arn
}
