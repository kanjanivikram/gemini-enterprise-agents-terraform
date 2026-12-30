"""Claims in BigQuery, payouts and approvals in two separate Firestore databases.

The tool server may write to the payouts database only, the approval page to the
approvals database only. IAM enforces that, not this file.
"""

from collections.abc import Callable
from datetime import UTC, date, datetime
from decimal import Decimal

from google.api_core.exceptions import Aborted, AlreadyExists, RetryError
from google.api_core.retry import Retry, if_exception_type
from google.cloud import bigquery, firestore

from .rules import Approval, Claim, Payout, Policy, Rejected, is_large, needs_person


class BigQueryClaims:
    def __init__(self, client: bigquery.Client, dataset: str):
        self._client = client
        self._dataset = dataset

    def _one(self, sql: str, key: str) -> bigquery.Row | None:
        config = bigquery.QueryJobConfig(
            query_parameters=[bigquery.ScalarQueryParameter("key", "STRING", key)],
            maximum_bytes_billed=100 * 1024 * 1024,
        )
        rows = list(self._client.query_and_wait(sql, job_config=config, max_results=2))
        if len(rows) > 1:
            raise LookupError(f"{key} isn't unique")
        return rows[0] if rows else None

    def claim(self, claim_id: str) -> Claim | None:
        row = self._one(
            "SELECT claim_id, policy_number, status, loss_date, assessed_amount "
            f"FROM `{self._dataset}.claims` WHERE claim_id = @key",
            claim_id,
        )
        return Claim(**dict(row)) if row else None

    def policy(self, policy_number: str) -> Policy | None:
        row = self._one(
            "SELECT policy_number, starts_on, ends_on, coverage_limit, deductible "
            f"FROM `{self._dataset}.policies` WHERE policy_number = @key",
            policy_number,
        )
        return Policy(**dict(row)) if row else None


def _cents(amount: Decimal) -> int:
    return int(amount * 100)


def _dollars(cents: int) -> Decimal:
    return (Decimal(cents) / 100).quantize(Decimal("0.01"))


def _payout(payout_id: str, data: dict) -> Payout:
    return Payout(
        payout_id=payout_id,
        claim_id=data["claim_id"],
        amount=_dollars(data["amount_cents"]),
        # Payouts from before December 30, 2026 don't have it.
        claim_total=_dollars(data.get("claim_total_cents", data["amount_cents"])),
        requested_by=data["requested_by"],
        agent=data["agent"],
        over_daily_cap=data["over_daily_cap"],
    )


def _too_busy() -> Rejected:
    return Rejected(
        "too_busy", "Too many requests at the same moment. Nothing was done. Try again later."
    )


def _create(document: firestore.DocumentReference, data: dict) -> bool:
    """False if it exists already."""
    keep_trying = Retry(if_exception_type(Aborted), initial=0.1, maximum=2, timeout=20)
    try:
        keep_trying(document.create)(data)
    except AlreadyExists:
        return False
    except RetryError as error:
        raise _too_busy() from error
    return True


def _in_transaction[T](client: firestore.Client, run: Callable[[firestore.Transaction], T]) -> T:
    """Runs it completely or not at all. In a rush, some callers have to come back later."""
    try:
        return firestore.transactional(run)(client.transaction(max_attempts=10))
    except (Aborted, ValueError) as error:
        # Firestore gives up with a ValueError. Any other ValueError is a bug.
        if isinstance(error, ValueError) and not isinstance(error.__cause__, Aborted):
            raise
        raise _too_busy() from error


class FirestorePayouts:
    def __init__(self, client: firestore.Client):
        self._client = client
        self._payouts = client.collection("payouts")
        self._days = client.collection("days")

    def reserve(
        self, draft: Payout, today: date, limit: Decimal, daily_cap: Decimal
    ) -> tuple[Payout, bool]:
        payout_ref = self._payouts.document(draft.payout_id)
        day_ref = self._days.document(today.isoformat())

        def run(transaction: firestore.Transaction) -> tuple[Payout, bool]:
            existing = payout_ref.get(transaction=transaction)
            if existing.exists:
                return _payout(draft.payout_id, existing.to_dict()), False
            day = day_ref.get(transaction=transaction)
            paid_cents = day.get("paid_cents") if day.exists else 0

            waits = needs_person(
                draft.amount, draft.claim_total, _dollars(paid_cents), limit, daily_cap
            )
            data = {
                "claim_id": draft.claim_id,
                "amount_cents": _cents(draft.amount),
                "claim_total_cents": _cents(draft.claim_total),
                "requested_by": draft.requested_by,
                "agent": draft.agent,
                "over_daily_cap": waits and not is_large(draft.amount, draft.claim_total, limit),
                "requested_at": datetime.now(UTC),
            }
            transaction.create(payout_ref, data)
            if not waits:
                transaction.set(day_ref, {"paid_cents": paid_cents + _cents(draft.amount)})
            return _payout(draft.payout_id, data), True

        return _in_transaction(self._client, run)

    def get(self, payout_id: str) -> Payout | None:
        found = self._payouts.document(payout_id).get()
        return _payout(payout_id, found.to_dict()) if found.exists else None

    def recent(self, count: int) -> list[Payout]:
        newest = self._payouts.order_by("requested_at", direction="DESCENDING").limit(count)
        return [_payout(found.id, found.to_dict()) for found in newest.stream()]


class FirestoreApprovals:
    def __init__(self, client: firestore.Client):
        self._client = client
        self._approvals = client.collection("approvals")
        # Payouts are frozen as long as this document exists.
        self._freeze = client.collection("switches").document("freeze")

    def get(self, payout_id: str) -> Approval | None:
        found = self._approvals.document(payout_id).get()
        if not found.exists:
            return None
        data = found.to_dict()
        return Approval(
            payout_id, _dollars(data["amount_cents"]), data["decision"], data["decided_by"]
        )

    def record(self, approval: Approval) -> bool:
        return _create(
            self._approvals.document(approval.payout_id),
            {
                "amount_cents": _cents(approval.amount),
                "decision": approval.decision,
                "decided_by": approval.decided_by,
                "decided_at": datetime.now(UTC),
            },
        )

    def frozen_by(self) -> str | None:
        found = self._freeze.get()
        return (found.to_dict().get("frozen_by") or "someone") if found.exists else None

    def freeze(self, who: str) -> bool:
        return _create(self._freeze, {"frozen_by": who, "frozen_at": datetime.now(UTC)})

    def unfreeze(self, frozen_by: str) -> bool:
        # In a transaction, so nobody lifts a newer freeze that they haven't seen.
        def run(transaction: firestore.Transaction) -> bool:
            found = self._freeze.get(transaction=transaction)
            if not found.exists or (found.to_dict().get("frozen_by") or "someone") != frozen_by:
                return False
            transaction.delete(self._freeze)
            return True

        return _in_transaction(self._client, run)
