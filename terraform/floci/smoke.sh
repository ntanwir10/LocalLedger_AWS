#!/usr/bin/env bash
# Smoke and end-to-end checks against the platform deployed to Floci by run.sh up.
# Usage: bash terraform/floci/smoke.sh
set -euo pipefail

unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SESSION_TOKEN
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_ENDPOINT_URL=http://localhost:4566

# A fresh owner per run keeps earlier runs' rows out of the listing and report counts.
owner="smoke-$(date +%s)-$RANDOM"
out="$(mktemp)"
fail=0
check() { # label, expected, actual
  if [[ "$2" == "$3" ]]; then echo "ok    $1"; else echo "FAIL  $1: expected $2, got $3"; fail=1; fi
}

api_id="$(aws apigatewayv2 get-apis --query "Items[?Name=='localledger-dev-api'].ApiId | [0]" --output text)"
cdn="$(aws cloudfront list-distributions --query "DistributionList.Items[?Comment=='localledger-dev'].Id | [0]" --output text)"
base="http://${api_id}.execute-api.localhost.floci.io:4566"
site="http://$(tr '[:upper:]' '[:lower:]' <<<"$cdn").cloudfront.localhost.floci.io:4566"
status() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

check "site through CloudFront" 200 "$(status "$site/")"
check "GET /api/health" 200 "$(status "$base/api/health")"
check "GET /api/session without a token" 401 "$(status "$base/api/session")"
check "GET /api/session with a bad token" 401 "$(status -H 'Authorization: Bearer not.a.jwt' "$base/api/session")"
check "GET /api/transactions without a token" 401 "$(status "$base/api/transactions")"
check "POST /api/reports without a token" 401 "$(status -X POST "$base/api/reports")"
check "GET /api/unknown" 404 "$(status "$base/api/unknown")"

# A full Cognito sign-in needs the browser code flow, so invoke the API alias with the
# claims and scopes API Gateway would pass after its JWT authorizer.
put() {
  aws dynamodb put-item --table-name localledger-dev-transactions --item "{\"ownerId\":{\"S\":\"$owner\"},\"transactionId\":{\"S\":\"$1\"},\"bookingDate\":{\"S\":\"$2\"},\"bookingKey\":{\"S\":\"$2#$1\"},\"amountMinor\":{\"S\":\"$3\"},\"currency\":{\"S\":\"USD\"}}"
}
invoke() { # route key, scope, extra event JSON
  aws lambda invoke --function-name localledger-dev-api --qualifier live --cli-binary-format raw-in-base64-out \
    --payload "{\"routeKey\":\"$1\",\"requestContext\":{\"authorizer\":{\"jwt\":{\"claims\":{\"sub\":\"$owner\"},\"scopes\":[\"$2\"]}}}$3}" "$out" >/dev/null
  cat "$out"
}
put smoke-1 2026-11-03 1250
put smoke-2 2026-11-15 -4999
put smoke-3 2026-12-01 300

listed="$(invoke "GET /api/transactions" ledger/transactions.read ',"queryStringParameters":{"from":"2026-11-01","to":"2026-11-30"}')"
check "date listing returns only the range" "smoke-2,smoke-1" "$(jq -r '.body | fromjson | [.transactions[].transactionId] | join(",")' <<<"$listed")"

created="$(invoke "POST /api/reports" ledger/reports.write ",\"headers\":{\"idempotency-key\":\"smoke-$(date +%s)\"},\"body\":\"{\\\"from\\\":\\\"2026-11-01\\\",\\\"to\\\":\\\"2026-11-30\\\"}\"")"
check "report accepted" 202 "$(jq -r .statusCode <<<"$created")"
job="$(jq -r '.body | fromjson | .jobId' <<<"$created")"

state=""
for _ in $(seq 1 30); do
  report="$(invoke "GET /api/reports/{jobId}" ledger/transactions.read ",\"pathParameters\":{\"jobId\":\"$job\"}")"
  state="$(jq -r '.body | fromjson | .status' <<<"$report")"
  [[ "$state" == SUCCEEDED || "$state" == FAILED ]] && break
  sleep 2
done
check "report pipeline (stream, Pipes, SQS, worker)" SUCCEEDED "$state"
url="$(jq -r '.body | fromjson | .downloadUrl // empty' <<<"$report")"
check "signed download" 200 "$(status "$url")"
check "report rows" 2 "$(curl -s --max-time 10 "$url" | grep -c .)"

rm -f "$out"
exit "$fail"
