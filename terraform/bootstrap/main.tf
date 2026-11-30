locals {
  name              = "localledger-${var.environment}"
  state_key         = "localledger/${var.environment}/terraform.tfstate"
  oidc_host         = "token.actions.githubusercontent.com"
  oidc_provider     = var.existing_oidc_provider_arn != null ? var.existing_oidc_provider_arn : aws_iam_openid_connect_provider.github[0].arn
  github_repo_parts = split("/", var.github_repository)
  github_subject    = "repo:${local.github_repo_parts[0]}@${var.github_owner_id}/${local.github_repo_parts[1]}@${var.github_repository_id}"
  state_object_arn  = "${aws_s3_bucket.state.arn}/${local.state_key}"
  plan_objects_arn  = "${aws_s3_bucket.state.arn}/localledger/${var.environment}/plans/*"
  role_environments = {
    plan  = "${var.environment}-plan"
    apply = var.environment
  }
  platform_policy_attachments = merge(
    { for arn in var.plan_policy_arns : "plan:${arn}" => { role = "plan", arn = arn } },
    { for arn in var.apply_policy_arns : "apply:${arn}" => { role = "apply", arn = arn } },
  )
}

resource "aws_s3_bucket" "state" {
  bucket = "${local.name}-${var.aws_account_id}-${var.aws_region}-tfstate"

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "RequireTLS"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "DenyCIBucketAdministration"
        Effect    = "Deny"
        Principal = "*"
        NotAction = ["s3:GetBucketLocation", "s3:ListBucket"]
        Resource  = aws_s3_bucket.state.arn
        Condition = { ArnEquals = { "aws:PrincipalArn" = values(aws_iam_role.github)[*].arn } }
      },
      {
        Sid       = "DenyCIStateAndPlanDeletes"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:DeleteObject", "s3:DeleteObjectVersion"]
        Resource  = [local.state_object_arn, local.plan_objects_arn]
        Condition = { ArnEquals = { "aws:PrincipalArn" = values(aws_iam_role.github)[*].arn } }
      },
      {
        Sid       = "DenyPlanRoleStateWrites"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = local.state_object_arn
        Condition = { ArnEquals = { "aws:PrincipalArn" = aws_iam_role.github["plan"].arn } }
      },
      {
        Sid       = "DenyApplyRolePlanWrites"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = local.plan_objects_arn
        Condition = { ArnEquals = { "aws:PrincipalArn" = aws_iam_role.github["apply"].arn } }
      },
    ]
  })
}

resource "aws_s3_bucket_lifecycle_configuration" "plans" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-deployment-plans"
    status = "Enabled"

    filter {
      prefix = "localledger/${var.environment}/plans/"
    }

    expiration {
      days = 1
    }

    noncurrent_version_expiration {
      noncurrent_days = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.existing_oidc_provider_arn == null ? 1 : 0
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "github" {
  for_each = local.role_environments
  name     = "${local.name}-ci-${each.key}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.oidc_provider }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.oidc_host}:aud" = "sts.amazonaws.com"
          "${local.oidc_host}:sub" = "${local.github_subject}:environment:${each.value}"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "state" {
  for_each = local.role_environments
  name     = "terraform-state"
  role     = aws_iam_role.github[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListStateBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
        Resource = aws_s3_bucket.state.arn
      },
      {
        Sid      = "AccessState"
        Effect   = "Allow"
        Action   = each.key == "plan" ? ["s3:GetObject"] : ["s3:GetObject", "s3:PutObject"]
        Resource = local.state_object_arn
      },
      {
        Sid      = "ManageLock"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${local.state_object_arn}.tflock"
      },
      {
        Sid      = "TransferReviewedPlans"
        Effect   = "Allow"
        Action   = each.key == "plan" ? ["s3:PutObject"] : ["s3:GetObject"]
        Resource = local.plan_objects_arn
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "platform" {
  for_each   = local.platform_policy_attachments
  role       = aws_iam_role.github[each.value.role].name
  policy_arn = each.value.arn
}
