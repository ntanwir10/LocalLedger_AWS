# Operate LocalLedger on AWS

Use an AWS CLI profile scoped to the intended environment. Run Terraform output commands after initializing the corresponding backend and completing deployment. See [Deployment](DEPLOYMENT.md) for the state key and role setup.

## Inspect a local plan

Use a trusted checkout and the environment's authorized planning identity. This example assumes the bootstrap bucket and a local `terraform/dev.tfvars` copied from the development example. Set `state_bucket` to the bootstrap output and use the same effective input values as the GitHub environment.

```sh
export AWS_PROFILE=localledger-dev-plan
export AWS_REGION=us-east-2
export TF_WORKSPACE=default
aws sts get-caller-identity --query Account --output text
terraform -chdir=terraform init -reconfigure -input=false -lockfile=readonly \
  -backend-config="bucket=$state_bucket" \
  -backend-config="region=$AWS_REGION" \
  -backend-config="key=localledger/dev/terraform.tfstate" \
  -backend-config="workspace_key_prefix=localledger/dev/workspaces"
terraform -chdir=terraform plan -input=false -lock-timeout=3m -var-file=dev.tfvars
```

Inspect plan output in a private terminal. Use the GitHub deployment workflow for the reviewed apply. Reinitialize the backend when switching environments, and verify the target account before every plan.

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
| API returns `429` or database requests throttle | Check API rate and burst limits, Lambda concurrency, and DynamoDB throttle metrics. Inspect the traffic pattern before changing a limit. |
| Alarms appear without email | Check the SNS subscription status and confirm the email invite. Review topics and alarms in the environment account. |

The default log retention is 14 days in dev and 30 days in prod. Alarms cover API 5xx responses, Lambda errors and throttles, and DynamoDB read/write throttling. Use `alert_email` for initial delivery and confirm the subscription. Keep test and production alert recipients separate where feasible.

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
