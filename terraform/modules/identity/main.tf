terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

variable "name" {
  description = "Resource name prefix for this environment."
  type        = string
}

variable "web_url" {
  description = "Public site URL without a trailing slash, used for the OAuth callback and logout."
  type        = string
}

variable "deletion_protection" {
  description = "Protect the user pool against accidental deletion."
  type        = bool
  default     = false
}

data "aws_region" "current" {}

resource "aws_cognito_user_pool" "this" {
  name                     = var.name
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  deletion_protection      = var.deletion_protection ? "ACTIVE" : "INACTIVE"
  user_pool_tier           = "LITE"

  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  username_configuration {
    case_sensitive = false
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_numbers                  = true
    require_symbols                  = true
    require_uppercase                = true
    temporary_password_validity_days = 3
  }
}

resource "aws_cognito_resource_server" "this" {
  user_pool_id = aws_cognito_user_pool.this.id
  identifier   = "ledger"
  name         = "LocalLedger API"

  scope {
    scope_name        = "session.read"
    scope_description = "Check the authenticated LocalLedger API session."
  }

  scope {
    scope_name        = "transactions.read"
    scope_description = "Read transactions belonging to the signed-in owner."
  }

  scope {
    scope_name        = "reports.write"
    scope_description = "Request and retrieve reports belonging to the signed-in owner."
  }
}

resource "aws_cognito_user_pool_client" "web" {
  name                                 = "${var.name}-web"
  user_pool_id                         = aws_cognito_user_pool.this.id
  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = concat(["openid"], aws_cognito_resource_server.this.scope_identifiers)
  callback_urls                        = ["${var.web_url}/auth/callback"]
  default_redirect_uri                 = "${var.web_url}/auth/callback"
  logout_urls                          = ["${var.web_url}/"]
  supported_identity_providers         = ["COGNITO"]
  prevent_user_existence_errors        = "ENABLED"
  enable_token_revocation              = true
  explicit_auth_flows                  = ["ALLOW_REFRESH_TOKEN_AUTH"]
  access_token_validity                = 15
  id_token_validity                    = 15
  refresh_token_validity               = 1

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
}

resource "aws_cognito_user_pool_domain" "this" {
  domain                = "${var.name}-${substr(sha256(aws_cognito_user_pool.this.id), 0, 12)}"
  user_pool_id          = aws_cognito_user_pool.this.id
  managed_login_version = 1
}
