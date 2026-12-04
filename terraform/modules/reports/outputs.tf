output "jobs_table_name" {
  value = aws_dynamodb_table.jobs.name
}

output "jobs_table_arn" {
  value = aws_dynamodb_table.jobs.arn
}

output "worker_function_name" {
  value = aws_lambda_function.worker.function_name
}

output "worker_alias_name" {
  value = aws_lambda_alias.worker.name
}

output "work_queue_url" {
  value = aws_sqs_queue.work.url
}
