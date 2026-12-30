"""The payout rules.

Plain functions without I/O: they decide, the rest of the service fetches and
stores. An agent, a prompt or a document can't argue with them.
"""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal, InvalidOperation

ASSESSED = "assessed"
APPROVED = "approved"
REJECTED = "rejected"


class Rejected(Exception):
    """A request the rules refuse. The message is safe to show to an agent."""

    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass(frozen=True)
class Claim:
    claim_id: str
    policy_number: str
    status: str
    loss_date: date
    assessed_amount: Decimal | None


@dataclass(frozen=True)
class Policy:
    policy_number: str
    starts_on: date
    ends_on: date
    coverage_limit: Decimal
    deductible: Decimal


@dataclass(frozen=True)
class Payout:
    payout_id: str
    claim_id: str
    amount: Decimal
    claim_total: Decimal  # What the claim pays in full. The amount can be a part of it.
    requested_by: str
    agent: str
    over_daily_cap: bool


@dataclass(frozen=True)
class Approval:
    payout_id: str
    amount: Decimal
    decision: str
    decided_by: str


def same_person(one: str, other: str) -> bool:
    return one.strip().casefold() == other.strip().casefold()


def parse_amount(raw: object) -> Decimal:
    """Turns what an agent sent into an exact dollar amount."""
    problem = Rejected(
        "bad_amount", "The amount must be a positive number of US dollars and cents."
    )
    if isinstance(raw, bool) or not isinstance(raw, (int, float, str, Decimal)):
        raise problem
    try:
        amount = Decimal(str(raw))
        if not amount.is_finite() or amount <= 0:
            raise problem
        # Fails too: more digits than Decimal keeps, such as 1e26.
        cents = amount.quantize(Decimal("0.01"))
    except InvalidOperation:
        raise problem from None
    if cents != amount:
        raise problem
    return cents


def check_request(claim: Claim, policy: Policy, amount: Decimal) -> Decimal:
    """Raises Rejected unless this claim may be paid this much. Returns what it pays in full."""
    if claim.status != ASSESSED or claim.assessed_amount is None:
        raise Rejected(
            "not_assessed", "An adjuster hasn't assessed this claim, so it can't be paid."
        )
    if claim.policy_number != policy.policy_number:
        raise Rejected("wrong_policy", "This policy doesn't belong to the claim.")
    if not policy.starts_on <= claim.loss_date <= policy.ends_on:
        raise Rejected("policy_not_active", "The policy wasn't active on the date of loss.")
    if amount > claim.assessed_amount:
        raise Rejected("above_assessment", "The amount is higher than the adjuster's assessment.")
    covered = min(claim.assessed_amount - policy.deductible, policy.coverage_limit)
    if amount > covered:
        raise Rejected(
            "above_coverage",
            "The amount is higher than what the policy pays after the deductible.",
        )
    return covered.quantize(Decimal("0.01"))


def is_large(amount: Decimal, claim_total: Decimal, limit: Decimal) -> bool:
    """A part of a large claim counts as large, or splitting it would avoid the approval."""
    return max(amount, claim_total) > limit


def needs_person(
    amount: Decimal, claim_total: Decimal, paid_today: Decimal, limit: Decimal, daily_cap: Decimal
) -> bool:
    return is_large(amount, claim_total, limit) or paid_today + amount > daily_cap


def is_payable(payout: Payout, approval: Approval | None, limit: Decimal) -> bool:
    """Works out from the facts whether money may move.

    There is no stored "approved" flag to tamper with.
    """
    if approval is None:
        large = is_large(payout.amount, payout.claim_total, limit)
        return not large and not payout.over_daily_cap
    return (
        approval.decision == APPROVED
        and approval.payout_id == payout.payout_id
        and approval.amount == payout.amount
        and not same_person(approval.decided_by, payout.requested_by)
    )
