# LocalLedger AWS architecture

LocalLedger keeps the Azure design's serverless split between a static browser origin, an API, a user-partitioned ledger, and private report storage. The AWS platform provides deployment smoke checks, owner-scoped transaction reads, and asynchronous report generation. Compatibility with the original application depends on recovering its deployed source and contracts. The reviewed Azure `master` commit is `705d8cd1e99e8eb55b591fa6397315e17ae04362`. [Azure source tree](https://github.com/ntanwir10/localLedger/tree/705d8cd1e99e8eb55b591fa6397315e17ae04362)

## Component diagram

[![LocalLedger on AWS showing CloudFront, the static site, the JWT-protected API, the ledger and report jobs tables, the report queue, worker, and private reports bucket, monitoring, and optional scheduling](docs/localledger-architecture.svg)](https://ntanwir10.github.io/LocalLedger_AWS/)

Open the [interactive Archify diagram](https://ntanwir10.github.io/LocalLedger_AWS/) to explore components, source links, and deployment notes.

The component diagram shows the current ledger and report platform: the API, the transactions and report jobs tables, the report queue and worker, the private reports bucket, monitoring, and the optional schedule.

### Ledger and report flow

```mermaid
flowchart LR
  Client[Authenticated client] --> Edge[CloudFront]
  Edge --> Gateway[HTTP API with JWT scopes]
  Gateway --> API[API Lambda live alias]
  API -->|Owner and transaction ID| Ledger[(Transactions table)]
  API -->|Date listing after index verification| Index[(Owner and booking-date index)]
  API -->|Idempotent creation after index verification| Jobs[(Report jobs table)]
  Jobs -->|Queued job stream| Pipe[EventBridge Pipes]
  Pipe -->|Job keys| Work[SQS work queue]
  Pipe -->|Delivery failure| OutboxDLQ[Delivery dead-letter queue]
  Work --> Worker[Worker Lambda live alias]
  Work -->|Retries exhausted| WorkerDLQ[Worker dead-letter queue]
  Worker -->|Owner-scoped pages| Index
  Worker -->|Lease and status| Jobs
  Worker -->|Write-once NDJSON| Bucket[(Private reports bucket)]
  API -.->|Presign a succeeded report URL| Bucket
  Client -->|Download with signed URL| Bucket
  Operator[Operator replay] -->|Aged job keys from the jobs table| Work
```

Terraform publishes changed Lambda versions from the reviewed ZIP and advances both `live` aliases. The API derives the owner from the verified JWT. The index is eventually consistent. Keep date listing and report creation disabled until [booking keys and index entries are verified](docs/MIGRATION.md#verify-the-booking-date-index). The worker holds a conditional job lease and writes objects with a create-only condition. [Stalled job recovery](docs/OPERATIONS.md#recover-stalled-report-jobs)

## Azure-to-AWS mapping

The checked-in Azure defaults were East US 2, Node.js 20, Static Web Apps Free, and authentication disabled. The README describes Node.js 22, Static Web Apps Standard, Azure AD B2C, Key Vault, and private endpoints. The published Terraform used connection strings in Function settings and defined no Key Vault or private endpoints. Treat any different live settings as discovery inputs. [Azure Terraform defaults](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/variables.tf) · [Function settings](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L270-L283) · [Azure README](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/README.md)

| Azure source | AWS implementation |
| --- | --- |
| Static Web App and CORS to a separate Function App hostname | CloudFront routes browser pages to a private S3 REST origin through Origin Access Control and sends `/api` and `/api/*` to API Gateway. The same public URL serves both. Browser navigation falls back to the HTML entry point on the static behavior. API caching is disabled and the bearer token is forwarded. [Azure hosting](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L234-L292) · [CloudFront origin policy](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html) |
| Linux Node.js Functions on a Y1 consumption plan | API Gateway invokes a Node.js 24 Lambda alias. `GET /api/health` is public. The session, ledger and report routes require their configured JWT scopes. The handler checks subject and scope again. [HTTP API JWT authorizers](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-jwt-authorizer.html) |
| Cosmos DB NoSQL, `ledger.transactions`, 400 RU/s, `/userId` partition and Session consistency by default | DynamoDB on-demand with string keys `ownerId` and `transactionId`, encryption at rest, and point-in-time recovery. Detail reads are strongly consistent. Chronological listing and report generation query the eventually consistent index by owner and booking key. [Azure ledger definition](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L69-L100) · [DynamoDB read consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html) |
| Private `reports` Blob container sharing the Functions host storage account | A dedicated private, versioned S3 reports bucket with encryption and a TLS-only bucket policy. Lambda uses scoped IAM permissions. The API issues a short-lived presigned URL after verifying the caller's ownership of a completed report. [Azure Blob configuration](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L46-L67) · [S3 presigned URLs](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html) |
| Optional Entra registration and Function App authentication | A Cognito user pool with invite-only enrollment, optional TOTP MFA, and a public OAuth client by default. An existing OIDC issuer can be configured with an explicit audience and access-token scope. The Azure README describes B2C, while Terraform defines an optional Entra application and a tenant-specific issuer. Verify deployed identity before choosing a migration path. [Azure app registration](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L133-L232) · [Cognito PKCE](https://docs.aws.amazon.com/cognito/latest/developerguide/using-pkce-in-authorization-code.html) |
| Application Insights and Log Analytics. The diagrams also show runbooks, scheduled reports, and email alerts | CloudWatch logs and alarms on API Gateway (5xx and p95 latency), the API and worker Lambdas (errors and throttles), DynamoDB and its date index (throttling), the report pipe, queue age, and both report dead-letter queues. The optional scheduler adds a delivery-failure alarm. SNS supports a confirmed email subscription. An optional EventBridge schedule can invoke an existing idempotent Lambda with a dead-letter queue for failed deliveries. [Original flowchart](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/localLedger_flowchart.md) · [Scheduler dead-letter queues](https://docs.aws.amazon.com/scheduler/latest/UserGuide/configuring-schedule-dlq.html) |
| Azure Blob backend and GitHub CI/CD shown in the source diagram | A separately bootstrapped, encrypted and versioned S3 state bucket with S3-native locking. GitHub Actions uses distinct short-lived OIDC roles for planning and applying. Local development and production share the Terraform root and modules with separate state and role scopes. [Original architecture diagram](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/architecture%20diagram.png) · [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3) |

## Browser and authentication flow

```mermaid
flowchart TD
  Start[Open LocalLedger] --> Edge[CloudFront serves the static entry point]
  Edge --> Health[Public GET /api/health]
  Edge --> SignIn[Client starts OAuth code flow with PKCE]
  SignIn --> Callback[Issuer redirects to /auth/callback]
  Callback --> Exchange[Client exchanges code for access token]
  Exchange --> API[GET /api/session with bearer token]
  API --> Valid{Valid JWT and required scope?}
  Valid -->|Missing or invalid token| R401[401 Unauthorized]
  Valid -->|Valid token with insufficient scope| R403[403 Forbidden]
  Valid -->|Yes| Lambda[Lambda returns authenticated true]
```

The static smoke page links to the health endpoint. The operator walkthrough performs the OAuth exchange for a test user. A future browser client owns that exchange and session handling. [Cognito test walkthrough](docs/OPERATIONS.md#verify-an-authenticated-session)

## Design decisions and boundaries

- **One primary region.** DynamoDB, Lambda, Cognito, queues, and buckets are regional. CloudFront terminates browser TLS at the edge. Select the primary region using customer data residency and recovery requirements. The examples use `us-east-2`.
- **Explicit API routes.** The `execute-api` hostname is publicly routable as the CloudFront origin, and the same authorizer applies when called directly. API Gateway validates tokens, and the API derives record and report owner keys from the verified JWT claim. An external issuer configured only for sessions leaves the ledger and report routes absent. [API Gateway feature comparison](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-vs-rest.html)
- **Confirm query and write behavior before importing.** DynamoDB fits owner-scoped reads and writes. Check how the source handles date ranges, report freshness, duplicate transactions, concurrent edits, and team membership. A date index can lag, and a read across multiple pages has no snapshot isolation. Choose PostgreSQL before migration if the verified workload requires joins and relational invariants. [DynamoDB consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html)
- **Keep state and artifacts separate.** The Terraform state bucket, web assets bucket, and report bucket each have different owners and access patterns. API access logs capture request IDs, routes, status, latency, source IP, and gateway error messages. Keep payloads, tokens, and report URLs out of operational logs. [Deployment](docs/DEPLOYMENT.md) · [Recovery and retention](docs/OPERATIONS.md#data-protection-and-recovery)
- **Permissions boundary on workload roles.** The API, report worker, report pipe, and scheduled-job roles carry the `localledger-<env>-workload-boundary` policy that the bootstrap root creates. The apply role can create or change those roles only with that boundary set, and cannot delete or edit the boundary. A change to a workload role's inline policy cannot grant more than the boundary allows. [Deployment](docs/DEPLOYMENT.md#1-prepare-aws-permissions)
- **Report retention.** Reports and their job rows expire after 30 days (`local.report_retention_days`). The API returns `404` for an expired job, a lifecycle rule expires the report objects, and DynamoDB TTL removes the job rows. Each owner can have at most five queued or running report jobs. [Report retention](docs/OPERATIONS.md#report-retention)
- **Credential-free packaging.** The deployment workflow builds the Lambda ZIP in a job without AWS credentials. The plan job verifies the ZIP's SHA-256 before it runs Terraform. [Deployment](docs/DEPLOYMENT.md#4-plan-approve-apply-and-verify)

## Accepted risks and decisions

| Decision | Choice | Why | Revisit when |
| --- | --- | --- | --- |
| Encryption | AWS-managed keys (SSE-S3), no customer-managed keys. Trivy AWS-0132 is accepted. | A customer-managed key adds key policy and cost to manage. | A compliance requirement calls for key control. |
| CloudFront WAF | None. Trivy AWS-0011 is accepted. | The WAF cost is not justified while there is no public traffic. | The site takes public traffic. |
| Alarm topic encryption | None. Trivy AWS-0095 is accepted. | CloudWatch alarms cannot publish to a topic encrypted with the AWS-managed `aws/sns` key. Encryption needs a customer-managed key with a CloudWatch key policy. | A customer-managed key exists. |
| Raw `execute-api` endpoint | Reachable. | CloudFront uses it as the API origin. The same JWT authorizer applies to direct calls. | The API has a custom domain, which allows disabling the default endpoint. |
| Account security baseline | CloudTrail, GuardDuty, Config, Access Analyzer, and the account-level S3 public access block are assumed from the organization's landing zone. This repository does not provision them. | The landing zone owns account-wide controls. | The target account has no landing zone. |
| Cognito MFA | Optional TOTP. | A browser sign-in UI that can enroll TOTP does not exist yet. | A browser sign-in UI exists. Then enforce MFA. |
| Report cap | At most 5 active jobs per owner, best effort. Concurrent creates can briefly exceed it. | The check and the job write are not one atomic step. | Strict quotas are required. |
| Lambda architecture and API memory | `x86_64` and 128 MiB (`api_capacity.memory_mib`) by default. | Neither arm64 nor larger memory has been measured. | A real deployment provides latency and cost measurements. |
| CloudFront price class | Default, all edge locations. | The audience is not known. | The audience is known. Choose the price class by region. |
| Validation status | Validated on the Floci emulator only. Not deployed to AWS. | No AWS account is in use. | A first real deployment. [Operations](docs/OPERATIONS.md#run-the-platform-locally-with-floci) lists what Floci does not cover. |
