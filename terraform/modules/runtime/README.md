# API runtime

This module creates a regional API Gateway HTTP API, a Node.js Lambda, its execution role, two CloudWatch log groups, and API and Lambda alarms. The Lambda ZIP contains `platform/api/index.mjs`. Terraform records the ZIP's hash and reads the archive from `archive_path` when applying a saved plan. Keep that exact file with the plan when moving an apply to a different runner.

| Route | Access | Successful response |
| --- | --- | --- |
| `GET /api/health` | Public | `200 {"status":"ok"}` |
| `GET /api/session` | JWT access token for the configured issuer and audience with the configured OAuth scope | `200 {"authenticated":true}` |

The health route checks that API Gateway can invoke Lambda. DynamoDB and S3 readiness need separate verification. The session route returns a boolean and does not expose identity claims. The default stage throttles at 25 requests per second with a burst limit of 50. Access logs record request ID, route key, response status, and latency.

The Lambda role can use item-level operations on the configured transactions table and read or write objects in the reports bucket. Before adding ledger routes, derive ownership from verified identity and app membership on each request. The returned `api_endpoint` comes from API Gateway itself so the edge and identity modules can finish their configuration before materializing protected routes.

The CloudWatch alarms exist for each deployment. Setting `alert_topic_arn` sends notifications when API 5xx responses, Lambda errors, or Lambda throttles occur.
