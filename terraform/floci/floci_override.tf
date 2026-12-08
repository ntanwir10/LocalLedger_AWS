# Floci local runs only. terraform/floci/run.sh copies this file into a root as
# floci_override.tf (git-ignored) and removes it afterwards; CI and real deploys never load it.
terraform {
  backend "local" {
    path = "floci.tfstate"
  }
}

provider "aws" {
  # Floci's fixed fake credentials; allowed_account_ids still requires account 000000000000.
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  s3_use_path_style           = true

  endpoints {
    apigatewayv2 = "http://localhost:4566"
    cloudfront   = "http://localhost:4566"
    cloudwatch   = "http://localhost:4566"
    cognitoidp   = "http://localhost:4566"
    dynamodb     = "http://localhost:4566"
    iam          = "http://localhost:4566"
    lambda       = "http://localhost:4566"
    logs         = "http://localhost:4566"
    pipes        = "http://localhost:4566"
    s3           = "http://localhost:4566"
    scheduler    = "http://localhost:4566"
    sns          = "http://localhost:4566"
    sqs          = "http://localhost:4566"
    sts          = "http://localhost:4566"
  }
}
