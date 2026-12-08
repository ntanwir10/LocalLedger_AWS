mock_provider "aws" {}

# The mock returns a random partition, which the provider rejects in ARNs.
override_data {
  target = data.aws_partition.current
  values = { partition = "aws" }
}

override_data {
  target = module.reports.data.aws_partition.current
  values = { partition = "aws" }
}

variables {
  aws_account_id = "123456789012"
  aws_region     = "us-east-2"
}

run "development_platform" {
  command = plan

  variables {
    environment = "dev"
  }

  assert {
    condition     = length(module.identity) == 1 && length(module.automation) == 0
    error_message = "The default deployment must have managed auth and no scheduled worker."
  }

  assert {
    condition     = output.transactions_table_name == "localledger-dev-transactions"
    error_message = "Development ledger storage must be scoped to dev."
  }

  assert {
    condition     = output.reports_bucket_name == "localledger-dev-reports-123456789012-us-east-2"
    error_message = "The reports bucket must be scoped to the environment, account and region."
  }

  assert {
    condition     = local.ledger_routes_enabled && !var.ledger_date_index_ready
    error_message = "Managed auth enables ledger routes while date access defaults to disabled."
  }

  assert {
    condition     = output.api_alias_name == "live" && output.report_worker_alias_name == "live"
    error_message = "The API and report worker must expose their published aliases."
  }
}

run "production_with_external_identity_and_schedule" {
  command = plan

  variables {
    environment = "prod"
    custom_domain = {
      hostname        = "ledger.example.com"
      certificate_arn = "arn:aws:acm:us-east-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    }
    external_identity = {
      issuer        = "https://login.microsoftonline.com/example-tenant/v2.0"
      audiences     = ["example-client"]
      session_scope = "user_impersonation"
    }
    scheduled_job = {
      expression        = "rate(1 day)"
      target_lambda_arn = "arn:aws:lambda:us-east-2:123456789012:function:reports:live"
    }
  }

  assert {
    condition     = length(module.identity) == 0 && length(module.automation) == 1
    error_message = "A verified external issuer must skip Cognito and the configured schedule must be wired."
  }

  assert {
    condition     = output.web_url == "https://ledger.example.com" && output.authentication.issuer == var.external_identity.issuer && output.authentication.session_scope == "user_impersonation"
    error_message = "Production must expose the configured domain and exact issuer and scope."
  }

  assert {
    condition     = !local.ledger_routes_enabled
    error_message = "A legacy external issuer must leave the ledger routes disabled."
  }
}

run "production_with_ledger_identity" {
  command = plan

  variables {
    environment             = "prod"
    ledger_date_index_ready = true
    external_identity = {
      issuer             = "https://example.com/tenant"
      audiences          = ["example-client"]
      session_scope      = "session"
      owner_claim        = "oid"
      ledger_read_scope  = "ledger.read"
      report_write_scope = "report.write"
    }
  }

  assert {
    condition     = local.ledger_routes_enabled && local.ledger_owner_claim == "oid" && output.authentication.ledger_read_scope == "ledger.read" && output.authentication.report_write_scope == "report.write"
    error_message = "A complete external issuer contract must enable ledger routes with its own claim and scopes."
  }
}

run "reject_wrong_account_worker" {
  command = plan

  variables {
    environment = "dev"
    scheduled_job = {
      expression        = "rate(1 day)"
      target_lambda_arn = "arn:aws:lambda:us-east-2:999999999999:function:reports:live"
    }
  }

  expect_failures = [var.scheduled_job]
}
