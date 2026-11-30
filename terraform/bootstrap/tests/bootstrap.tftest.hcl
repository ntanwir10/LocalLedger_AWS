mock_provider "aws" {}

variables {
  environment                = "prod"
  aws_account_id             = "123456789012"
  aws_region                 = "us-east-2"
  existing_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  plan_policy_arns           = ["arn:aws:iam::123456789012:policy/platform-plan"]
  apply_policy_arns          = ["arn:aws:iam::123456789012:policy/platform-apply"]
}

run "roles_have_separate_immutable_subjects" {
  command = plan

  assert {
    condition = alltrue([
      for role, environment in { plan = "prod-plan", apply = "prod" } :
      tomap(jsondecode(aws_iam_role.github[role].assume_role_policy).Statement[0].Condition.StringEquals) == tomap({
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = "repo:ntanwir10@9935007/LocalLedger_AWS@1475412226:environment:${environment}"
      })
    ])
    error_message = "Plan and apply roles should trust their own GitHub environments and the immutable repository identity."
  }

  assert {
    condition = (
      output.state_key == "localledger/prod/terraform.tfstate" &&
      one(one(aws_s3_bucket_lifecycle_configuration.plans.rule).filter).prefix == "localledger/prod/plans/"
    )
    error_message = "Plan expiry must cover the environment plan prefix without including platform state."
  }
}

run "bucket_policy_keeps_state_and_plan_write_roles_separate" {
  command = apply

  override_resource {
    target = aws_s3_bucket.state
    values = { arn = "arn:aws:s3:::localledger-prod-123456789012-us-east-2-tfstate" }
  }

  override_resource {
    target = aws_iam_role.github["plan"]
    values = { arn = "arn:aws:iam::123456789012:role/localledger-prod-ci-plan" }
  }

  override_resource {
    target = aws_iam_role.github["apply"]
    values = { arn = "arn:aws:iam::123456789012:role/localledger-prod-ci-apply" }
  }

  assert {
    condition = alltrue([
      for role, path in { plan = "terraform.tfstate", apply = "plans/*" } :
      anytrue([
        for statement in jsondecode(aws_s3_bucket_policy.state.policy).Statement :
        statement.Effect == "Deny" &&
        try(statement.Action == "s3:PutObject", false) &&
        try(statement.Resource == "${aws_s3_bucket.state.arn}/localledger/prod/${path}", false) &&
        try(statement.Condition.ArnEquals["aws:PrincipalArn"] == aws_iam_role.github[role].arn, false)
      ])
    ])
    error_message = "The bucket must deny state writes from the plan role and plan writes from the apply role."
  }
}
