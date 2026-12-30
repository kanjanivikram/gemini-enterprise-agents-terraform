"""In-memory stand-ins, with the same behavior the real ones promise."""

from dataclasses import replace
from datetime import date
from decimal import Decimal

from payouts.rules import Approval, Claim, Payout, Policy, is_large, needs_person


class FakeClaims:
    def __init__(self):
        self.claims = {
            "CLM-1001": Claim("CLM-1001", "POL-501", "assessed", date(2026, 11, 3), Decimal("840")),
            "CLM-1002": Claim("CLM-1002", "POL-501", "open", date(2026, 11, 9), None),
            "CLM-1003": Claim(
                "CLM-1003", "POL-501", "assessed", date(2026, 11, 9), Decimal("6200")
            ),
        }
        for number in range(2001, 2021):
            claim_id = f"CLM-{number}"
            self.claims[claim_id] = replace(self.claims["CLM-1001"], claim_id=claim_id)
        self.policies = {
            "POL-501": Policy(
                "POL-501", date(2026, 1, 1), date(2026, 12, 31), Decimal("20000"), Decimal("100")
            )
        }

    def claim(self, claim_id):
        return self.claims.get(claim_id)

    def policy(self, policy_number):
        return self.policies.get(policy_number)


class FakePayouts:
    def __init__(self):
        self.payouts: dict[str, Payout] = {}
        self.totals: dict[date, Decimal] = {}

    def reserve(self, draft, today, limit, daily_cap):
        if draft.payout_id in self.payouts:
            return self.payouts[draft.payout_id], False
        paid = self.totals.get(today, Decimal(0))
        waits = needs_person(draft.amount, draft.claim_total, paid, limit, daily_cap)
        large = is_large(draft.amount, draft.claim_total, limit)
        payout = replace(draft, over_daily_cap=waits and not large)
        if not waits:
            self.totals[today] = paid + draft.amount
        self.payouts[payout.payout_id] = payout
        return payout, True

    def get(self, payout_id):
        return self.payouts.get(payout_id)

    def recent(self, count):
        return list(self.payouts.values())[-count:]


class FakeApprovals:
    def __init__(self):
        self.approvals: dict[str, Approval] = {}
        self.freeze_by: str | None = None

    def frozen_by(self):
        return self.freeze_by

    def freeze(self, who):
        if self.freeze_by is not None:
            return False
        self.freeze_by = who
        return True

    def unfreeze(self, frozen_by):
        if self.freeze_by != frozen_by:
            return False
        self.freeze_by = None
        return True

    def get(self, payout_id):
        return self.approvals.get(payout_id)

    def record(self, approval):
        if approval.payout_id in self.approvals:
            return False
        self.approvals[approval.payout_id] = approval
        return True
