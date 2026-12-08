# Azure-to-AWS migration

Use this sequence if the Azure environment contains customer records, report objects, or active users. If inventory confirms an empty Azure environment, deploy development on AWS, use synthetic data to verify the platform, and establish the application contract there.

## 1. Inventory the deployed Azure application

Obtain read-only access and capture the following in a restricted migration record.

| Inventory | Evidence to collect |
| --- | --- |
| App and client | Frontend and Function artifacts, matching source revisions, runtime, active routes and client contracts, scheduled triggers, domain/DNS ownership, and API traffic |
| Identity | Enabled provider and tenant, issuer and audiences observed in representative access tokens, accepted account types, the claim or internal account ID that populates `userId`, and organization membership rules |
| Transactions | Cosmos account, each database and container, partition keys and data types, item counts and sizes, TTL and deletes, date/date-zone semantics, currencies, decimal precision, query patterns, concurrency behavior, and current backup restore options |
| Reports | Blob keys, owning account and transaction references, bytes, content headers, metadata, relevant versions, and retention or legal holds |
| Recovery and cutover | Write volume, acceptable write pause, recovery point and recovery time targets, read-only path, designated cutover owner, observation window, and rollback criteria |

The Azure repo shows one Cosmos container, a private `reports` Blob container, and an optional Entra registration. The domain, identity configuration, and workload shaping the real migration come from the live inventory. [Azure Terraform at reviewed revision](https://github.com/ntanwir10/localLedger/blob/705d8cd1e99e8eb55b591fa6397315e17ae04362/terraform/main.tf)

## 2. Verify the target and ownership mapping

Deploy AWS development and port the real application artifacts if available. Retain the existing verified issuer for the infrastructure migration when compatible with API Gateway. Use the actual token contract for `external_identity`, including the intended API audience and scope. Verify personal, work, and school account behavior wherever the live app supports those sign-ins.

Map verified issuer and subject or tenant-scoped Entra object ID to the existing stable owner. Build the mapping before copying documents and examine exceptions manually. Use the pair `(source userId, source id)` as the migration key. Test two users with the same transaction ID in different partitions, and test cross-account access for both the API and file links. [Microsoft token claims](https://learn.microsoft.com/en-us/entra/identity-platform/access-token-claims-reference)

## 3. Rehearse transfer and prove reconciliation

1. Export paginated Cosmos documents through a scoped, read-only identity. Copy only business files from the report container. Stage exports in restricted encrypted storage and record a manifest that identifies the source, capture window, object versions, and checksums.
2. Transform to the target schema with deterministic keys and lossless amount handling. Store `amountMinor` as an integer string, `currency` as a three-letter uppercase code, and `bookingDate` as a canonical UTC date. Preserve currency precision, transaction IDs, and the original meaning of booking dates. Reject missing owner mappings, unexpected key types, oversized items, and conflicting duplicate keys. Import in an isolated target with an operation that is safe to retry.
3. Reconcile exact key sets, per-record canonical digests, totals by owner and currency, report bytes and checksums, and all ledger-to-document references. Rehearse backup restoration. Record the observed transfer and verification times.
4. If a write freeze cannot fit the measured transfer, design and rehearse a delta path with updates and deletes. The default Cosmos latest-version change feed omits hard deletes. Treat confirmed delete tracking as a cutover requirement. [Cosmos change feed modes](https://learn.microsoft.com/en-us/azure/cosmos-db/change-feed-modes)

### Decide where report files go

The AWS reports bucket holds only the files that the report worker writes, at `reports/<owner digest>/<jobId>.ndjson`. The API serves a file only for a completed job that belongs to the caller. A lifecycle rule deletes objects under `reports/` 30 days after they are written. A copied Azure file has no job, so the API cannot serve it, and a copy under `reports/` is deleted 30 days after the copy. [Report retention](OPERATIONS.md#report-retention)

- **Files that users only download again.** Do not copy them. After the ledger import reconciles, a user can request a new report for the same dates. The new report uses the AWS NDJSON format, so confirm that the format is acceptable before cutover.
- **Files under a legal hold or a retention period longer than 30 days.** Keep them in separate restricted archive storage with its own retention, for example an S3 bucket with Object Lock. Do not copy them into the reports bucket. [S3 Object Lock](https://docs.aws.amazon.com/AmazonS3/latest/userguide/object-lock.html)

### Verify the booking-date index

Populate `bookingKey` for every imported or updated transaction with `deriveBookingKey(bookingDate, transactionId)` from [the ledger module](../platform/api/ledger.mjs). It combines the canonical UTC booking date and the transaction ID as `YYYY-MM-DD#transactionId`. Preserve the base table's `ownerId` and `transactionId` keys. Reject invalid keys before ingestion. DynamoDB omits items without an index key from global secondary indexes. [DynamoDB index behavior](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/GSI.html)

Freeze transaction imports and writers during the final base-table and index verification. Use a migration identity with `dynamodb:Scan` and `dynamodb:UpdateItem` on the target table and `dynamodb:Query` on its date index. Run the inspection first. Use the table and index names from the target deployment outputs.

```sh
transactions_table="$(terraform -chdir=terraform output -raw transactions_table_name)"
date_index="$(terraform -chdir=terraform output -raw transactions_date_index_name)"
npm ci --prefix platform --ignore-scripts
node platform/scripts/backfill-booking-keys.mjs --table "$transactions_table"
node platform/scripts/backfill-booking-keys.mjs --table "$transactions_table" --apply
node platform/scripts/backfill-booking-keys.mjs --table "$transactions_table" --verify --index "$date_index"
```

Review invalid data, conflicting keys, and concurrent changes before retrying. The backfill conditionally adds missing keys. The verification pass checks the base items against the eventually consistent index. Wait for index propagation and rerun verification if any item is missing. After the verification and business reconciliation pass, set `ledger_date_index_ready = true` through the reviewed deployment. Keep deriving the key on later imports and writes.

## 4. Cut over with one writer

```mermaid
flowchart TD
  DryRun[Isolated rehearsal and restore test] --> Freeze[Pause Azure writes and jobs and drain in-flight work]
  Freeze --> Sync[Final snapshot or verified delta, including deletes]
  Sync --> Gate{Ledger, objects and smoke checks pass?}
  Gate -->|No| Azure[Abort cutover and reopen Azure]
  Gate -->|Yes| DNS[Switch domain with AWS writes closed]
  DNS --> Ready{Production checks pass?}
  Ready -->|No| Azure
  Ready -->|Yes| Writes[Enable AWS writes and jobs]
  Writes --> Watch[Observe errors, auth, totals and job health]
  Watch --> Archive[Retain protected backups through recovery window]
```

While AWS writes are closed, reverting traffic to Azure can restore service. Once AWS receives writes, returning to Azure requires replaying and verifying those changes before reopening Azure writes. Use forward recovery if that reverse transfer has not been rehearsed. Keep Azure resources and protected exports until the agreed retention and recovery checks permit decommissioning.
