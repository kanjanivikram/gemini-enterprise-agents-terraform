# Contributing

Open an issue first for anything larger than a fix, so we can agree on the approach.

## Before you open a pull request

You need Python 3.12, Terraform 1.12.2 or later, `tflint` and `checkov`. None of the checks need a Google Cloud account.

```bash
# Payout service
python3.12 -m venv .venv-payouts
.venv-payouts/bin/pip install --require-hashes -r services/payouts/requirements.txt
.venv-payouts/bin/pip install -r requirements-dev.txt
(cd services/payouts && ../../.venv-payouts/bin/python -m pytest)

# Agents
python3.12 -m venv .venv-agents
.venv-agents/bin/pip install --require-hashes -r agents/requirements.txt
.venv-agents/bin/pip install -r requirements-dev.txt
(cd agents && ../.venv-agents/bin/python -m pytest)

# Terraform: each module you changed, and terraform/ itself
terraform fmt -recursive
terraform -chdir=terraform/modules/agents init -backend=false
terraform -chdir=terraform/modules/agents test
checkov -d . --framework terraform dockerfile github_actions --quiet --compact
```

## Rules

- A new security control needs a test that fails when the control is weakened. For Terraform, add a line to `scripts/sabotage-tests.sh`.
- Anything that decides about money goes into `services/payouts/payouts/rules.py`, never into an agent's instructions.
- If you change an agent's instructions, tools or model, run its [evals](agents/evals/README.md) before and after, and put both results in the pull request.
- If you change a payout tool, run `UPDATE_TOOL_LIST=1 python -m pytest` in `services/payouts`. The gateway keeps a copy of the tool list.
- After changing a `pyproject.toml`, rebuild the lock file with the command at the top of `requirements.txt`.
- About once a month, run the same command with `--upgrade` to pick up new package versions.
- An exception to the scan needs a reason that a reviewer can check.
- If you add a variable, update the inputs table in the README.
- Say in the pull request whether you deployed the change to a sandbox project.
