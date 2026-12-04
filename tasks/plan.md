# LocalLedger review fixes

Close all nine findings from the platform review. Preserve the public health check, session check, existing resource addresses, and the reviewed plan/apply path.

## Deployment

Restore the static origin input and align the runtime module with the root. Package both Lambda handlers and pinned production dependencies in one ZIP before planning. Include the verified ZIP in the existing saved-plan bundle. Terraform publishes versions and advances the API and report worker aliases from that artifact. API Gateway and the SQS event source invoke the aliases.

## Ledger and reports

Add owner-scoped transaction detail and date listing plus idempotent report creation and owner-scoped status and download. API Gateway checks configured scopes and the Lambda derives the owner from the verified token. Leave new routes absent for external issuers whose owner claim and scopes are unspecified. Keep date listing and report creation gated on explicit index readiness until booking-key backfill and verification. Existing transaction IDs and owner partitions stay intact.

The report worker uses the job lease and write-once object upload. It returns per-message failures so SQS retries safely. Add a read-only-by-default reconciliation command that finds aged queued and expired running jobs and can replay them directly to the work queue when requested. This gives operators a recovery path after stream expiry.

## Validation

Cover authorized, unauthorized, legacy, duplicate, and retry cases with Node tests. Build and load the packaged handlers, validate both Terraform roots, run mocked dev and prod plans, and check the deployment workflow and docs. Live data migrations, AWS deployments, and hosted CI require their own execution.
