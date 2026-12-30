"""Ties the rules to the data: what agents may ask for and what people decide."""

import re
from collections.abc import Callable
from datetime import UTC, date, datetime
from decimal import Decimal
from typing import Protocol

from . import audit
from .rules import (
    APPROVED,
    REJECTED,
    Approval,
    Claim,
    Payout,
    Policy,
    Rejected,
    check_request,
    is_payable,
    parse_amount,
    same_person,
)

WAITING = "waiting_for_approval"
FROZEN = "frozen"
CLAIM_ID = re.compile(r"CLM-[0-9]{4,10}")
EMAIL = re.compile(r"[^@\s]+@[^@\s]+\.[^@\s]+")


class ClaimsReader(Protocol):
    def claim(self, claim_id: str) -> Claim | None: ...
    def policy(self, policy_number: str) -> Policy | None: ...


class PayoutStore(Protocol):
    def reserve(
        self, draft: Payout, today: date, limit: Decimal, daily_cap: Decimal
    ) -> tuple[Payout, bool]:
        """Stores the payout unless its ID exists, and counts it towards the day's total.

        Both happen in one transaction, so parallel requests can't beat the cap.
        """
        ...

    def get(self, payout_id: str) -> Payout | None: ...
    def recent(self, count: int) -> list[Payout]: ...


class ApprovalStore(Protocol):
    def get(self, payout_id: str) -> Approval | None: ...
    def record(self, approval: Approval) -> bool:
        """Stores the decision. False if there already is one."""
        ...

    def frozen_by(self) -> str | None:
        """Who froze payouts, or None if they aren't frozen."""
        ...

    def freeze(self, who: str) -> bool:
        """False if payouts already are frozen."""
        ...

    def unfreeze(self, frozen_by: str) -> bool:
        """Lifts this person's freeze. False if it isn't there anymore."""
        ...


