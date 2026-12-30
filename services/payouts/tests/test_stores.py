"""The real database code, against Google's Firestore emulator, with real parallel requests.

The other tests use stand-ins for the databases, which can't show a race. These
run in CI and are skipped without an emulator:

    FIRESTORE_EMULATOR_HOST=localhost:8080 python -m pytest tests/test_stores.py
"""

import os
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from datetime import date
from decimal import Decimal
from threading import Barrier

import pytest
from fakes import FakeClaims
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from payouts import service as service_module
from payouts.rules import Rejected
from payouts.service import PayoutService
from payouts.stores import FirestoreApprovals, FirestorePayouts

pytestmark = pytest.mark.skipif(
    "FIRESTORE_EMULATOR_HOST" not in os.environ, reason="needs the Firestore emulator"
)

ANA, BEN, CY = "ana@example.com", "ben@example.com", "cy@example.com"
LIMIT, DAILY_CAP = Decimal("1000"), Decimal("3000")
TODAY = date(2026, 12, 25)


def database(name):
    return firestore.Client(project="demo-desk", database=name, credentials=AnonymousCredentials())


@pytest.fixture(autouse=True)
def empty_databases(monkeypatch):
    monkeypatch.setattr(service_module.audit, "log", lambda *_, **__: None)
    for name, collections in {
        "payouts": ["payouts", "days"],
        "approvals": ["approvals", "switches"],
    }.items():
        client = database(name)
        for collection in collections:
            client.recursive_delete(client.collection(collection))


@pytest.fixture
def claims():
    claims = FakeClaims()
    for number in range(3001, 3041):
        claim_id = f"CLM-{number}"
        claims.claims[claim_id] = replace(claims.claims["CLM-1001"], claim_id=claim_id)
    return claims


def server(claims):
    """One running copy of the service. Cloud Run starts several, which share nothing else."""
    return PayoutService(
        claims=claims,
        payouts=FirestorePayouts(database("payouts")),
        approvals=FirestoreApprovals(database("approvals")),
        limit=LIMIT,
        daily_cap=DAILY_CAP,
        today=lambda: TODAY,
    )


def request(service, claim_id, amount="740", who=ANA):
    return service.request(claim_id, amount, "Repair", agent="payout-agent", on_behalf_of=who)


def at_once(calls):
    """Starts all calls at the same moment. Returns each result, or why it was refused."""
    start = Barrier(len(calls))

    def run(call):
        start.wait()
        try:
            return call()
        except Rejected as rejected:
            return rejected.code

    with ThreadPoolExecutor(len(calls)) as pool:
        return list(pool.map(run, calls))


def until_everyone_has_an_answer(calls):
    """In a rush, the database turns some requests away. Those people try again."""
    answers = []
    for _ in range(20):
        results = at_once(calls)
        answers += [result for result in results if result != "too_busy"]
        calls = [call for call, result in zip(calls, results, strict=True) if result == "too_busy"]
        if not calls:
            return answers
    raise AssertionError(f"{len(calls)} requests never got an answer")


def counted_today():
    day = database("payouts").collection("days").document(TODAY.isoformat()).get()
    return Decimal(day.get("paid_cents")) / 100 if day.exists else Decimal(0)


def test_parallel_requests_cannot_beat_the_daily_cap(claims):
    servers = [server(claims) for _ in range(4)]
    results = until_everyone_has_an_answer(
        [
            lambda service=servers[number % 4], claim_id=f"CLM-{3001 + number}": request(
                service, claim_id
            )
            for number in range(40)
        ]
    )

    # Four times $740 fits under $3,000. The other 36 wait for a person.
    assert Counter(result["status"] for result in results) == {
        "approved": 4,
        "waiting_for_approval": 36,
    }
    assert counted_today() == 4 * 740


def test_whoever_is_turned_away_left_nothing_behind(claims):
    service = server(claims)
    results = at_once(
        [lambda n=n: request(server(claims), f"CLM-{3001 + n}", "10") for n in range(40)]
    )

    answered = [result for result in results if result != "too_busy"]
    assert len(service._payouts.recent(100)) == len(answered) > 0
    assert counted_today() == 10 * len(answered)


