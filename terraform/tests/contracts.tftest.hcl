# Module-level contract tests: each run targets one module so its resources can be asserted.
mock_provider "aws" {
  # Apply runs need syntactically valid ARNs.
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-2:123456789012:log-group:mock" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:us-east-2:123456789012:mock" }
  }
  mock_resource "aws_dynamodb_table" {
    defaults = {
      arn        = "arn:aws:dynamodb:us-east-2:123456789012:table/jobs"
      stream_arn = "arn:aws:dynamodb:us-east-2:123456789012:table/jobs/stream/2026-01-01T00:00:00.000"
    }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-2:123456789012:function:mock"
      invoke_arn = "arn:aws:apigateway:us-east-2:lambda:path/2015-03-31/functions/mock/invocations"
    }
  }
  mock_resource "aws_lambda_alias" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-2:123456789012:function:mock:live"
      invoke_arn = "arn:aws:apigateway:us-east-2:lambda:path/2015-03-31/functions/mock:live/invocations"
    }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      api_endpoint  = "https://mock.execute-api.us-east-2.amazonaws.com"
      execution_arn = "arn:aws:execute-api:us-east-2:123456789012:mock"
    }
  }
}

override_data {
  target = data.aws_partition.current
  values = { partition = "aws" }
}

variables {
  boundary = "arn:aws:iam::123456789012:policy/localledger-dev-workload-boundary"
}

