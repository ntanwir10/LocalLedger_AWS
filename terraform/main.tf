locals {
  name               = "localledger-${var.environment}"
  use_cognito        = var.external_identity == null
  log_retention_days = var.environment == "prod" ? 30 : 14
  platform_source    = "${abspath(path.root)}/../platform"
  identity_issuer    = local.use_cognito ? module.identity[0].issuer : var.external_identity.issuer
  identity_audiences = local.use_cognito ? [module.identity[0].audience] : tolist(var.external_identity.audiences)
  session_scope      = local.use_cognito ? module.identity[0].session_scope : var.external_identity.session_scope
}

module "data" {
  source = "./modules/data"

  name                = local.name
  reports_bucket_name = "${local.name}-reports-${var.aws_account_id}-${var.aws_region}"
  deletion_protection = var.environment == "prod"
  alert_topic_arn     = aws_sns_topic.alarms.arn
}

module "runtime" {
  source = "./modules/runtime"

  name                    = local.name
  jwt_issuer              = local.identity_issuer
  jwt_audience            = local.identity_audiences
  session_scope           = local.session_scope
  transactions_table_arn  = module.data.transactions_table_arn
  transactions_table_name = module.data.transactions_table_name
  reports_bucket_arn      = module.data.reports_bucket_arn
  reports_bucket_name     = module.data.reports_bucket_name
  alert_topic_arn         = aws_sns_topic.alarms.arn
  log_retention_days      = local.log_retention_days
  api_source_dir          = "${local.platform_source}/api"
  archive_path            = "${abspath(path.root)}/.terraform/localledger-api.zip"
}

module "edge" {
  source = "./modules/edge"

  name          = local.name
  api_endpoint  = module.runtime.api_endpoint
  custom_domain = var.custom_domain
  index_file    = "${local.platform_source}/web/index.html"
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
}
