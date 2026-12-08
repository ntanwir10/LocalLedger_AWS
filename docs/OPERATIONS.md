# Operate LocalLedger on AWS

Use an AWS CLI profile scoped to the intended environment. Run Terraform output commands after initializing the corresponding backend and completing deployment. See [Deployment](DEPLOYMENT.md) for the state key and role setup.

## Inspect a local plan

Use a trusted checkout and the environment's authorized planning identity. This example assumes the bootstrap bucket and a local `terraform/dev.tfvars` copied from the development example. Set `state_bucket` to the bootstrap output and use the same effective input values as the GitHub environment.

```sh
export AWS_PROFILE=localledger-dev-plan
export AWS_REGION=us-east-2
export TF_WORKSPACE=default
aws sts get-caller-identity --query Account --output text
bash platform/package-lambdas.sh
terraform -chdir=terraform init -reconfigure -input=false -lockfile=readonly \
  -backend-config="bucket=$state_bucket" \
  -backend-config="region=$AWS_REGION" \
  -backend-config="key=localledger/dev/terraform.tfstate" \
  -backend-config="workspace_key_prefix=localledger/dev/workspaces"
terraform -chdir=terraform plan -input=false -lock-timeout=3m -var-file=dev.tfvars
```

The plan reads the Lambda ZIP that `bash platform/package-lambdas.sh` writes to `terraform/.terraform/`. Without it the plan fails its archive precondition. Inspect plan output in a private terminal. Use the GitHub deployment workflow for the reviewed apply. Reinitialize the backend when switching environments, and verify the target account before every plan.

## Run the platform locally with Floci

