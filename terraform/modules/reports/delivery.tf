data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  pipe_name            = "${var.name}-report-pipe"
  failure_queue_suffix = { delivery = "report-outbox-dlq", worker = "report-worker-dlq" }
}

resource "aws_sqs_queue" "failures" {
  for_each = local.failure_queue_suffix

  name                      = "${var.name}-${each.value}"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "work" {
  name                       = "${var.name}-report-work"
  visibility_timeout_seconds = 6 * local.worker_timeout
  sqs_managed_sse_enabled    = true
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.failures["worker"].arn
    maxReceiveCount     = local.max_receive_count
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "worker_failures" {
  queue_url = aws_sqs_queue.failures["worker"].id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.work.arn]
  })
}

resource "aws_iam_role" "pipe" {
  name                 = local.pipe_name
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "pipes.amazonaws.com" }
      Condition = {
        ArnEquals    = { "aws:SourceArn" = "arn:${data.aws_partition.current.partition}:pipes:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:pipe/${local.pipe_name}" }
        StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
      }
    }]
  })
}

resource "aws_iam_role_policy" "pipe" {
  name = "report-outbox"
  role = aws_iam_role.pipe.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "dynamodb:DescribeStream",
          "dynamodb:GetRecords",
          "dynamodb:GetShardIterator",
          "dynamodb:ListStreams",
        ]
        Resource = aws_dynamodb_table.jobs.stream_arn
      },
      {
        Effect   = "Allow"
        Action   = "sqs:SendMessage"
        Resource = [aws_sqs_queue.work.arn, aws_sqs_queue.failures["delivery"].arn]
      },
    ]
  })
}

resource "aws_pipes_pipe" "outbox" {
  name     = local.pipe_name
  role_arn = aws_iam_role.pipe.arn
  source   = aws_dynamodb_table.jobs.stream_arn
  target   = aws_sqs_queue.work.arn

  source_parameters {
    dynamodb_stream_parameters {
      starting_position             = "TRIM_HORIZON"
      batch_size                    = 10
      maximum_record_age_in_seconds = 43200

      dead_letter_config {
        arn = aws_sqs_queue.failures["delivery"].arn
      }
    }

    filter_criteria {
      filter {
        # Pipes cannot filter eventName. Only job creation writes QUEUED.
        pattern = jsonencode({ dynamodb = { NewImage = { status = { S = ["QUEUED"] } } } })
      }
    }
  }

  target_parameters {
    input_template = "{\"keys\": <$.dynamodb.Keys>}"
  }

  depends_on = [aws_iam_role_policy.pipe]
}
