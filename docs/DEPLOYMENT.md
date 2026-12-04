# AWS bootstrap and delivery

The bootstrap root creates the state bucket and GitHub Actions roles for one environment. The platform root deploys the AWS resources and the site and Lambda files from the same commit. Use separate AWS accounts for `dev` and `prod` so application data, state, and deployment permissions have separate account boundaries.

## 1. Prepare AWS permissions

Before creating OIDC roles, create the four [GitHub environments and protection rules](#3-configure-github-environments). The environment variables can be set after bootstrap returns the role ARNs. The environment branch restrictions must already be in place when IAM begins trusting those environments.

Use an AWS CLI v2 profile backed by IAM Identity Center or another short-lived administrator session for bootstrap. Confirm its account and choose the platform region. The examples use `localledger-dev` and `us-east-2`.

```bash
export AWS_PROFILE=localledger-dev
export AWS_REGION=us-east-2
aws sts get-caller-identity --query Account --output text
```

Bootstrap attaches two sets of managed policies that you supply, `plan_policy_arns` and `apply_policy_arns`. Give the plan role configuration reads for the table below and give the apply role the corresponding provisioning permissions within that environment. Keep application data access out of the plan role. Bootstrap adds its own permissions for the state object, lock object, and plan transfer. Exclude the state bucket from your application policies.

| Area | Platform provisioning scope |
| --- | --- |
| Web and files | CloudFront distribution, origin access control, function and policies, and the web and reports S3 buckets. The web bucket also needs write access to its deployment objects. With a customer domain, permit reading its issued ACM certificate in `us-east-1`. |
| API and identity | API Gateway HTTP API and access logging, Lambda code, versions, aliases and invocation permissions, Cognito pool, app client, domain, and resource server. |
| Ledger and monitoring | DynamoDB tables, index, jobs stream and backups, CloudWatch log groups and alarms, SNS topic and configured subscriptions. |
| Reports | EventBridge Pipes source and target configuration, SQS work and dead-letter queues, Lambda worker version and alias, and the queue event source mapping. |
| Optional scheduler | EventBridge Scheduler schedule and SQS dead-letter queue. |
| IAM | Manage only the environment's `-api`, `-report-worker`, `-report-pipe`, and `-scheduled-job` roles. Constrain `iam:PassRole` to Lambda for the API and worker, Pipes for the pipe, and Scheduler for the optional schedule. The platform deployer does not need to administer GitHub OIDC trust or its own role. |

If you need a first deployment in a disposable AWS dev account that holds only synthetic data, the following example uses AWS-managed `ReadOnlyAccess` for planning and `PowerUserAccess` for provisioning. These policies grant broad account access. For a shared or production account, use narrower customer-managed policies based on the table. Copy the following workload role policy to a local file and replace `123456789012` with the dev AWS account ID. [AWS ReadOnlyAccess](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/ReadOnlyAccess.html) · [AWS PowerUserAccess](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/PowerUserAccess.html)

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:UpdateRole",
        "iam:UpdateAssumeRolePolicy", "iam:TagRole", "iam:UntagRole", "iam:ListRoleTags",
        "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy", "iam:ListRolePolicies",
        "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole"
      ],
      "Resource": [
        "arn:aws:iam::123456789012:role/localledger-dev-api",
        "arn:aws:iam::123456789012:role/localledger-dev-report-worker",
        "arn:aws:iam::123456789012:role/localledger-dev-report-pipe",
        "arn:aws:iam::123456789012:role/localledger-dev-scheduled-job"
      ]
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": [
        "arn:aws:iam::123456789012:role/localledger-dev-api",
        "arn:aws:iam::123456789012:role/localledger-dev-report-worker"
      ],
      "Condition": { "StringEquals": { "iam:PassedToService": "lambda.amazonaws.com" } }
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": "arn:aws:iam::123456789012:role/localledger-dev-report-pipe",
      "Condition": { "StringEquals": { "iam:PassedToService": "pipes.amazonaws.com" } }
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": "arn:aws:iam::123456789012:role/localledger-dev-scheduled-job",
      "Condition": { "StringEquals": { "iam:PassedToService": "scheduler.amazonaws.com" } }
    }
  ]
}
```

```bash
aws iam create-policy --policy-name localledger-dev-workload-roles \
  --policy-document file://localledger-dev-workload-roles.json \
  --query Policy.Arn --output text
