# API runtime

This module creates a regional API Gateway HTTP API, the API Lambda with a `live` alias, its execution role, two CloudWatch log groups, and API and Lambda alarms. The Lambda handler is `api/index.handler` in the shared ZIP. Terraform records the ZIP's hash and reads the archive from `archive_path` when applying a saved plan. Keep that exact file with the plan when moving an apply to a different runner.

## Shared ZIP

`bash platform/package-lambdas.sh` builds one archive for the API and the report worker. It contains `api/index.mjs`, `api/ledger.mjs`, `api/storage.mjs`, `reports/worker.mjs`, and the production `node_modules`. The API Lambda uses `api/index.handler`. The worker Lambda in the reports module uses the same file.

## Routes

| Route | Access | Successful response |
| --- | --- | --- |
| `GET /api/health` | Public | `200 {"status":"ok"}` |
| `GET /api/session` | JWT access token with the session scope | `200 {"authenticated":true}` |
| `GET /api/transactions` | JWT access token with the ledger read scope | Owner-scoped list by date range |
| `GET /api/transactions/{transactionId}` | Ledger read scope | One owner-scoped transaction |
| `POST /api/reports` | Report write scope | `202` with a report job |
| `GET /api/reports/{jobId}` | Ledger read scope | The caller's job, with a signed URL once it succeeds |

The four ledger and report routes exist only when `ledger_routes_enabled` is true. An external issuer configured without an owner claim keeps only the health and session routes. The authorizer accepts tokens for the configured issuer and audiences. The session route returns a boolean and does not expose identity claims. The health route checks that API Gateway can invoke Lambda. DynamoDB and S3 readiness need separate verification.

Variable validation rejects an issuer that is not HTTPS, an empty or blank audience list, and scopes or an owner claim that are empty or contain whitespace.

## Throttles and capacity

`api_capacity` sets the stage rate limit (default 25 requests per second), burst limit (default 50), Lambda memory (default 128 MiB), and the p95 latency alarm threshold (default 500 ms). The API Lambda timeout and the integration timeout are both 10 seconds.

## Access logs

The stage writes one JSON line per request to `/aws/apigateway/<name>-api` with `requestId`, `routeKey`, `status`, `latencyMs`, `sourceIp`, `errorMessage`, `authorizerError`, and `integrationError`. Keep payloads, tokens, and report URLs out of logs.

## Role grants

The API role has these permissions and no others:

| Action | Resource |
| --- | --- |
| `logs:CreateLogStream`, `logs:PutLogEvents` | The API Lambda log group |
| `dynamodb:GetItem` | The transactions table |
| `dynamodb:Query` | The transactions date index |
| `dynamodb:GetItem`, `dynamodb:PutItem`, `dynamodb:Query` | The report jobs table |
| `s3:GetObject` | `reports/*` in the reports bucket |

The role sets `permissions_boundary` to `permissions_boundary_arn`, the `<name>-workload-boundary` policy that the bootstrap root creates. Apply bootstrap before planning this module.

## Alarms

| Alarm | Condition |
| --- | --- |
| `<name>-api-5xx` | API Gateway 5xx responses |
| `<name>-api-latency-p95` | p95 latency above `api_capacity.p95_alarm_ms` |
| `<name>-lambda-errors` | API Lambda errors |
| `<name>-lambda-throttles` | API Lambda throttles |

Setting `alert_topic_arn` sends notifications. A null value creates the alarms without notifications.

## Outputs

The module returns `api_endpoint`, `function_name`, and `alias_name`. The endpoint comes from API Gateway itself, so the edge and identity modules can finish their configuration before the protected routes are materialized.
