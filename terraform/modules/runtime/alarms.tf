locals {
  alarm_actions = var.alert_topic_arn == null ? [] : [var.alert_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "gateway_errors" {
  alarm_name          = "${var.name}-api-5xx"
  alarm_description   = "At least one API Gateway 5xx response in five minutes."
  namespace           = "AWS/ApiGateway"
  metric_name         = "5xx"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  dimensions = {
    ApiId = aws_apigatewayv2_api.http.id
  }
}

resource "aws_cloudwatch_metric_alarm" "gateway_latency" {
  alarm_name                            = "${var.name}-api-latency-p95"
  alarm_description                     = "API Gateway p95 request latency exceeds the configured threshold."
  namespace                             = "AWS/ApiGateway"
  metric_name                           = "Latency"
  extended_statistic                    = "p95"
  period                                = 300
  evaluation_periods                    = 1
  threshold                             = var.api_capacity.p95_alarm_ms
  comparison_operator                   = "GreaterThanThreshold"
  treat_missing_data                    = "notBreaching"
  evaluate_low_sample_count_percentiles = "ignore"
  alarm_actions                         = local.alarm_actions
  dimensions = {
    ApiId = aws_apigatewayv2_api.http.id
  }
}

resource "aws_cloudwatch_metric_alarm" "lambda" {
  for_each = toset(["Errors", "Throttles"])

  alarm_name          = "${var.name}-lambda-${lower(each.key)}"
  alarm_description   = "At least one Lambda ${lower(each.key)} event in five minutes."
  namespace           = "AWS/Lambda"
  metric_name         = each.key
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
  dimensions = {
    FunctionName = aws_lambda_function.api.function_name
  }
}
