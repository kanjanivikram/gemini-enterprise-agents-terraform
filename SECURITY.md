# Security policy

## Reporting a vulnerability

Please do not open a public issue for security problems. Use GitHub's **Report a vulnerability** button on the Security tab of this repository to send a private advisory. You'll get a reply within 5 working days.

## Supported versions

Only the latest commit on `main` gets fixes.

## How this repository is checked

Every pull request and every push to `main` runs these. Any failure turns the build red.

| Check | Tool |
|---|---|
| Payout rules, tool server and approval page | `pytest` |
| Agents, alone and together over HTTP, including agents that were taken over | `pytest` with scripted models |
| Python lint, with security rules | `ruff` |
| Container images build and don't run as root | `docker` |
| Terraform format, schema and lint | `terraform fmt`, `terraform validate`, `tflint` |
| Unit tests with mocked providers | `terraform test` |
| Do the tests catch a weakened control? | `scripts/sabotage-tests.sh` |
| Security scan of Terraform, Dockerfiles and workflows | `checkov`, with results in the Security tab |

GitHub Actions are pinned to full commit SHAs and run with a read-only token. Python packages are pinned with checksums.

## Safe use

- Deploy to a sandbox project first, and leave `enforce_access_rules` off until the logs are clean.
- Keep the right to change agents (`aiplatform.reasoningEngines.update`) to a few people. Whoever changes an agent's code gets its access.
- Don't make the same group both `staff` and `approvers`. The page refuses to let people approve their own requests, but two friends can still approve each other's.
- Leave `log_contents` off with real customers.
- Never commit `terraform.tfvars` or state files. `.gitignore` excludes them.
- Store state in a CMEK-encrypted Cloud Storage backend with versioning and restricted access.