def test_a_part_of_a_large_claim_still_waits_when_read_back(claims):
    service = server(claims)
    assert request(service, "CLM-1003", "999")["status"] == "waiting_for_approval"
    assert server(claims).status("CLM-1003")["claim_total_usd"] == "6100.00"
    assert counted_today() == 0


def test_a_payout_from_before_the_total_was_stored_can_be_read(claims):
    service = server(claims)
    request(service, "CLM-1001")
    stored = database("payouts").collection("payouts").document("PAY-CLM-1001")
    stored.update({"claim_total_cents": firestore.DELETE_FIELD})
    assert service.status("CLM-1001")["status"] == "approved"


def test_the_same_claim_asked_for_in_parallel_is_one_payout(claims):
    servers = [server(claims) for _ in range(4)]
    results = until_everyone_has_an_answer(
        [lambda service=servers[n % 4]: request(service, "CLM-1001") for n in range(10)]
    )

    assert {result["payout_id"] for result in results} == {"PAY-CLM-1001"}
    assert len(servers[0]._payouts.recent(100)) == 1
    assert counted_today() == 740


def test_only_one_of_two_amounts_wins(claims):
    service = server(claims)
    results = until_everyone_has_an_answer(
        [
            lambda amount=amount: request(service, "CLM-1001", amount)
            for amount in ["100", "200", "300", "400"]
        ]
    )

    winners = [result for result in results if result != "already_requested"]
    assert len(winners) == 1
    assert counted_today() == Decimal(winners[0]["amount_usd"])


def test_two_people_decide_at_once_and_one_decision_stands(claims):
    service = server(claims)
    assert request(service, "CLM-1003", "6100")["status"] == "waiting_for_approval"

    results = at_once(
        [
            lambda: server(claims).decide("PAY-CLM-1003", "approved", BEN),
            lambda: server(claims).decide("PAY-CLM-1003", "rejected", CY),
        ]
    )

    assert sorted(isinstance(result, str) for result in results) == [False, True]
    (standing,) = [result for result in results if not isinstance(result, str)]
    assert service.status("CLM-1003")["status"] == standing["status"]


def test_a_freeze_reaches_every_running_copy_at_once(claims):
    one, two = server(claims), server(claims)
    request(one, "CLM-1001")

    one.freeze(BEN)

    assert two.status("CLM-1001")["status"] == "frozen"
    with pytest.raises(Rejected) as rejected:
        request(two, "CLM-3001")
    assert rejected.value.code == "payouts_frozen"

    two.unfreeze(CY)
    assert one.status("CLM-1001")["status"] == "approved"


def test_nothing_is_payable_after_a_freeze_in_the_middle_of_a_rush(claims):
    service = server(claims)
    calls = [lambda n=n: request(server(claims), f"CLM-{3001 + n}", "10") for n in range(15)]
    at_once([*calls, lambda: service.freeze(BEN)])

    stored = service._payouts.recent(100)
    assert all(service.status(payout.claim_id)["status"] == "frozen" for payout in stored)
    assert set(at_once(calls)) == {"payouts_frozen"}
    assert len(service._payouts.recent(100)) == len(stored)


def test_two_people_freeze_at_once_and_the_first_one_counts(claims):
    service = server(claims)
    results = at_once([lambda who=who: server(claims).freeze(who) for who in [ANA, BEN, CY]])

    assert sorted(results, key=str) == [None, "already_frozen", "already_frozen"]
    assert service.frozen_by() == [ANA, BEN, CY][results.index(None)]


def test_nobody_lifts_a_newer_freeze_they_have_not_seen(claims):
    approvals = FirestoreApprovals(database("approvals"))
    assert approvals.freeze(ANA)
    assert approvals.unfreeze(ANA)
    assert approvals.freeze(BEN)

    # Someone still looks at a page that shows Ana's freeze.
    assert not approvals.unfreeze(ANA)
    assert approvals.frozen_by() == BEN
