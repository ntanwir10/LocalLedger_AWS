resource "aws_cloudwatch_metric_alarm" "failures" {
  for_each = aws_sqs_queue.failures

  alarm_name          = "${each.value.name}-visible"
  alarm_description   = "LocalLedger report ${each.key} requires recovery."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = each.value.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alert_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "work_age" {
  alarm_name          = "${var.name}-report-work-age"
  alarm_description   = "A LocalLedger report is waiting more than 15 minutes."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  dimensions          = { QueueName = aws_sqs_queue.work.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 900
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alert_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "pipe_failures" {
  alarm_name          = "${var.name}-report-pipe-failures"
  alarm_description   = "The report outbox pipe failed to deliver jobs."
  namespace           = "AWS/Pipes"
  metric_name         = "ExecutionFailed"
  dimensions          = { PipeName = aws_pipes_pipe.outbox.name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alert_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "worker" {
  for_each = toset(["Errors", "Throttles"])

  alarm_name          = "${var.name}-report-worker-${lower(each.key)}"
  alarm_description   = "At least one report worker Lambda ${lower(each.key)} event in five minutes."
  namespace           = "AWS/Lambda"
  metric_name         = each.key
  dimensions          = { FunctionName = aws_lambda_function.worker.function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alert_topic_arn]
}
