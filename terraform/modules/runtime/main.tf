locals {
  function_name = "${var.name}-api"
  ledger_routes = var.ledger_routes_enabled ? {
    transactions = {
      method = "GET"
      path   = "/api/transactions"
      scope  = var.ledger_read_scope
    }
    transaction = {
      method = "GET"
      path   = "/api/transactions/{transactionId}"
      scope  = var.ledger_read_scope
    }
    create-report = {
      method = "POST"
      path   = "/api/reports"
      scope  = var.report_write_scope
    }
    report = {
      method = "GET"
      path   = "/api/reports/{jobId}"
      scope  = var.ledger_read_scope
    }
  } : {}
  gateway_invoke_paths = merge({
    health  = "GET/api/health"
    session = "GET/api/session"
    }, {
    for key, route in local.ledger_routes : key => "${route.method}${replace(route.path, "/\\{[^}]+\\}/", "*")}"
  })
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "lambda" {
  name                 = local.function_name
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

resource "aws_iam_role_policy" "lambda" {
  name = "runtime"
  role = aws_iam_role.lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.lambda.arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = "dynamodb:GetItem"
        Resource = var.transactions_table_arn
      },
      {
        Effect   = "Allow"
        Action   = "dynamodb:Query"
        Resource = "${var.transactions_table_arn}/index/${var.transactions_date_index_name}"
      },
      {
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:Query"]
        Resource = var.reports_table_arn
      },
      {
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${var.reports_bucket_arn}/reports/*"
      }
    ]
  })
}

resource "aws_lambda_function" "api" {
  function_name    = local.function_name
  role             = aws_iam_role.lambda.arn
  runtime          = "nodejs24.x"
  handler          = "api/index.handler"
  filename         = var.archive_path
  source_code_hash = var.archive_hash
  publish          = true
  memory_size      = var.api_capacity.memory_mib
  timeout          = 10

  environment {
    variables = merge({
      SESSION_SCOPE           = var.session_scope
      LEDGER_DATE_INDEX_READY = tostring(var.ledger_date_index_ready)
      TRANSACTIONS_TABLE_NAME = var.transactions_table_name
      TRANSACTIONS_DATE_INDEX = var.transactions_date_index_name
      REPORTS_TABLE_NAME      = var.reports_table_name
      REPORTS_BUCKET_NAME     = var.reports_bucket_name
      REPORT_RETENTION_DAYS   = tostring(var.report_retention_days)
      }, var.ledger_routes_enabled ? {
      LEDGER_READ_SCOPE  = var.ledger_read_scope
      REPORT_WRITE_SCOPE = var.report_write_scope
      LEDGER_OWNER_CLAIM = var.ledger_owner_claim
    } : {})
  }

  lifecycle {
    precondition {
      condition     = var.archive_hash != null
      error_message = "Build the shared Lambda ZIP at ${var.archive_path} before planning."
    }
  }

  depends_on = [aws_iam_role_policy.lambda]
}

resource "aws_lambda_alias" "api" {
  name             = "live"
  function_name    = aws_lambda_function.api.function_name
  function_version = aws_lambda_function.api.version
}

resource "aws_apigatewayv2_api" "http" {
  name          = local.function_name
  protocol_type = "HTTP"
}

resource "aws_cloudwatch_log_group" "gateway" {
  name              = "/aws/apigateway/${local.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = var.api_capacity.burst_limit
    throttling_rate_limit  = var.api_capacity.rate_limit
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.gateway.arn
    format = jsonencode({
      requestId = "$context.requestId"
      routeKey  = "$context.routeKey"
      status    = "$context.status"
      latencyMs = "$context.responseLatency"
      sourceIp  = "$context.identity.sourceIp"

      errorMessage     = "$context.error.message"
      authorizerError  = "$context.authorizer.error"
      integrationError = "$context.integrationErrorMessage"
    })
  }
}

resource "aws_apigatewayv2_integration" "lambda" {
  api_id                 = aws_apigatewayv2_api.http.id
  integration_type       = "AWS_PROXY"
  integration_method     = "POST"
  integration_uri        = aws_lambda_alias.api.invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 10000

  depends_on = [aws_lambda_permission.gateway]
}

resource "aws_apigatewayv2_authorizer" "jwt" {
  api_id           = aws_apigatewayv2_api.http.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  name             = "access-token"

  jwt_configuration {
    audience = var.jwt_audience
    issuer   = var.jwt_issuer
  }
}

resource "aws_apigatewayv2_route" "health" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "GET /api/health"
  target    = "integrations/${aws_apigatewayv2_integration.lambda.id}"
}

resource "aws_apigatewayv2_route" "session" {
  api_id               = aws_apigatewayv2_api.http.id
  route_key            = "GET /api/session"
  target               = "integrations/${aws_apigatewayv2_integration.lambda.id}"
  authorization_type   = "JWT"
  authorizer_id        = aws_apigatewayv2_authorizer.jwt.id
  authorization_scopes = [var.session_scope]
}

resource "aws_lambda_permission" "gateway" {
  for_each = local.gateway_invoke_paths

  statement_id  = "AllowApiGateway-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  qualifier     = aws_lambda_alias.api.name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http.execution_arn}/${aws_apigatewayv2_stage.default.name}/${each.value}"
}

resource "aws_apigatewayv2_route" "ledger" {
  for_each = local.ledger_routes

  api_id               = aws_apigatewayv2_api.http.id
  route_key            = "${each.value.method} ${each.value.path}"
  target               = "integrations/${aws_apigatewayv2_integration.lambda.id}"
  authorization_type   = "JWT"
  authorizer_id        = aws_apigatewayv2_authorizer.jwt.id
  authorization_scopes = [each.value.scope]
}
