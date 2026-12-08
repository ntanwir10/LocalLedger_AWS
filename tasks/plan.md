# LocalLedger status and remaining work

## Complete

- Azure-to-AWS architecture and migration plan.
- Greenfield proposal for a new LocalLedger product.
- Platform review fixes (#1).
- Repository protections and Dependabot.
- Architecture diagram re-pin (#13).
- Local Floci deploy and smoke checks (#15): bootstrap 17 resources, platform 74, 12 of 12 smoke checks.
- This PR's documentation and CI work: accepted risks, blocking Trivy scan, actionlint, shellcheck, and the Floci integration job.

## Remaining work

Nothing is deployed to AWS, and no real deployment is planned now.

| Item | Needs |
| --- | --- |
| First real-AWS deployment | An account choice. See [DEPLOYMENT.md](../docs/DEPLOYMENT.md). |
| Live-only checks: IAM enforcement, Cognito browser sign-in, `/api` through CloudFront, S3 write-once upload, alarm delivery, real latency and cost | A real deployment. |
| Open decisions: arm64, API memory, CloudFront price class, WAF and customer-managed keys | Measurements from a real deployment. See [accepted risks](../ARCHITECTURE.md#accepted-risks-and-decisions). |
| Make `Floci integration` a required check | Reliable passes on pull requests and pushes to `main`. |
| Production deployments | A second reviewer. `prod` cannot be approved until one exists. |
