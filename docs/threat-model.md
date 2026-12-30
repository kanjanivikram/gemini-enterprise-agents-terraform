# Threat model

For security, risk and compliance reviewers. It covers the agents, the payout service and what connects them.

## What's being protected

| Asset | Why it matters |
|---|---|
| Money | An agent can start a payout |
| Customers' personal details | Names, dates of birth, national IDs and bank accounts sit next to the claims |
| Claims and policies | Business records, and personal data in the descriptions |
| The agents' identities | Whoever acts as an agent gets its access |
| The audit trail | Shows a regulator who decided what |

## Who might attack

- **A customer or repair shop**, with text in a document. The most likely one: it needs no access at all.
- **An employee** who asks for a payout that isn't due, or approves their own.
- **An attacker with an employee's login.**
- **Someone who can change an agent's code or settings.**

## Threats and controls

| Threat | Control | Where |
|---|---|---|
| Hidden instruction in a document (indirect prompt injection) | Model Armor screens tool results before the model reads them. Invisible characters are removed first. The agent that reads documents has no payout tool | `agents/desk/guard.py`, `agents/desk/records.py`, `modules/screening` |
| Instruction typed by a user (direct prompt injection) | Model Armor screens every prompt in every agent | `agents/desk/guard.py` |
| An agent does more than it should (excessive agency) | One identity and one job per agent. Limits, daily cap and four-eyes rule in ordinary code | `modules/agents`, `services/payouts/payouts/rules.py` |
| Many small payouts instead of a large one | One payout per claim and a daily cap, counted in the same database transaction | `services/payouts/payouts/stores.py` |
| A part of a large claim, small enough to need no approval | The limit looks at what the claim pays in full, whatever the amount asked for | `services/payouts/payouts/rules.py` |
| Payout approved by the person who asked | Refused by the page, and checked again on every read | `services/payouts/payouts/rules.py` |
| Tool server taken over | It can't write approvals, and can't read documents or personal details | `modules/payouts` |
| Data sent to an attacker | Every destination has to be registered. The network has no route to the internet. A VPC Service Controls perimeter stops copies to other projects | `modules/gateway`, `modules/access-rules` |
| Personal details in an answer | No agent can read the table. Model Armor looks for national IDs and card numbers in answers | `modules/agents`, `modules/screening` |
| Personal details in logs | Prompts, answers and tool arguments are left out by default | `modules/agents`, `agents/desk/guard.py` |
| SQL injection through the model | The model fills in a claim number that has to match a pattern, and it's always a query parameter | `agents/desk/records.py` |
| One agent poses as another | Google issues the identity. Only the coordinator has the role to ask the others | `modules/agents` |
| Another website makes an approver's browser approve | The page checks where the request came from | `services/payouts/payouts/approvals_app.py` |
| Someone gets around Identity-Aware Proxy | The page checks the proxy's signature and doesn't trust plain headers | `services/payouts/payouts/approvals_app.py` |
| Staff build an agent of their own without these checks | The agent builder and agent sharing are off in the app | `modules/app` |
| Tampered container image | Images are scanned and signed. Cloud Run refuses the rest | `modules/images`, `scripts/build-image.sh` |
| Tampered Python package | Every package is pinned with its checksum | `agents/requirements.txt`, `services/payouts/requirements.txt` |
| A guardrail gets switched off | Alert when the gateway, an access rule or a Model Armor template changes | `modules/monitoring` |
| An attack gets through anyway | A person freezes all payouts, or cuts agents off at the gateway. [The guide](emergency-stop.md) says who can do what | `services/payouts/payouts/service.py`, `modules/access-rules` |
| Runaway cost | A cap on running copies per agent, a limit on data read per query, an optional budget | `modules/agents`, `agents/desk/records.py` |

## What's left

1. **The employee's name isn't proven.** It travels from the app through the agents to the payout service. The services check the agents, not the employee. Google's agent identity service can hand a user's own login to an agent; adding it would close this.
2. **Tokens aren't tied to the agent's certificate.** Agent Gateway has to open the connection to read it, and Google's documentation has you turn that protection off. A token stolen from an agent works elsewhere until it expires. Inside a VPC Service Controls perimeter, it only works from inside.
3. **Model Armor can be wrong both ways.** It misses attacks, and it can stop a harmless document. That's why nothing here depends on it alone.
4. **An adjuster's assessment is trusted.** Whoever can write to the claims table decides what may be paid.
5. **A hijacked agent can still pay what's due.** It can request correct payouts on open claims, up to the daily cap, before anyone notices. The cap and the freeze limit the damage.
6. **Two approvers together can do a lot.** One can approve what the other asked for, and one can lift the other's freeze.

## Framework alignment

| Framework | Relevant parts |
|---|---|
| OWASP Top 10 for LLM Applications | Prompt injection, sensitive information disclosure, excessive agency, supply chain, unbounded consumption |
| Google Secure AI Framework (SAIF) | Agent permissions, input and output checks, monitoring |
| NIST AI RMF 1.0 | MAP (context and risks), MEASURE (testing), MANAGE (response) |
| NAIC Model Bulletin on the use of AI by insurers | Governance, documentation, testing, human oversight |
| EU AI Act | Art. 12 record-keeping, Art. 14 human oversight, Art. 15 accuracy, robustness and cybersecurity |

> These controls support, but don't on their own satisfy, any regulatory requirement. Validate them with your security and compliance teams.
