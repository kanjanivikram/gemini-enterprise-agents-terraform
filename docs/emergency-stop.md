# Emergency stop

For the person on duty when an agent, or someone using one, does something it shouldn't. Two switches: one for the money, one for the agents.

**Not sure? Freeze payouts first.** It takes one click and works at once, and lifting it costs nothing. Blocking an agent takes minutes to arrive.

| | Freeze payouts | Block agents |
|---|---|---|
| Stops | Every payout: new requests, approvals, and approved payouts that haven't been paid | Everything an agent sends, including questions to its model |
| Still works | Questions about claims and policies. Rejecting a payout | The other agents. The approval page |
| How | A button on the approval page | A Terraform variable |
| Works after | The next request | A few minutes, until the gateway has the new rules |
| Who can use it | Everyone who can approve payouts | Whoever can run Terraform for this project |
| Who can lift it | Any approver except the one who started it | Whoever can run Terraform for this project |

## 1. Freeze payouts

Open the approval page and press **Freeze all payouts**. The address comes from `terraform output` (`approvals_url`).

The switch is a record in the approvals database. The payout tools can read that database but can't write to it, so an agent can't lift a freeze. If the switch can't be read, requests fail and nothing is paid.

A freeze can't bring back money your payment system has already sent. Stop that at the bank.

## 2. Block the agent

In `terraform/environments/<yours>/terraform.tfvars`:

```hcl
blocked_agents = ["payout_agent"]

# Or all of them
# blocked_agents = ["coordinator", "policy_agent", "claims_agent", "payout_agent"]
```

Then change the access rules and nothing else:

```bash
terraform apply -target=module.claims_desk.module.access_rules
```

Read the plan before you say yes. It should change one access policy.

- Blocking `coordinator` closes the whole desk for staff, because every question goes through it.
- It needs `enforce_access_rules = true`. In dry run the gateway only logs, so Terraform refuses the setting.
- A blocked agent can still be reached, but it can't call its model, its data or its tools. Every attempt raises the alert "Agent tried to call something it isn't allowed to".

## 3. Look for the cause

Both switches raise an alert that names the person who used them: "Payouts frozen or released", and "Gateway, access rules or Model Armor changed".

This lists every payout decision of the last day, with the employee and the agent behind it:

```bash
gcloud logging read \
  'resource.type="cloud_run_revision" AND jsonPayload.event=~"^(payout|approval|unfreeze)"' \
  --freshness=1d --limit=200 \
  --format='table(timestamp, jsonPayload.event, jsonPayload.code, jsonPayload.payout_id, jsonPayload.claim_id, jsonPayload.amount_usd, jsonPayload.on_behalf_of, jsonPayload.approver, jsonPayload.person)'
```

Then answer these, in this order:

1. **Which payouts went through that shouldn't have?** Compare them with the adjuster's assessment. Small ones never had a person look at them.
2. **What was the agent told?** Its trace shows the question, and which documents it read. Open those documents yourself.
3. **Did one employee's name come up every time?** The name is passed on by the agents, so ask the person before you draw a conclusion.
4. **Did someone change an agent, a rule or a Model Armor template?** The alerts "Agent created, changed or deleted" and "Gateway, access rules or Model Armor changed" say who.

Reject what's waiting and looks wrong. That works during a freeze.

## 4. Turn it back on

1. Fix the cause, and say in the incident record what it was.
2. Remove the agent from `blocked_agents` and apply again. Wait until it answers a normal question.
3. Go through the payouts that were approved before the freeze. All of them become payable at the same moment.
4. Have someone who didn't start the freeze press **Lift the freeze**. The page refuses the person who did.

Practice this once in a sandbox. The person on duty should have pressed the button before they need it.

> Covered by automated tests, but not yet used on real Google Cloud. The gateway rule that blocks an agent has the same form as the one that keeps the claims agent away from payouts, which was [tested there](../README.md#tested-on-real-google-cloud).