```

For that disposable account, set the values below in the bootstrap input file and replace the sample account ID with yours. Prefer the policy ARNs supplied by your AWS administrator for shared or production accounts.

```hcl
plan_policy_arns = ["arn:aws:iam::aws:policy/ReadOnlyAccess"]
apply_policy_arns = [
  "arn:aws:iam::aws:policy/PowerUserAccess",
  "arn:aws:iam::123456789012:policy/localledger-dev-workload-roles",
]
```

For an existing environment, have the AWS administrator publish and activate an updated version of the workload-role policy before planning the upgrade. If the policy ARN changes, run the bootstrap plan and apply first to attach it. In shared accounts, upgrade the provisioning policy for Pipes, SQS, Lambda event source mappings, and Lambda version and alias management at the same time. Keep the new role and service grants scoped to the target environment.

## 2. Bootstrap each environment

Use Terraform 1.17.2 for parity with CI. Run this once per environment in separate, trusted checkouts or working directories. The bootstrap root initially stores state locally. Secure and back up that state or migrate it to your organization's pre-existing infrastructure backend. The platform state bucket is independent of bootstrap state.

```bash
cd terraform/bootstrap
cp terraform.tfvars.example terraform.tfvars
# Edit environment, aws_account_id, aws_region and the policy ARNs.
terraform init -input=false -lockfile=readonly
terraform plan -input=false -out=bootstrap.tfplan
terraform show bootstrap.tfplan
terraform apply bootstrap.tfplan
terraform output
```

If IAM already contains `token.actions.githubusercontent.com` in the target account, pass its ARN in `existing_oidc_provider_arn`. Otherwise bootstrap creates it. If deploying a fork, set `github_repository`, `github_owner_id`, and `github_repository_id` from `gh api repos/OWNER/REPO`. Enable immutable OIDC subjects for the fork if necessary. This repository was created after July 15, 2026 and uses immutable subjects. The role trust matches the exact `repo:OWNER@OWNER_ID/REPO@REPO_ID:environment:NAME` subject and `sts.amazonaws.com` audience. [GitHub OIDC subject formats](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims)

The `state_bucket` output identifies the encrypted, versioned bucket. Each role can list that environment's bucket and read `localledger/<environment>/terraform.tfstate`. Both roles can update its `.tflock` object. The bucket policy denies state and plan deletion to both CI roles and reserves bucket administration for operators. It reserves state writes for the apply role and reviewed plan writes for the plan role. The plan bundle uses `localledger/<environment>/plans/`, where S3 lifecycle expiration starts after one day. State versions use a separate prefix. [S3 backend access and locking](https://developer.hashicorp.com/terraform/language/backend/s3)

## 3. Configure GitHub environments

Before bootstrap, create `dev-plan`, `dev`, `prod-plan`, and `prod`. Restrict deployment branches to `main` on all four environments. Require the `Validate platform` CI check on `main`. On `prod`, require an independent reviewer, enable prevention of self-review, and disable administrator bypass. The production apply job checks the recorded approval before it requests AWS credentials. Development deploys on manual dispatch and can also pause for an environment review if configured. [GitHub environment protection rules](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)

After bootstrap, set these variables from its outputs and the selected AWS account and region.

| Variable | Set in | Value |
| --- | --- | --- |
| `AWS_ACCOUNT_ID` | Both environments for each deployment | The environment's 12-digit AWS account ID |
| `AWS_REGION` | Both | Bootstrap and platform region |
| `TF_STATE_BUCKET` | Both | Bootstrap output `state_bucket` |
| `AWS_ROLE_ARN` | `<env>-plan` | Bootstrap output `plan_role_arn` |
| `AWS_ROLE_ARN` | `<env>` | Bootstrap output `apply_role_arn` |
| `TF_PLATFORM_VARIABLES` | `<env>-plan`, optional | JSON object with top-level keys `alert_email`, `custom_domain`, `external_identity`, `scheduled_job`, `api_capacity`, `report_worker_max_concurrency`, or `ledger_date_index_ready` from the [Terraform inputs](../terraform/variables.tf) |

Keep `TF_PLATFORM_VARIABLES` free of credentials and customer data. Plan and apply account, region, and state bucket settings must match. Leave configuration fields absent to use the Terraform defaults. Use the [AWS platform operations guide](OPERATIONS.md) for DNS, authenticated checks, and alert subscription setup.

Set `ledger_date_index_ready` to `true` after reconciling the environment's booking keys and index. This enables date queries and report creation. See the [migration procedure](MIGRATION.md#verify-the-booking-date-index).

## 4. Plan, approve, apply, and verify

```mermaid
flowchart LR
  PR[Open PR or push to main] --> CI[Validate Terraform and run offline tests]
  Dispatch[Dispatch dev or prod from main] --> Gate[Re-run validation for this commit]
  Gate --> ZIP[Build and verify both Lambda handlers in one ZIP]
  ZIP --> Plan[Plan with environment plan role]
  Plan -->|Write-once bundle| S3[(Private S3 plan prefix)]
  Plan -->|Resource action summary| Review[Independent production review]
  Plan -->|Development dispatch| Apply
  S3 --> Apply[Verify checksum and apply the saved plan]
  Review --> Apply
  Apply --> Smoke[Check the web route and API status codes]
```

1. Open **Actions → Deploy LocalLedger platform → Run workflow**. Select `main` and the intended environment. Deploy `dev` first and complete its smoke and operational checks before dispatching `prod`.
2. Inspect the workflow's Terraform resource action summary and the exact commit. Review the full saved plan from an authorized terminal when you need property-level details, especially for IAM, stateful changes, or replacements. Its S3 key is `localledger/<environment>/plans/<run-id>/<attempt>.tar.gz`. Treat the bundle as sensitive because Terraform plans can contain state and input values. [Terraform saved plans](https://developer.hashicorp.com/terraform/cli/commands/plan#out-filename)
3. Approve the environment if configured. Production requires an independent review. The apply job rechecks `main`, the bundle SHA-256, and the AWS target. For production it also verifies recorded independent approval. The job restores the exact Lambda archive and applies the saved plan while holding the state lock. Terraform publishes changed functions and advances their `live` aliases. The job then checks the default CloudFront hostname, public health route, and authorization for protected routes.
4. Complete authenticated and custom-domain checks in the [operations guide](OPERATIONS.md). For a stale, expired, or failed run, inspect remote state and dispatch a new workflow with a fresh plan and review. Terraform can record partial progress when a provider operation fails.