[Floci](https://floci.io/floci/) emulates the AWS APIs on `localhost:4566`, so both Terraform roots and the smoke checks run without an AWS account. Install Docker, the `floci` CLI, Terraform, Node.js 24 and `jq`.

```sh
floci aws start --detach --image floci/floci:2.6.0 --persist ~/.floci/data/localledger
floci aws wait --timeout 3m
bash terraform/floci/run.sh up
bash terraform/floci/smoke.sh
```

`run.sh` checks `http://localhost:4566/_floci/health`, so the emulator can be started with `floci aws start` or with `docker run -d --name floci -p 127.0.0.1:4566:4566 -v /var/run/docker.sock:/var/run/docker.sock floci/floci:2.6.0`. CI runs the same deploy and smoke checks in the `Floci integration` job. Keep the image version in both commands equal to the one `.github/workflows/ci.yml` pins, so local runs match CI.

`run.sh` builds the Lambda ZIP, then applies the bootstrap and platform roots with the provider override in `terraform/floci/`. It copies the override into each root as the git-ignored `floci_override.tf` and removes it on exit, so CI and real deployments never load it. The run uses Floci's fake `test` credentials, hides your AWS profiles, keeps `allowed_account_ids` set to Floci's account `000000000000`, and stores state in git-ignored `floci.tfstate` files. `run.sh plan` previews changes instead.

`smoke.sh` checks the site through CloudFront, the public and JWT-protected routes through the HTTP API, and a full report: date listing, job creation, stream, Pipes, SQS, worker, S3 object and signed download. A Cognito sign-in needs the browser code flow, so the script calls the API alias with the claims and scopes the JWT authorizer would pass.

Floci differs from AWS in ways these checks do not cover:

- CloudFront Functions are stored but not run, so browser-route rewrites do not apply. The script does not call `/api` through CloudFront because that origin is an AWS-style `execute-api` hostname.
- The date index is served from the base table, so items without `bookingKey` are not left out as they are on AWS.
- The report queue's maximum concurrency is not enforced.
- After an apply, `run.sh plan` shows two in-place updates because Floci does not store the CloudFront Function's default tags or the latency alarm's `evaluate_low_sample_count_percentiles`.

To start over, stop the emulator with `floci aws stop --remove`, delete `~/.floci/data/localledger`, and remove `terraform/floci.tfstate`, `terraform/bootstrap/floci.tfstate` and the `.terraform-floci/` directories.

## Smoke checks

```sh
url=$(terraform -chdir=terraform output -raw web_url)
curl --fail --silent --show-error "$url/" | grep -F 'LocalLedger platform'
curl --fail --silent --show-error "$url/api/health"
curl --silent --output /dev/null --write-out '%{http_code}\n' "$url/api/session"
curl --silent --output /dev/null --write-out '%{http_code}\n' "$url/api/unknown"
```

Expect the platform page, `{"status":"ok"}`, `401`, and `404` respectively. Health measures the browser-to-API path and Lambda liveness. After onboarding, check that an authorized caller receives a session response and that the app can reach its data dependencies through its own domain-specific health or workflow checks.

### Verify an authenticated session

For the managed Cognito option, provision an invited test user in the user pool identified by the `authentication` output. For an external issuer, obtain a test access token using that provider's approved client and the audience and scope configured here. Always use an access token and run the flow from a controlled development workstation.

The following Cognito walkthrough uses `jq`, `openssl`, and `curl`. It verifies the authorization server, callback, PKCE exchange, CloudFront token forwarding, and protected Lambda route together.

```sh
auth=$(terraform -chdir=terraform output -json authentication)
issuer_url=$(printf '%s' "$auth" | jq -er '.login_domain')
client_id=$(printf '%s' "$auth" | jq -er '.audiences[0]')
scope=$(printf '%s' "$auth" | jq -er '.session_scope')
redirect_uri="$url/auth/callback"
verifier=$(openssl rand -hex 32)
challenge=$(printf '%s' "$verifier" | openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '=')
oauth_state=$(openssl rand -hex 16)
query=$(jq -rn --arg client "$client_id" --arg redirect "$redirect_uri" --arg scope "openid $scope" \
  --arg challenge "$challenge" --arg state "$oauth_state" '
  {response_type:"code", client_id:$client, redirect_uri:$redirect, scope:$scope,
   code_challenge:$challenge, code_challenge_method:"S256", state:$state}
  | to_entries | map("\(.key)=\(.value | @uri)") | join("&")')
printf '%s\n' "$issuer_url/oauth2/authorize?$query"
```

Open the printed URL, sign in, and find `code` and `state` in the HTTPS callback URL. The smoke page serves the callback path for inspection. Verify that the returned `state` is exactly the generated `oauth_state` before exchanging the code. Paste only the URL-decoded code when prompted. Use a fresh code for each attempt and keep tokens and codes out of shell tracing and shared logs.

```sh
printf '%s\n' 'Paste the authorization code, then press Enter.'
read -r code
access_token=$(curl --fail --silent --show-error "$issuer_url/oauth2/token" \
  --data-urlencode 'grant_type=authorization_code' \
  --data-urlencode "client_id=$client_id" \
  --data-urlencode "redirect_uri=$redirect_uri" \
  --data-urlencode "code=$code" \
  --data-urlencode "code_verifier=$verifier" | jq -er '.access_token')
curl --fail --silent --show-error -H "Authorization: Bearer $access_token" "$url/api/session"
unset access_token code verifier oauth_state
```

Expect `{"authenticated":true}`. Verify rejection with an expired token or a token from a different audience, and use a valid token lacking the route scope to verify `403`. [Cognito OAuth endpoints and PKCE](https://docs.aws.amazon.com/cognito/latest/developerguide/using-pkce-in-authorization-code.html) · [API Gateway JWT settings](https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-jwt-authorizer.html)

## Ledger and report routes

Managed Cognito uses `sub` for ownership, keeps MFA optional with TOTP enabled, and grants the public client access to `ledger/transactions.read` and `ledger/reports.write`. Request the scope needed by the route during authorization. For an external issuer, configure a stable owner claim and both scopes from its verified access-token contract. An issuer configured only for sessions keeps the health and session routes.

| Route | Required scope | Behavior |
| --- | --- | --- |
| `GET /api/transactions/{transactionId}` | Ledger read | Strongly consistent lookup within the caller's partition. |
| `GET /api/transactions?from=YYYY-MM-DD&to=YYYY-MM-DD` | Ledger read | Descending results for up to 90 days. Optional `limit` is 1–100. Pass `nextCursor` as `cursor` with the same dates and limit. |
| `POST /api/reports` | Report write | Submit JSON `from` and `to` dates and an `Idempotency-Key` header. A matching retry returns the same job ID with `202`. A reused key with a different date range returns `409`. An owner with five `QUEUED` or `RUNNING` jobs receives `429` "Too many reports in progress". |
| `GET /api/reports/{jobId}` | Ledger read | Poll the caller's job. A succeeded job returns a signed download URL valid for up to five minutes. Returns `404` once the job has expired. |

Date listing and report creation return `503` until the [date index is verified and enabled](MIGRATION.md#verify-the-booking-date-index). Test with two users and a shared transaction ID to verify owner isolation. Use a synthetic report to verify the worker, then confirm the second user receives `404` for its job. Reports use NDJSON and fail with `SIZE_LIMIT_EXCEEDED` above 10,000 rows or 10 MiB. Use a smaller date range for a new request. The five-job cap counts the owner's active jobs at request time and is best effort, so concurrent requests can briefly exceed it.

### Report retention

Each job gets an `expiresAt` timestamp 30 days after creation. The API returns `404` for an expired job even before DynamoDB removes the row through the table's TTL on `expiresAt`. A lifecycle rule on the reports bucket expires `reports/` objects after 30 days, expires noncurrent versions after one day, aborts incomplete multipart uploads after one day, and removes expired delete markers. To change the period, edit `local.report_retention_days` in `terraform/main.tf` and deploy through the reviewed workflow. The API receives the value as `REPORT_RETENTION_DAYS`. Recovery of an expired report needs a new request.

### Report job states

A job moves from `QUEUED` to `RUNNING` to `SUCCEEDED` or `FAILED`. A failed job carries a `failureReason`, such as `SIZE_LIMIT_EXCEEDED`. `PROCESSING_FAILED` means the worker could not finish the job. The worker sets it on the fifth receive of the queue message, which equals the queue's `maxReceiveCount`, and also for a replayed job that earlier timeouts claimed more than five times. Such a job does not stay `RUNNING`. Submit a new request with a new idempotency key to retry.

## Domain and frontend publishing

1. Issue an ACM certificate in `us-east-1` that covers the public hostname. Configure `custom_domain.hostname` and `custom_domain.certificate_arn` and apply the reviewed change. [CloudFront TLS certificate requirements](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-https-requirements.html)
2. Point DNS at `cloudfront_domain_name` using an alias for a zone apex or a CNAME for an appropriate subdomain. Verify HTTPS and the sign-in callbacks at the custom hostname. The deployment smoke also works against the default CloudFront hostname while DNS propagates.
3. Terraform publishes `platform/web/index.html`. When the application is available, publish hashed frontend assets before the matching HTML entry point. Update the Terraform-managed HTML and the deployment workflow's page assertion together. Keep previous hashed assets until clients using older HTML have drained. Roll back by deploying a reviewed revision with the earlier entry point and matching Lambda code. Release rollback cannot undo ledger writes.

## Monitoring and troubleshooting

| Symptom | Where to check |
| --- | --- |
| CloudFront `/` returns `403` or `404` | Check distribution deployment status, selected origin, bucket policy for the exact distribution ARN, and the published `index.html` object. Keep asset access private at the S3 origin. |
| The health route returns `502` or `504` | Check `/aws/apigateway/localledger-<env>-api` and `/aws/lambda/localledger-<env>-api`. Match by time and request path, then inspect Lambda errors, integration permissions and timeouts. |
| Session route returns `401` or `403` | Verify issuer, expiry, audience or Cognito client ID, and the required scope. Check the callback hostname after a domain change. |
| API returns `429` or database requests throttle | Check API rate and burst limits, Lambda concurrency, and DynamoDB throttle metrics. Inspect the traffic pattern before changing a limit. A `429` with "Too many reports in progress" comes from the per-owner cap of five active report jobs, not from throttling. |
| API returns `500` | Search the API Lambda log group for `"event":"api_error"`. Each line records `route`, `error`, and `message`. Gateway-level failures carry `errorMessage`, `authorizerError`, or `integrationError` in the access log. |
| A report is `FAILED` with `PROCESSING_FAILED` | Search the worker log group `/aws/lambda/localledger-<env>-report-worker` for `report_record_failed` (a failed receive, with `messageId`, `jobId`, `error`, and `message`) and `report_failed_final` (the job was marked failed). |
| Alarms appear without email | Check the SNS subscription status and confirm the email invite. Review topics and alarms in the environment account. |

The default log retention is 14 days in dev and 30 days in prod. API access logs are JSON lines with `requestId`, `routeKey`, `status`, `latencyMs`, `sourceIp`, `errorMessage`, `authorizerError`, and `integrationError`. These alarms exist per environment:

| Alarm | Source |
| --- | --- |
| `<name>-api-5xx`, `<name>-api-latency-p95` | API Gateway |
| `<name>-lambda-errors`, `<name>-lambda-throttles` | API Lambda |
| `<name>-report-worker-errors`, `<name>-report-worker-throttles` | Report worker Lambda |
| `<name>-dynamodb-ReadThrottleEvents`, `<name>-dynamodb-WriteThrottleEvents`, and the matching `<name>-dynamodb-date-index-*` alarms | Transactions table and date index |
| `<name>-report-pipe-failures` | EventBridge Pipe |
| `<name>-report-work-age` | Oldest message in the work queue above 15 minutes |
| `<name>-report-outbox-dlq-visible`, `<name>-report-worker-dlq-visible` | Delivery and worker dead-letter queues |
| `<name>-delivery-failed` | Optional scheduler dead-letter queue |

Use `alert_email` for initial delivery and confirm the subscription. Keep test and production alert recipients separate where feasible.

### Recover stalled report jobs

Inspect the pipe, both dead-letter queues, the work queue age, and the worker log group for `report_record_failed` and `report_failed_final` events. A job whose message reached the dead-letter queue is normally already `FAILED` with `PROCESSING_FAILED`, so replay only `QUEUED` jobs and expired leases. A stream outage can outlast DynamoDB Streams retention, leaving an aged job in the table even if the queues are empty. After addressing the cause, inspect aged queued jobs and expired running leases with an operator identity that can scan and read the report jobs table. Replaying also requires `sqs:SendMessage` on the environment's report work queue. [DynamoDB Streams and EventBridge Pipes](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-pipes-dynamodb.html)

```sh
npm ci --prefix platform --ignore-scripts
jobs=$(terraform -chdir=terraform output -raw report_jobs_table_name)
queue=$(terraform -chdir=terraform output -raw report_work_queue_url)
node platform/scripts/reconcile-reports.mjs --table "$jobs" --queue-url "$queue"
node platform/scripts/reconcile-reports.mjs --table "$jobs" --queue-url "$queue" --apply
```

The inspection defaults to jobs queued for at least 15 minutes and running leases expired for at least 15 minutes. It scans the jobs table in pages, so run it during low traffic. Replay rechecks each row and sends eligible keys directly to the work queue. The worker's conditional lease and write-once upload handle duplicate deliveries. Confirm job status and queue age before repeating. Keep report IDs, payloads, and signed URLs out of shared logs.

## Scheduled reports or maintenance

Set `scheduled_job.expression` and `scheduled_job.target_lambda_arn` after the worker exists. The target must be a Lambda in the same account and region. The schedule uses UTC, retries delivery up to three times within one hour, and sends failed deliveries to an encrypted SQS queue. Make the worker idempotent for duplicate deliveries. Configure the worker's own error handling for failures after Lambda accepts the invocation and inspect the DLQ before replaying any event. [Scheduler targets](https://docs.aws.amazon.com/scheduler/latest/UserGuide/managing-targets-templated.html) · [Lambda asynchronous errors](https://docs.aws.amazon.com/lambda/latest/dg/invocation-async-error-handling.html)

## Data protection and recovery

- **DynamoDB.** Point-in-time recovery restores to a new table. In a restore drill, capture the selected UTC restore time, verify key counts and totals, test access with an isolated runtime role, and record elapsed time. Reconcile report references against the same recovery point before switching any production reads. [DynamoDB PITR](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Point-in-time-recovery.html)
- **S3.** Report objects are versioned. Use the manifest or chosen recovery point to recover the correct object versions and validate their bytes and metadata. Define retention and any separate backup or replication requirements before importing customer data. Versioning retains recoverable versions while the corresponding versions exist.
- **State and teardown.** Keep the versioned Terraform backend available independently of the workload. Review state restoration with the infrastructure owner. Plan a decommission separately, export and verify data first, then remove deletion protection through a reviewed change only when the retention policy permits it. The reports bucket has `prevent_destroy`, and the production user pool and table have AWS deletion protection. Account settings and versioned bucket contents can require additional steps on teardown.

## Cost drivers

Build an estimate per environment from usage and current regional prices. As a starting example for an application workload, 100,000 API requests at 100 ms each with the configured 128 MiB Lambda consume about 1,250 GB-seconds of compute. Add the API and Lambda request charges, then enter the assumptions below in the calculator. Replace them with actual measurements after rehearsal. [AWS Pricing Calculator](https://calculator.aws/) · [Lambda pricing](https://aws.amazon.com/lambda/pricing/)

| Cost input | Example for one month |
| --- | --- |
| CloudFront and static assets | 250,000 combined web and API requests, 20 GB of CDN transfer, and 1 GB of site assets |
| DynamoDB | 20,000 standard writes of up to 1 KB, 80,000 strongly consistent reads of up to 4 KB, and 5 GB of data with point-in-time recovery |
| S3 reports | 10 GB of current files plus stored versions, 5,000 writes, and 20,000 downloads |
| Cognito and monitoring | 1,000 monthly active identities, 1 GB ingested into CloudWatch Logs, and the deployed alarms |

Measure a realistic report query to estimate how many database items it reads. Include report-download transfer, temporary migration exports, and retained backups separately. Set a budget alert in each account before ongoing deployment. [DynamoDB pricing](https://aws.amazon.com/dynamodb/pricing/) · [AWS Budgets](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-managing-costs.html)
