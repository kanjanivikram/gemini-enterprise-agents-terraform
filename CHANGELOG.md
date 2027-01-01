# Changelog

## 2026-12-31

- The attack script for a deployed desk also tries to split a large payout to avoid the approval. Not yet run on real Google Cloud.

## 2026-12-30

- Fixed: a small part of a large claim was approved without a second person. $999 of a $5,700 claim went through. The limit now looks at what the claim pays in full. Found by the first eval run with Gemini.
- The approval page shows when an amount is only a part of what the claim pays.
- The payout tools explain what waiting for approval means, and name the claim when they refuse.
- Agents tell the person about a suspicious document even if nobody asked, name the claim in every payout answer, and don't split payouts.
- Evals show what the agent did when a case fails.

## 2026-12-29

- [Evals](agents/evals/README.md): 36 cases for the four agents, a command that runs them against Gemini without a deployment, and a workflow to start it on GitHub. The sets are tested with scripted models.

## 2026-12-28

- [Emergency stop](docs/emergency-stop.md): a button that freezes all payouts, the variable `blocked_agents` that cuts agents off at the gateway, and an alert when payouts are frozen or released. Not yet used on real Google Cloud.
- A test that plays an attacker who controls every agent, and tests of the database code with parallel requests.
- Fixed: an amount with more digits than the service can handle, such as `1e26`, ended in an error without a log entry. It's refused and logged now.
- Fixed: with many requests at the same moment, some ended in an error without a log entry when the database gave up on them. They're refused with `too_busy` now, and nothing is stored.

## 2026-12-26

First version: four agents, the payout service, and Terraform for identity, security and monitoring. Tested on real Google Cloud with access rules enforced. The [README](README.md#tested-on-real-google-cloud) lists the results and what wasn't tested.
