# LocalLedger review checklist

- [x] Restore the root runtime and edge contract. Verify both Terraform roots initialize and validate.
- [x] Wire scoped ledger and report routes and make Terraform own both aliases. Verify routes, scopes, and defaults in mocked plans and handler tests.
- [x] Implement the queue worker and package both handlers with the locked dependencies. Verify ZIP loading, lease behavior, retries, and idempotency.
- [x] Add booking-key backfill verification and stalled-job replay. Verify the index gate, conditional updates, and SQS replay with simulated AWS calls.
- [x] Allow capacity overrides through the reviewed workflow and document the report roles and recovery steps. Check exact-archive apply wiring, required IAM actions, and workflow syntax.
- [x] Run the complete local validation suite and reconcile every review finding.

Local verification used Node.js 24 and Terraform 1.17.2. All 16 Node tests and six mocked Terraform tests passed. Both Terraform roots validated, the two Lambda builds matched by SHA-256, and Actionlint and formatting checks passed.