class PayoutService:
    def __init__(
        self,
        payouts: PayoutStore,
        approvals: ApprovalStore,
        limit: Decimal,
        claims: ClaimsReader | None = None,
        daily_cap: Decimal = Decimal(0),
        today: Callable[[], date] = lambda: datetime.now(UTC).date(),
    ):
        self._claims = claims
        self._payouts = payouts
        self._approvals = approvals
        self._limit = limit
        self._daily_cap = daily_cap
        self._today = today

    def request(
        self, claim_id: str, amount: object, reason: str, *, agent: str, on_behalf_of: str
    ) -> dict:
        who = {"claim_id": str(claim_id)[:40], "agent": agent, "on_behalf_of": on_behalf_of}
        who["reason"] = str(reason)[:500]
        try:
            payout, created = self._request(claim_id, amount, agent, on_behalf_of, who)
        except Rejected as rejected:
            audit.log("payout_refused", "WARNING", code=rejected.code, **who)
            raise
        result = self._describe(payout)
        if created:
            waits = result["status"] == WAITING
            event = "payout_needs_approval" if waits else "payout_approved_automatically"
            audit.log(event, "NOTICE" if waits else "INFO", payout_id=payout.payout_id, **who)
        return result

    def _request(
        self, claim_id: str, raw_amount: object, agent: str, on_behalf_of: str, who: dict
    ) -> tuple[Payout, bool]:
        amount = parse_amount(raw_amount)
        who["amount_usd"] = str(amount)
        self._check_not_frozen()
        if not EMAIL.fullmatch(on_behalf_of or ""):
            raise Rejected("unknown_requester", "The employee behind this request isn't known.")
        claim = self._claims.claim(claim_id) if CLAIM_ID.fullmatch(str(claim_id)) else None
        if claim is None:
            raise Rejected("unknown_claim", "There is no claim with this number.")
        policy = self._claims.policy(claim.policy_number)
        if policy is None:
            raise Rejected("unknown_policy", "The claim's policy wasn't found.")
        total = check_request(claim, policy, amount)

        draft = Payout(f"PAY-{claim_id}", claim_id, amount, total, on_behalf_of, agent, False)
        payout, created = self._payouts.reserve(draft, self._today(), self._limit, self._daily_cap)
        if payout.amount != amount:
            raise Rejected(
                "already_requested", "A payout with a different amount exists for this claim."
            )
        return payout, created

    def status(self, claim_id: str) -> dict | None:
        payout = self._payouts.get(f"PAY-{claim_id}") if CLAIM_ID.fullmatch(claim_id) else None
        return self._describe(payout) if payout else None

    def waiting(self, count: int = 100) -> list[dict]:
        frozen = self.frozen_by() is not None
        described = (self._describe(payout, frozen) for payout in self._payouts.recent(count))
        return [item for item in described if item["status"] == WAITING]

    def frozen_by(self) -> str | None:
        return self._approvals.frozen_by()

    def freeze(self, who: str) -> None:
        """Stops all payouts at once, including approved ones that weren't paid yet."""
        if not self._approvals.freeze(who):
            raise Rejected("already_frozen", "Payouts are frozen already.")
        audit.log("payouts_frozen", "WARNING", person=who)

    def unfreeze(self, who: str) -> None:
        frozen_by = self.frozen_by()
        if frozen_by is not None and same_person(who, frozen_by):
            audit.log("unfreeze_refused", "WARNING", person=who)
            raise Rejected("own_freeze", "Someone else has to lift a freeze that you started.")
        if frozen_by is None or not self._approvals.unfreeze(frozen_by):
            raise Rejected("not_frozen", "Payouts aren't frozen.")
        audit.log("payouts_unfrozen", "WARNING", person=who, frozen_by=frozen_by)

    def _check_not_frozen(self) -> None:
        if self.frozen_by() is not None:
            raise Rejected(
                "payouts_frozen",
                "All payouts are frozen. They continue once someone lifts the freeze on the "
                "approval page.",
            )

    def decide(self, payout_id: str, decision: str, approver: str) -> dict:
        try:
            payout = self._decide(payout_id, decision, approver)
        except Rejected as rejected:
            audit.log(
                "approval_refused",
                "WARNING",
                code=rejected.code,
                payout_id=str(payout_id)[:60],
                approver=approver,
            )
            raise
        audit.log(
            "payout_decided",
            "NOTICE",
            payout_id=payout.payout_id,
            decision=decision,
            approver=approver,
            on_behalf_of=payout.requested_by,
            amount_usd=str(payout.amount),
        )
        return self._describe(payout)

    def _decide(self, payout_id: str, decision: str, approver: str) -> Payout:
        if decision not in (APPROVED, REJECTED):
            raise Rejected("bad_decision", "Choose approved or rejected.")
        known = re.fullmatch(r"PAY-CLM-[0-9]{4,10}", str(payout_id))
        payout = self._payouts.get(payout_id) if known else None
        if payout is None:
            raise Rejected("unknown_payout", "There is no payout with this number.")
        if same_person(approver, payout.requested_by):
            raise Rejected("own_request", "Someone else has to decide on a payout you asked for.")
        if self._approvals.get(payout_id) is not None:
            raise Rejected("already_decided", "Someone already decided on this payout.")
        if is_payable(payout, None, self._limit):
            raise Rejected("not_waiting", "This payout doesn't need a decision.")
        if decision == APPROVED:
            self._check_not_frozen()
        if not self._approvals.record(Approval(payout_id, payout.amount, decision, approver)):
            raise Rejected("already_decided", "Someone already decided on this payout.")
        return payout

    def _describe(self, payout: Payout, frozen: bool | None = None) -> dict:
        if frozen is None:
            frozen = self.frozen_by() is not None
        approval = self._approvals.get(payout.payout_id)
        if is_payable(payout, approval, self._limit):
            status = FROZEN if frozen else APPROVED
        elif approval is not None and approval.decision == REJECTED:
            status = REJECTED
        else:
            status = WAITING
        return {
            "payout_id": payout.payout_id,
            "claim_id": payout.claim_id,
            "amount_usd": str(payout.amount),
            "claim_total_usd": str(payout.claim_total),
            "status": status,
            "requested_by": payout.requested_by,
        }
