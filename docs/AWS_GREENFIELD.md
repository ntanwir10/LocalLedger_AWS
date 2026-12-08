# LocalLedger built on AWS from scratch

Use this reference for a new LocalLedger product with fresh AWS accounts, users, and data. The recommended first release is an invite-only personal ledger. A user can sign in, enter and correct transactions, and browse their own ledger by date. Start with one AWS region and reuse the repository's serverless platform. Decide how the ledger handles money, corrections, and ownership before building the write paths.

## Choose the ledger model first

| Product requirement | Recommended design |
| --- | --- |
| Personal transaction tracking with known owner-and-date queries | Use DynamoDB on demand with one owner partition and a date index. This fits the API and data model already in the repository. |
| Double-entry accounting, related account balances, or a need for flexible joins and consistent financial statements | Evaluate managed PostgreSQL before implementing writes. Model accounts and immutable journal entries, post balanced entries in one database transaction, and correct posted entries with reversals. Price RDS and Aurora for the target region and workload before choosing a deployment. [Aurora PostgreSQL](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-serverless-v2.create.html) |
| Shared books, delegated roles, or multiple identity providers | Define an application-owned ledger or account ID and membership checks before exposing shared data. Keep provider claims as authentication inputs. |

The design below assumes a single private ledger per user with manual entry. Confirm whether exports are required at launch. Decide the supported currencies, how corrections and deletions work, and whether users can enroll themselves before finalizing the API.

## Proposed architecture

