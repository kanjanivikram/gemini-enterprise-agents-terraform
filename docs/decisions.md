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
