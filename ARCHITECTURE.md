# LocalLedger AWS architecture

LocalLedger keeps the Azure design's serverless split between a static browser app, a small API, a user-partitioned ledger, and private report storage. The AWS repository implements that platform and includes a small smoke release for validating a deployment. Application behavior and compatibility depend on discovering the original deployed source and contracts. The reviewed Azure `master` commit is `705d8cd1e99e8eb55b591fa6397315e17ae04362`. [Azure source tree](https://github.com/ntanwir10/localLedger/tree/705d8cd1e99e8eb55b591fa6397315e17ae04362)

## Component diagram

```mermaid
flowchart LR
  User[Browser] -->|HTTPS| CDN[CloudFront]
  User <-->|OAuth code and PKCE| IdP[Cognito or existing OIDC issuer]
  CDN -->|Signed origin request| Site[(S3 static site)]
  CDN -->|API path and bearer token| Gateway[API Gateway HTTP API]
  IdP -.->|Issuer keys for JWT validation| Gateway
  Gateway --> API[Node.js Lambda]
  API -.->|Scoped runtime role| Table[(DynamoDB transactions)]
  API -.->|Scoped runtime role| Reports[(S3 reports)]
  Gateway --> Logs[CloudWatch logs and alarms]
  API --> Logs
  Table -.-> Logs
  Logs --> SNS[SNS alarm topic]
  SNS -.->|Confirmed subscription| Operator[Operator]
  Scheduler[Optional EventBridge schedule] --> Worker[Existing Lambda worker]
  Scheduler -->|Delivery failure after retries| DLQ[SQS dead-letter queue]
  DLQ -.-> Logs
```

Dashed arrows from the runtime to storage show access granted to the application role. The smoke handler serves health and session endpoints, so neither endpoint reads or mutates ledger data. A later application port supplies record-level authorization and the ledger and report handlers.

## Azure-to-AWS mapping

The checked-in Azure defaults were East US 2, Node.js 20, Static Web Apps Free, and authentication disabled. The README describes Node.js 22, Static Web Apps Standard, Azure AD B2C, Key Vault, and private endpoints. The published Terraform used connection strings in Function settings and defined no Key Vault or private endpoints. Treat any different live settings as discovery inputs. [Azure Terraform defaults](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/variables.tf) · [Function settings](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L270-L283) · [Azure README](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/README.md)

| Azure source | AWS implementation |
| --- | --- |
| Static Web App and CORS to a separate Function App hostname | CloudFront routes browser pages to a private S3 REST origin through Origin Access Control and sends `/api` and `/api/*` to API Gateway. The same public URL serves both. Browser navigation falls back to the HTML entry point on the static behavior. API caching is disabled and the bearer token is forwarded. [Azure hosting](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L234-L292) · [CloudFront origin policy](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html) |
| Linux Node.js Functions on a Y1 consumption plan | API Gateway HTTP API invokes Node.js 24 Lambda on two explicit routes. `GET /api/health` is public. `GET /api/session` checks the signature, issuer, audience, expiry, and required access-token scope at the gateway. The handler also checks for subject and scope in the authorizer context. [HTTP API JWT authorizers](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-jwt-authorizer.html) |
| Cosmos DB NoSQL, `ledger.transactions`, 400 RU/s, `/userId` partition and Session consistency by default | DynamoDB on-demand with string keys `ownerId` and `transactionId`, encryption at rest, and point-in-time recovery. Preserve the source owner and transaction ID pair. Application code can request a strongly consistent base-table read when a just-written entry must be visible immediately. [Azure ledger definition](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L69-L100) · [DynamoDB read consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html) |
| Private `reports` Blob container sharing the Functions host storage account | A dedicated private, versioned S3 reports bucket with encryption and a TLS-only bucket policy. Lambda uses scoped IAM permissions. A report handler can issue short-lived presigned downloads after resolving the authenticated caller's ownership. [Azure Blob configuration](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L46-L67) · [S3 presigned URLs](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html) |
| Optional Entra registration and Function App authentication | A Cognito user pool with invite-only enrollment and a public OAuth client by default. An existing OIDC issuer can be configured with an explicit audience and access-token scope. The Azure README describes B2C, while Terraform defines an optional Entra application and a tenant-specific issuer. Verify deployed identity before choosing a migration path. [Azure app registration](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf#L133-L232) · [Cognito PKCE](https://docs.aws.amazon.com/cognito/latest/developerguide/using-pkce-in-authorization-code.html) |
| Application Insights and Log Analytics. The diagrams also show runbooks, scheduled reports, and email alerts | CloudWatch logs and alarms on the API, Lambda, and DynamoDB. SNS supports a confirmed email subscription. An optional EventBridge schedule can invoke an existing idempotent Lambda with a dead-letter queue for failed deliveries. [Original flowchart](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/localLedger_flowchart.md) · [Scheduler dead-letter queues](https://docs.aws.amazon.com/scheduler/latest/UserGuide/configuring-schedule-dlq.html) |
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
- **Two explicit API routes.** The `execute-api` hostname is publicly routable as the CloudFront origin, and the same authorizer applies when called directly. CloudFront is a delivery layer. API Gateway validates tokens, and application code must resolve verified identity to a stable owner and authorize every record and object access. A future requirement for a private API or direct regional WAF integration changes the API architecture. [API Gateway feature comparison](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-vs-rest.html)
- **Confirm query and write behavior before importing.** DynamoDB fits owner-scoped reads and writes. Check how the source handles date ranges, report freshness, duplicate transactions, concurrent edits, and team membership. A date index can lag, and a read across multiple pages has no snapshot isolation. Choose PostgreSQL before migration if the verified workload requires joins and relational invariants. [DynamoDB consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html)
- **Keep state and artifacts separate.** The Terraform state bucket, web assets bucket, and report bucket each have different owners and access patterns. API access logs capture request IDs, routes, status, and latency. Keep payloads, tokens, and report URLs out of operational logs. [Deployment](docs/DEPLOYMENT.md) · [Recovery and retention](docs/OPERATIONS.md#data-protection-and-recovery)
