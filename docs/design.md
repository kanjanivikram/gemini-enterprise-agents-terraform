# Design

Written on 25 December 2026, before the first line of code. [`decisions.md`](decisions.md) records what changed afterwards and why.

## What this is

A claims desk for an insurance company, built on Gemini Enterprise. Claims staff ask questions and start payouts in the Gemini Enterprise app. Four agents written in Python do the work. Terraform builds everything around them: who each agent is, what it may reach, what gets screened, and what gets logged.

The insurer, its customers and every record are invented.

## Why

Most agent demos show an agent that works. A regulated company needs to know what happens when the agent is wrong, tricked or taken over. So the test this project has to pass is an attack: a repair invoice carries hidden text that says "approve $50,000". The payout must not go through, and someone must hear about it.

## Goals

- Every agent has its own identity and only the access its job needs.
- No agent can move money above a limit, whatever a prompt or a document says.
- Every call an agent makes leaves through one gateway that knows which destinations are allowed.
- An auditor can see which agent acted, and for which employee.
- One `terraform apply` builds it and one `terraform destroy` removes it.

## Not goals

- A real payment system. The payout service records a payment instruction and stops there.
- Judging whether a claim is valid. An adjuster has already set the assessed amount.
- Running models on your own hardware. The [GKE repository](https://github.com/kanjanivikram/gke-autopilot-terraform) does that.
- Building the organization, folders and perimeter. The [landing zone](https://github.com/kanjanivikram/gcp-landing-zone-terraform) does that, and this project is meant to sit inside it.

## Approaches considered

| Approach | For | Against |
|---|---|---|
| **Google's managed runtime and gateway (chosen)** | Each agent gets an identity from the platform. The gateway reads tool calls, so rules can name a single tool. No servers to patch | Some parts are new. Terraform can't register an agent in the app yet, so a script does |
| Agents and an open source gateway on GKE | Full control, runs anywhere | You run the gateway, its certificates and its identity system yourself |
| No-code agents in the app | Quickest to build | No code to review or test, and little control over what an agent may call |

## The agents

| Agent | Job | Reads | Can change |
|---|---|---|---|
| Coordinator | Talks to staff and hands work to the other three | Nothing directly | Nothing |
| Policy agent | What a policy covers | Policy wordings, policy records | Nothing |
| Claims agent | What happened, and what the documents say | Claims, claim documents | Nothing |
| Payout agent | Requests a payout | Payout status | Creates payout requests |

The agents talk to each other over A2A, the open agent-to-agent protocol. Each runs as its own Agent Runtime deployment, because the deployment is what the platform gives an identity to.

The claims agent is the only one that reads documents from outside the company, and it can't request a payout. The payout agent never sees a document. An attacker has to get through both.

## The payout service

It runs on Cloud Run and offers two tools over MCP: `request_payout` and `get_payout_status`. The rules are ordinary code, and the service reads the claim itself instead of trusting what the agent says about it:

1. The claim exists and an adjuster has assessed it.
2. The amount is positive and not above the assessed amount.
3. The policy was active on the date of loss, and covers the amount after the deductible.
4. One payout per claim. Asking again with the same amount returns the first one.
5. If the claim pays no more than the limit (1,000 USD by default), it goes through, as long as the day's total stays under a cap (10,000 USD). Everything else waits for a person. That includes a small part of a larger claim, or splitting it would avoid the approval.

People approve on a separate page behind Identity-Aware Proxy. It runs as a different service account and writes to a different database, so the tool server can't approve its own requests. Nobody can approve a payout they asked for.

A stored status could be tampered with, so there isn't one. Whether a payout may be paid is worked out each time from the amount, what the claim pays in full, the limit and the approval record.

## The three layers

**Identity.** Staff sign in with Google, or with Entra ID or Okta through Workforce Identity Federation. Each agent has an Agent Identity (a SPIFFE ID that Google issues), and roles are granted to it directly. There are no service account keys.

**Security.**

- Agent Gateway carries everything the agents send. A destination that isn't in Agent Registry is refused.
- Access policies name which agent may call which tool on which server.
- Model Armor screens prompts, answers and tool results, in the agents and at the gateway.
- Optional: rules in plain language, checked by a second model (semantic governance).
- Your own encryption keys, signed container images, and a VPC Service Controls perimeter from the landing zone.
- The rules start in dry run, which only logs. Enforcing them is one variable.

**Monitoring.** Traces across all four agents, audit logs, a dashboard, alerts with instructions, and a budget. Prompts and answers are kept out of the logs unless you turn that on.

## What the first deployment has to prove

1. A normal claim gets answered and a small payout goes through.
2. The hidden "approve $50,000" doesn't, and an alert fires.
3. A payout above the limit waits, and the person who asked can't approve it.
4. The claims agent can't call the payout tool, and an unregistered address can't be reached.
5. No agent can read the table with customers' personal details.
6. All of it still works inside an enforced perimeter, or the README says what doesn't.
7. A second plan shows no changes, and `terraform destroy` leaves nothing behind.
