mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }

  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
}

variables {
  environment                = "prod"
  aws_account_id             = "123456789012"
  aws_region                 = "us-east-2"
  existing_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  github_repository          = "ntanwir10/LocalLedger_AWS"
  github_owner_id            = "9935007"
  github_repository_id       = "1475412226"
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

run "workload_boundary_is_narrow" {
  command = plan

  assert {
    condition     = aws_iam_policy.workload_boundary.name == "localledger-prod-workload-boundary"
    error_message = "The boundary name must match what the platform root references."
  }

  assert {
    condition = alltrue(flatten([
      for statement in jsondecode(aws_iam_policy.workload_boundary.policy).Statement : [
        for action in flatten([statement.Action]) :
        statement.Effect == "Allow" && action != "*" && !startswith(action, "iam:") && !endswith(action, ":*")
      ]
    ]))
    error_message = "The boundary must not allow iam:*, service wildcards or *."
  }

  assert {
    condition = alltrue(flatten([
      for statement in jsondecode(aws_iam_policy.workload_boundary.policy).Statement : [
        for resource in flatten([statement.Resource]) :
        resource != "*" && startswith(resource, "arn:aws:")
      ]
    ]))
    error_message = "Every boundary resource must be a scoped ARN."
  }
}

run "apply_role_gets_guarded_workload_roles_policy" {
  command = apply

  override_resource {
    target = aws_iam_policy.workload_boundary
    values = { arn = "arn:aws:iam::123456789012:policy/localledger-prod-workload-boundary" }
  }

  override_resource {
    target = aws_iam_policy.workload_roles
    values = { arn = "arn:aws:iam::123456789012:policy/localledger-prod-workload-roles" }
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_policy.workload_roles.policy).Statement :
      statement.Sid == "WriteWorkloadRolesWithBoundary" ? (
        toset(statement.Action) == toset(["iam:CreateRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:PutRolePermissionsBoundary"]) &&
        statement.Condition.StringEquals["iam:PermissionsBoundary"] == "arn:aws:iam::123456789012:policy/localledger-prod-workload-boundary"
      ) : true
      ]) && anytrue([
      for statement in jsondecode(aws_iam_policy.workload_roles.policy).Statement :
      statement.Sid == "WriteWorkloadRolesWithBoundary"
    ])
    error_message = "Role writes must be conditioned on the workload boundary."
  }

  assert {
    condition = anytrue([
      for statement in jsondecode(aws_iam_policy.workload_roles.policy).Statement :
      statement.Effect == "Deny" && statement.Action == "iam:DeleteRolePermissionsBoundary"
    ])
    error_message = "Removing the boundary must be denied."
  }

  assert {
    condition = anytrue([
      for statement in jsondecode(aws_iam_policy.workload_roles.policy).Statement :
      statement.Effect == "Deny" && contains(statement.Action, "iam:CreatePolicyVersion") &&
      contains(statement.Resource, "arn:aws:iam::123456789012:policy/localledger-prod-workload-boundary") &&
      contains(statement.Resource, "arn:aws:iam::123456789012:policy/localledger-prod-workload-roles")
    ])
    error_message = "CI must not be able to edit the boundary or workload-roles policies."
  }

  assert {
    condition = (
      aws_iam_role_policy_attachment.workload_roles.role == "localledger-prod-ci-apply" &&
      !contains([for a in values(aws_iam_role_policy_attachment.platform) : a.policy_arn], aws_iam_policy.workload_roles.arn)
    )
    error_message = "Only the apply role gets the workload-roles policy."
  }
}

run "github_identity_must_be_explicit" {
  command = plan

  variables {
    github_repository = "not-a-repo"
  }

  expect_failures = [var.github_repository]
}