[![Proposed LocalLedger AWS architecture with Cognito sign-in, CloudFront web delivery, a scoped ledger API, DynamoDB, monitoring, and optional report exports](localledger-greenfield-architecture.svg)](https://ntanwir10.github.io/LocalLedger_AWS/greenfield/)

Open the [interactive greenfield diagram](https://ntanwir10.github.io/LocalLedger_AWS/greenfield/) to explore the proposed components and their connections.

- **Web delivery.** Serve the browser application through CloudFront and a private S3 origin with Origin Access Control. Release hashed static assets ahead of the HTML entry point so a rollback can still load its assets. Forward the bearer token to API Gateway and keep authenticated responses uncached. [CloudFront origin access control](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-s3.html)
- **Identity and authorization.** Use Cognito managed sign-in with an authorization-code flow and PKCE. Use `sub` as the owner ID for the single-pool design. Protect each route with an access-token scope and derive the owner in Lambda from the verified authorizer context. Apply the same route checks to requests sent to the regional API Gateway URL. If account linking or shared ledgers are launch requirements, define application-owned IDs and membership before writing customer data. [Cognito token exchange](https://docs.aws.amazon.com/cognito/latest/developerguide/token-endpoint.html) · [API Gateway JWT authorization](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-jwt-authorizer.html)
- **Environments and delivery.** Use separate development and production accounts, separate Cognito pools and state, and the existing GitHub OIDC plan and apply roles. Choose the region based on customer residency, availability, and measured latency. Publish a versioned frontend and Lambda release through reviewed plans. [AWS bootstrap and delivery](DEPLOYMENT.md)

## Ledger contract for the first release

- **Storage.** Use `ownerId` and `transactionId` as the ledger's primary key so a booking-date correction preserves the record's ID. Store the amount as a signed integer string in minor units, its currency separately, and the booking date as a calendar date. Define the sign convention and currency precision in the API. Create and update `bookingKey` as `bookingDate#transactionId` in the same write as the transaction. The initial empty table needs an active, verified index. Every later writer must maintain the booking key. [DynamoDB index behavior](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/GSI.html)
- **Reads.** Reuse the existing owner-scoped detail and paginated date-list routes. Detail reads can be strongly consistent. The date index is eventually consistent, so return the accepted record on write and let the UI reflect it while the list catches up. A list or export spanning multiple pages is a view of the ledger during the read. [DynamoDB read consistency](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html)
- **Writes.** Add a scoped create route with an owner-scoped idempotency key. Persist the receipt and new transaction atomically so a retry after a lost response returns the original result. Reject reuse of the key with a different payload. Apply the product's correction and deletion rules with conditional version checks. Test retries, stale edits, same transaction IDs under different owners, and blocked cross-owner reads and writes. [DynamoDB transaction semantics](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transaction-apis.html)
- **Exports.** If needed, reuse the report job API and worker. Persist acceptance in the job table, then deliver keys through the stream and SQS. Use conditional leases, bounded worker concurrency, create-only uploads, dead-letter queues, and operator replay for aged jobs. Sign a download only after an owner check on a completed job. Report retention defaults to 30 days through `local.report_retention_days`. Confirm the retention period before launch. Require a snapshot design before promising that an export represents the ledger at a specific instant. [Existing report recovery procedure](OPERATIONS.md#recover-stalled-report-jobs)

## What exists and what to build

| Reuse from this repository | Build or decide for greenfield |
| --- | --- |
| [Terraform bootstrap and deployment workflow](DEPLOYMENT.md) for environment state, IAM, and reviewed release packaging | AWS account ownership, region, DNS, deployment protections, budgets, and incident ownership. |
| [Edge](../terraform/modules/edge/main.tf) and [Cognito](../terraform/modules/identity/main.tf) modules | Browser application, user onboarding, callback and session handling, hashed asset publishing, and rollback validation. The current web entry point is a smoke page. |
| [Ledger APIs](../platform/api/index.mjs) and [data module](../terraform/modules/data/main.tf) | Write routes, scopes and data permissions, idempotency, edit concurrency, and customer data lifecycle. |
| [Report module](../terraform/modules/reports/main.tf) and [worker](../platform/reports/worker.mjs) | Launch timing, export consistency requirements, the retention period (the 30-day default exists), and recovery drills. The current Terraform root provisions the report stack. A deployment that omits it needs explicit Terraform wiring and plan tests. |

## Implementation plan

| Phase | Work | Acceptance |
| --- | --- | --- |
| 1. Confirm the product and storage model | Decide tracker versus accounting ledger, ownership, currencies, corrections, enrollment, and export scope. Write the access patterns and example records. Set a cost ceiling, target latency and availability, and recovery time and recovery point objectives. | The team can describe the first user's full flow and verify each data invariant against the chosen store. |
| 2. Establish AWS development | Deploy and smoke-test the platform on the Floci emulator first, before an AWS account exists ([Run the platform locally with Floci](OPERATIONS.md#run-the-platform-locally-with-floci)). Bootstrap the dev account and the deployment roles. Deploy the platform with synthetic identity and data. Set alarms and budget notifications. Decide whether the first deployment includes the report stack. | A reviewed deployment serves the page, runs the authenticated session check, and delivers a test alert. The team can trace the release to the source revision. |
| 3. Ship a usable ledger slice | Build sign-in, transaction create and correction, detail and date listing. Wire scoped writes and asset publishing. | Two test users can enter and view their own data. Cross-owner access fails, retries produce one transaction, edits reject stale versions, and the date list catches up after writes. |
| 4. Rehearse operations and optional reports | Measure latency and cost with synthetic traffic. Restore a table into an isolated environment and rehearse frontend and API rollback. If exports are in scope, exercise duplicate messages, worker failures, and replay. | Recovery meets the agreed objectives. The on-call owner can diagnose failures. An export is available only to its owner and respects its retention policy. |
| 5. Launch in production | Provision the separate production account and pool, verify the initial index, confirm the domain and sign-in callback, and open enrollment to the initial users. | The approved release passes production smoke checks. Alert, spend, incident, and rollback ownership are assigned. |

## What to revisit with usage

- **Load and cost.** An illustrative pilot of 1,000 daily users at 20 API calls each produces 20,000 calls per day, about 0.23 requests per second averaged over the day. Test bursts and concurrent exports separately. Track API errors, throttles and p95 latency, index throttles, report queue age, and spend. Estimate CloudFront transfer, API and Lambda requests, identity usage, index writes, report reads, and logs. Budget alerts can lag spending, so retain traffic and worker limits. [AWS Budgets](https://docs.aws.amazon.com/cost-management/latest/userguide/bcm-lite-use-budget.html)
- **Recovery and privacy.** Enable DynamoDB point-in-time recovery. Measure restore time to a new table, confirm restored records map to the same users, and document the IAM and traffic switch. Keep transactions, tokens, and signed links out of logs. Define customer export, account deletion, and backup expiration before accepting real data. Add cross-region recovery when residency and recovery objectives call for it. [DynamoDB backup and restore](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Backup-and-Restore.html)
