terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

locals {
  worker_name    = "${var.name}-report-worker"
  worker_timeout = 60
  # Shared by the queue redrive policy and the worker, which fails a job on its last attempt.
  max_receive_count = 5
}

resource "aws_dynamodb_table" "jobs" {
  name                        = "${var.name}-report-jobs"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "ownerId"
  range_key                   = "jobId"
  deletion_protection_enabled = var.environment == "prod"
  stream_enabled              = true
  stream_view_type            = "NEW_IMAGE"

  attribute {
    name = "ownerId"
    type = "S"
  }

  attribute {
    name = "jobId"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  ttl {
    attribute_name = "expiresAt"
    enabled        = true
  }
}

resource "aws_cloudwatch_log_group" "worker" {
  name              = "/aws/lambda/${local.worker_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "worker" {
  name                 = local.worker_name
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "worker" {
  name = "report-worker"
  role = aws_iam_role.worker.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.worker.arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
        Resource = aws_sqs_queue.work.arn
      },
      {
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:UpdateItem"]
        Resource = aws_dynamodb_table.jobs.arn
      },
      {
        Effect   = "Allow"
        Action   = "dynamodb:Query"
        Resource = "${var.transactions_table_arn}/index/${var.transactions_date_index_name}"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${var.reports_bucket_arn}/reports/*"
      },
    ]
  })
}

resource "aws_lambda_function" "worker" {
  function_name    = local.worker_name
  role             = aws_iam_role.worker.arn
  runtime          = "nodejs24.x"
  handler          = "reports/worker.handler"
  filename         = var.archive_path
  source_code_hash = var.archive_hash
  publish          = true
  memory_size      = 256
  timeout          = local.worker_timeout

  environment {
    variables = {
      TRANSACTIONS_TABLE_NAME = var.transactions_table_name
      TRANSACTIONS_DATE_INDEX = var.transactions_date_index_name
      REPORTS_TABLE_NAME      = aws_dynamodb_table.jobs.name
      REPORTS_BUCKET_NAME     = var.reports_bucket_name
      REPORT_MAX_RECEIVES     = tostring(local.max_receive_count)
    }
  }

  lifecycle {
    precondition {
      condition     = var.archive_hash != null
      error_message = "Build the shared Lambda ZIP at ${var.archive_path} before planning."
    }
  }

  depends_on = [aws_iam_role_policy.worker]
}

resource "aws_lambda_alias" "worker" {
  name             = "live"
  function_name    = aws_lambda_function.worker.function_name
  function_version = aws_lambda_function.worker.version
}

resource "aws_lambda_event_source_mapping" "work" {
  event_source_arn        = aws_sqs_queue.work.arn
  function_name           = aws_lambda_alias.worker.arn
  batch_size              = 1
  function_response_types = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = var.worker_max_concurrency
  }
}
