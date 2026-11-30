# LocalLedger on AWS

LocalLedger's AWS infrastructure carries forward the serverless design from the original Azure repository. Terraform provisions the edge, API, identity, data, monitoring, and optional job scheduling. GitHub Actions verifies changes, deploys the saved plan with short-lived AWS credentials, and requires an independent production review.

The published Azure repository contained Terraform and architecture artifacts. This repository deploys a working **platform smoke surface** with a static page, a public health endpoint, and an authenticated session endpoint. Those checks give a later application port a concrete infrastructure baseline. [Original Azure source](https://github.com/ntanwir10/localLedger/tree/705d8cd1e99e8eb55b591fa6397315e17ae04362)

## Documentation

| Guide | What it covers |
| --- | --- |
| [Architecture](ARCHITECTURE.md) | Azure-to-AWS mapping, component diagram, application flowchart, trust boundaries, and design choices |
| [Deployment](docs/DEPLOYMENT.md) | State and IAM bootstrap, GitHub environments, the reviewed plan workflow, and permissions |
| [Operations](docs/OPERATIONS.md) | Endpoint verification, Cognito sign-in, domains, alarms, scheduled jobs, costs, and recovery |
| [Azure migration](docs/MIGRATION.md) | Inventory, identity mapping, ledger and document transfers, reconciliation, cutover, and rollback |

## Repository layout

```text
.github/workflows/        Pull request checks and manual AWS deployments
docs/                     Deployment, operations, and migration guides
platform/
  api/                    Node.js Lambda smoke handler and tests
  web/                    Static origin smoke page
terraform/
  bootstrap/              State bucket, GitHub OIDC trust, and CI roles
  modules/
    automation/           Optional EventBridge schedule, DLQ, alarm
    data/                 DynamoDB ledger, private reports bucket, alarms
    edge/                 CloudFront, private site bucket, SPA routing
    identity/             Cognito user pool, public client, OAuth scope
    runtime/              HTTP API, Lambda, IAM, logs, alarms
  tests/                  Credential-free Terraform plans with mocked providers
  *.tf                    Shared application root for dev and prod
  *.tfvars.example        Example environment inputs
```

## Validate locally

Use Terraform and Node.js 24. The first `init` needs access to the Terraform registry to download the locked providers. The checks use neither cloud credentials nor remote state.

```sh
terraform fmt -check -recursive terraform
terraform -chdir=terraform init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform validate
terraform -chdir=terraform test
terraform -chdir=terraform/bootstrap init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/bootstrap validate
terraform -chdir=terraform/bootstrap test
node --test platform/api/*.test.mjs terraform/modules/edge/rewrite.test.mjs
```

## Deploy development

1. Choose a development AWS account and a region that meets your residency requirements. Set up GitHub deployment protections, then create the state bucket and OIDC roles by following [Deployment](docs/DEPLOYMENT.md).
2. Set the deployment variables on `dev-plan` and `dev`. Run the deployment workflow from `main`. The plan and apply jobs use distinct AWS roles. Enable a development environment review if you want the apply job to wait for approval.
3. Check the deployed CloudFront URL and endpoint behavior. Configure an invited Cognito test user or your verified external issuer to check the authenticated route. [Operations](docs/OPERATIONS.md)

Dev and prod share the modules and use different backend keys, deployment roles, and environment approvals. Prefer separate AWS accounts. The application provider checks the expected account ID, and the production table and managed user pool enable deletion protection. The reports bucket has Terraform deletion protection in both environments.
