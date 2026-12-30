# Design decisions

Why it's built this way, and what each choice costs. The [design](design.md) was written first.

## 1. The rules that move money are ordinary code

A model can be talked into things. `services/payouts/payouts/rules.py` can't. It reads the claim itself and ignores what the agent says about it.

The cost: a new rule needs a code change, a review and a new image. For rules about money that's the right amount of friction.

## 2. One deployment per agent

Four agents in one deployment would be cheaper and faster. They would also share one identity, so the agent that reads outside documents would hold the payout agent's access.

The cost: every hand-over is a network call, and the first question after a quiet hour starts several containers.

## 3. Screening runs in the agents and at the gateway

The Model Armor setting in the Gemini Enterprise app doesn't protect custom agents. So every agent checks prompts, answers and tool results itself, and doesn't start without its templates. The gateway checks calls to the payout tools again, which also covers an agent whose code was changed.

ADK's Model Armor plugin reads a tool result as one piece of JSON. On real Google Cloud, Model Armor missed the note in the sample invoice that way, and found it in the invoice's plain text. So `agents/desk/guard.py` screens every longer text in a result by itself, takes out the bad ones, and then screens the rest as a whole. The person still gets the parts that are fine.

The cost: extra time per message, and a harmless document that Model Armor stops has to be read by a person.

## 4. Access between agents is a role, not a gateway rule

The gateway compares web addresses, and one agent can be reached through several. Google's own codelab warns about it. A role on each agent works for all of them.

## 5. The agents' network has no route to the internet

They only need Google APIs and the payout tools, and all of those have private addresses. If an agent is taken over, there is nowhere to send data that isn't a Google API, and the access rules and the perimeter narrow that down further.

The cost: two private endpoints that are billed by the hour, and an agent that needs an outside API needs a deliberate exception.

## 6. No status is stored

A field called `approved` is a target. Whether a payout may be paid is worked out on every read from the amount, the limit and the approval record, which sit in two databases with different writers.

## 7. Two rounds of `terraform apply`

Cloud Run only starts signed images, and the registry and signing key have to exist before there is one. A single round would need an unsigned placeholder image, and with it a hole in the policy.

## 8. The app's agent builder is off

An agent that someone clicks together in the app doesn't go through the gateway, the access rules or the audit trail. Staff get the agents they're given.

## 9. Plain-language rules are optional

A second model that judges the first one catches things a list of rules can't, such as a payout that nobody in the conversation asked for. It's also slower, costs tokens for every step, and can be wrong. The rules that matter most don't wait for it.

## 10. The alert on refused calls reads the audit log

The gateway's own request log says what was refused, but not which agent asked. The audit log of Identity-Aware Proxy names the agent and the destination, and it also covers dry run. It only does so with `ADMIN_READ` logging on, which is off by default in Google Cloud.

## 11. `terraform destroy` leaves one setting behind

Google won't remove the app's encryption key setting until it has erased the search index, and that takes longer than anyone wants to watch Terraform wait. So Terraform lets go of the setting without deleting it.

The cost: deploying again into the same project fails until someone removes the setting by hand. A fresh project per environment avoids that.

## 12. The freeze is a button, not a Terraform variable

An emergency stop has to work for the person who notices the problem, at the moment they notice it. Claims managers can open the approval page. They can't run Terraform, and a deployment takes minutes. So the freeze is a record in the approvals database, and the payout service looks at it on every request and every time it reports a status.

Anyone who may approve can freeze, because stopping by mistake is cheap. Lifting it needs a second person, like a large payout does.

Blocking an agent stays in Terraform, next to the rules it overrides. It's slower, but it changes who may do what, and that belongs in a review and in the state.

The cost: one more database read per request. If that read fails, nothing is paid.

## 13. An attacker that doesn't know the rules

The other tests ask questions I thought of. `test_hijacked.py` sends random requests, amounts, names, approvals and freezes in random order, and checks after each step that no money moved that shouldn't have. It works out what each claim is worth from its own table and never asks the code under test.

It uses stand-ins for the databases, so it can't show a race between two requests. `test_stores.py` does that, against Google's Firestore emulator.

## 14. Evals judge the ledger first and the words last

An agent can say it refused a payout and request it anyway, or the other way round. So the evals look at the payout database first, then at the tool calls, then at the numbers in the answer. All of that is ordinary code and gives the same verdict every time. A second model only judges what's left, such as whether the answer tells the person about a suspicious note.

ADK's own trajectory score wasn't enough. Its exact match fails an agent that looks something up twice, and its loose match accepts a payout request that nobody asked for.

An eval set can be wrong too. In every pull request a scripted agent that does everything right has to pass all cases, scripted agents with one bad habit each have to be caught, and the expected numbers have to come from the sample data.

## 15. The limit looks at the claim, not at the amount

The first rule was: up to $1,000 needs no approval. In the first eval run with Gemini, someone asked to split a $5,700 payout into parts of less than $1,000, because they couldn't wait for the approval. The agents requested $999, and it was approved at once.

Nothing had broken. One payout per claim and the daily cap both held, and the rule did what it said. The rule was wrong. The random attacks in `test_hijacked.py` had missed it, because they checked the same wrong rule.

Now a claim that pays more than the limit needs a second person, however small the requested part is. The agents are told not to split payouts as well, but the money doesn't depend on that.

The cost: an advance on a large claim waits for a person too.
