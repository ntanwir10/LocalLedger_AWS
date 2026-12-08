data "aws_partition" "current" {}

locals {
  name                  = "localledger-${var.environment}"
  use_cognito           = var.external_identity == null
  log_retention_days    = var.environment == "prod" ? 30 : 14
  archive_path          = "${path.root}/.terraform/localledger-lambdas.zip"
  archive_hash          = fileexists(local.archive_path) ? filebase64sha256(local.archive_path) : null
  identity_issuer       = local.use_cognito ? module.identity[0].issuer : var.external_identity.issuer
  identity_audiences    = local.use_cognito ? [module.identity[0].audience] : tolist(var.external_identity.audiences)
  session_scope         = local.use_cognito ? module.identity[0].session_scope : var.external_identity.session_scope
  ledger_read_scope     = local.use_cognito ? module.identity[0].ledger_read_scope : var.external_identity.ledger_read_scope
  report_write_scope    = local.use_cognito ? module.identity[0].report_write_scope : var.external_identity.report_write_scope
  ledger_owner_claim    = local.use_cognito ? "sub" : var.external_identity.owner_claim
  ledger_routes_enabled = local.use_cognito ? true : var.external_identity.owner_claim != null
  report_retention_days = 30
  # Created by the bootstrap root.
  permissions_boundary_arn = "arn:${data.aws_partition.current.partition}:iam::${var.aws_account_id}:policy/${local.name}-workload-boundary"
}

module "data" {
  source = "./modules/data"

  name                = local.name
  reports_bucket_name = "${local.name}-reports-${var.aws_account_id}-${var.aws_region}"
  deletion_protection = var.environment == "prod"
  alert_topic_arn     = aws_sns_topic.alarms.arn

  report_retention_days = local.report_retention_days
}

module "runtime" {
  source = "./modules/runtime"

  name                         = local.name
  jwt_issuer                   = local.identity_issuer
  jwt_audience                 = local.identity_audiences
  session_scope                = local.session_scope
  ledger_read_scope            = local.ledger_read_scope
  report_write_scope           = local.report_write_scope
  ledger_owner_claim           = local.ledger_owner_claim
  ledger_routes_enabled        = local.ledger_routes_enabled
  ledger_date_index_ready      = var.ledger_date_index_ready
  transactions_table_arn       = module.data.transactions_table_arn
  transactions_table_name      = module.data.transactions_table_name
  transactions_date_index_name = module.data.transactions_date_index_name
  reports_table_name           = module.reports.jobs_table_name
  reports_table_arn            = module.reports.jobs_table_arn
  reports_bucket_arn           = module.data.reports_bucket_arn
  reports_bucket_name          = module.data.reports_bucket_name
  alert_topic_arn              = aws_sns_topic.alarms.arn
  log_retention_days           = local.log_retention_days
  archive_path                 = local.archive_path
  archive_hash                 = local.archive_hash
  api_capacity                 = var.api_capacity
  report_retention_days        = local.report_retention_days
  permissions_boundary_arn     = local.permissions_boundary_arn
}

module "reports" {
  source = "./modules/reports"

  name                         = local.name
  environment                  = var.environment
  transactions_table_name      = module.data.transactions_table_name
  transactions_table_arn       = module.data.transactions_table_arn
  transactions_date_index_name = module.data.transactions_date_index_name
  reports_bucket_name          = module.data.reports_bucket_name
  reports_bucket_arn           = module.data.reports_bucket_arn
  log_retention_days           = local.log_retention_days
  alert_topic_arn              = aws_sns_topic.alarms.arn
  archive_path                 = local.archive_path
  archive_hash                 = local.archive_hash
  worker_max_concurrency       = var.report_worker_max_concurrency
  permissions_boundary_arn     = local.permissions_boundary_arn
}

module "edge" {
  source = "./modules/edge"

  name          = local.name
  api_endpoint  = module.runtime.api_endpoint
  index_file    = "${path.root}/../platform/web/index.html"
  custom_domain = var.custom_domain
}

module "identity" {
  source = "./modules/identity"
  count  = local.use_cognito ? 1 : 0

  name                = local.name
  web_url             = module.edge.web_url
  deletion_protection = var.environment == "prod"
}

module "automation" {
  source = "./modules/automation"
  count  = var.scheduled_job == null ? 0 : 1

  name              = "${local.name}-scheduled-job"
  aws_account_id    = var.aws_account_id
  expression        = var.scheduled_job.expression
  target_lambda_arn = var.scheduled_job.target_lambda_arn
  alert_topic_arn   = aws_sns_topic.alarms.arn

  permissions_boundary_arn = local.permissions_boundary_arn
}