run "edge_cache_policies" {
  command = plan

  module {
    source = "./modules/edge"
  }

  variables {
    name         = "localledger-dev"
    api_endpoint = "https://abc.execute-api.us-east-2.amazonaws.com"
    index_file   = "../platform/web/index.html"
  }

  assert {
    condition     = aws_cloudfront_distribution.web.default_cache_behavior[0].cache_policy_id == "658327ea-f89d-4fab-a63d-7e88639e58f6"
    error_message = "The S3 site must use CachingOptimized, which does not key on the viewer Host header."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.web.ordered_cache_behavior) == 2 && alltrue([for b in aws_cloudfront_distribution.web.ordered_cache_behavior : b.cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"])
    error_message = "Both API behaviors must use the caching-disabled policy."
  }
}

run "data_retention" {
  command = plan

  module {
    source = "./modules/data"
  }

  variables {
    name                  = "localledger-dev"
    reports_bucket_name   = "localledger-dev-reports"
    deletion_protection   = false
    alert_topic_arn       = "arn:aws:sns:us-east-2:123456789012:alarms"
    report_retention_days = 30
  }

  assert {
    condition     = [for r in aws_s3_bucket_lifecycle_configuration.reports.rule : r.expiration[0].days if r.id == "expire-reports"] == [30]
    error_message = "Report objects must expire after the retention period."
  }
}

run "identity_mfa" {
  command = plan

  module {
    source = "./modules/identity"
  }

  variables {
    name    = "localledger-dev"
    web_url = "https://ledger.example.com"
  }

  assert {
    condition     = aws_cognito_user_pool.this.mfa_configuration == "OPTIONAL" && aws_cognito_user_pool.this.software_token_mfa_configuration[0].enabled
    error_message = "Cognito must offer optional TOTP MFA."
  }
}

run "automation_boundary" {
  command = plan

  module {
    source = "./modules/automation"
  }

  variables {
    name                     = "localledger-dev-scheduled-job"
    aws_account_id           = "123456789012"
    expression               = "rate(1 day)"
    target_lambda_arn        = "arn:aws:lambda:us-east-2:123456789012:function:reports:live"
    alert_topic_arn          = "arn:aws:sns:us-east-2:123456789012:alarms"
    permissions_boundary_arn = var.boundary
  }

  assert {
    condition     = aws_iam_role.scheduler.permissions_boundary == var.boundary
    error_message = "The scheduler role must carry the workload permissions boundary."
  }
}

run "runtime_contract" {
  command = apply

  module {
    source = "./modules/runtime"
  }

  variables {
    name                         = "localledger-dev"
    jwt_issuer                   = "https://issuer.example.com"
    jwt_audience                 = ["client"]
    session_scope                = "session"
    ledger_read_scope            = "ledger.read"
    report_write_scope           = "report.write"
    ledger_owner_claim           = "sub"
    ledger_routes_enabled        = true
    ledger_date_index_ready      = false
    transactions_table_arn       = "arn:aws:dynamodb:us-east-2:123456789012:table/transactions"
    transactions_table_name      = "transactions"
    transactions_date_index_name = "by-date"
    reports_table_name           = "jobs"
    reports_table_arn            = "arn:aws:dynamodb:us-east-2:123456789012:table/jobs"
    reports_bucket_arn           = "arn:aws:s3:::reports"
    reports_bucket_name          = "reports"
    alert_topic_arn              = "arn:aws:sns:us-east-2:123456789012:alarms"
    log_retention_days           = 14
    archive_path                 = "unused.zip"
    archive_hash                 = "aGFzaA=="
    api_capacity                 = { rate_limit = 10, burst_limit = 20, memory_mib = 256, p95_alarm_ms = 1000 }
    report_retention_days        = 30
    permissions_boundary_arn     = var.boundary
  }

  assert {
    condition     = aws_iam_role.lambda.permissions_boundary == var.boundary
    error_message = "The API role must carry the workload permissions boundary."
  }

  assert {
    condition = (
      length(jsondecode(aws_iam_role_policy.lambda.policy).Statement) == 5 &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[1].Action == "dynamodb:GetItem" &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[1].Resource == var.transactions_table_arn &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[2].Action == "dynamodb:Query" &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[2].Resource == "${var.transactions_table_arn}/index/by-date" &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[3].Action == ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:Query"] &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[3].Resource == var.reports_table_arn &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[4].Action == "s3:GetObject" &&
      jsondecode(aws_iam_role_policy.lambda.policy).Statement[4].Resource == "${var.reports_bucket_arn}/reports/*"
    )
    error_message = "The API role must keep its exact least-privilege actions and resources."
  }

  assert {
    condition = (
      aws_apigatewayv2_route.ledger["transactions"].authorization_scopes == toset(["ledger.read"]) &&
      aws_apigatewayv2_route.ledger["transaction"].authorization_scopes == toset(["ledger.read"]) &&
      aws_apigatewayv2_route.ledger["report"].authorization_scopes == toset(["ledger.read"]) &&
      aws_apigatewayv2_route.ledger["create-report"].authorization_scopes == toset(["report.write"]) &&
      aws_apigatewayv2_route.session.authorization_scopes == toset(["session"])
    )
    error_message = "Each route must require its own OAuth scope."
  }

  assert {
    condition     = aws_apigatewayv2_route.health.authorizer_id == null && aws_apigatewayv2_route.session.authorization_type == "JWT"
    error_message = "Only the health route may be unauthenticated."
  }

  assert {
    condition     = aws_lambda_function.api.environment[0].variables["REPORT_RETENTION_DAYS"] == "30"
    error_message = "The API must advertise the report retention."
  }

  assert {
    condition     = strcontains(aws_apigatewayv2_stage.default.access_log_settings[0].format, "integrationError")
    error_message = "Access logs must record gateway and integration errors."
  }
}

run "runtime_rejects_plain_http_issuer" {
  command = plan

  module {
    source = "./modules/runtime"
  }

  variables {
    name                         = "localledger-dev"
    jwt_issuer                   = "http://issuer.example.com"
    jwt_audience                 = ["client"]
    session_scope                = "session"
    ledger_read_scope            = null
    report_write_scope           = null
    ledger_owner_claim           = null
    ledger_routes_enabled        = false
    ledger_date_index_ready      = false
    transactions_table_arn       = "arn:aws:dynamodb:us-east-2:123456789012:table/transactions"
    transactions_table_name      = "transactions"
    transactions_date_index_name = "by-date"
    reports_table_name           = "jobs"
    reports_table_arn            = "arn:aws:dynamodb:us-east-2:123456789012:table/jobs"
    reports_bucket_arn           = "arn:aws:s3:::reports"
    reports_bucket_name          = "reports"
    log_retention_days           = 14
    archive_path                 = "unused.zip"
    archive_hash                 = "aGFzaA=="
    api_capacity                 = { rate_limit = 10, burst_limit = 20, memory_mib = 256, p95_alarm_ms = 1000 }
    report_retention_days        = 30
    permissions_boundary_arn     = var.boundary
  }

  expect_failures = [var.jwt_issuer]
}

run "reports_contract" {
  command = apply

  module {
    source = "./modules/reports"
  }

  variables {
    name                         = "localledger-dev"
    environment                  = "dev"
    transactions_table_name      = "transactions"
    transactions_table_arn       = "arn:aws:dynamodb:us-east-2:123456789012:table/transactions"
    transactions_date_index_name = "by-date"
    reports_bucket_name          = "reports"
    reports_bucket_arn           = "arn:aws:s3:::reports"
    log_retention_days           = 14
    alert_topic_arn              = "arn:aws:sns:us-east-2:123456789012:alarms"
    archive_path                 = "unused.zip"
    archive_hash                 = "aGFzaA=="
    permissions_boundary_arn     = var.boundary
  }

  assert {
    condition     = aws_iam_role.worker.permissions_boundary == var.boundary && aws_iam_role.pipe.permissions_boundary == var.boundary
    error_message = "The worker and pipe roles must carry the workload permissions boundary."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.worker.policy).Statement :
      !contains(flatten([s.Resource]), var.transactions_table_arn)
    ])
    error_message = "The report worker must not access the transactions base table."
  }

  assert {
    condition     = jsondecode(aws_pipes_pipe.outbox.source_parameters[0].filter_criteria[0].filter[0].pattern).dynamodb.NewImage.status.S == ["QUEUED"]
    error_message = "The outbox pipe must forward only QUEUED job images."
  }

  assert {
    condition     = jsondecode(aws_sqs_queue.work.redrive_policy).maxReceiveCount == 5 && aws_lambda_function.worker.environment[0].variables["REPORT_MAX_RECEIVES"] == "5"
    error_message = "Queue redrive and the worker must agree on the maximum receive count."
  }

  assert {
    condition     = aws_dynamodb_table.jobs.ttl[0].attribute_name == "expiresAt" && aws_dynamodb_table.jobs.ttl[0].enabled
    error_message = "Report jobs must expire through the expiresAt TTL attribute."
  }

  assert {
    condition = alltrue([
      for key in ["Errors", "Throttles"] :
      length(aws_cloudwatch_metric_alarm.worker[key].alarm_actions) == 1
    ])
    error_message = "The report worker must alarm on errors and throttles."
  }
}
