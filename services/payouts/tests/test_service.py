import json
from datetime import date
from decimal import Decimal

import pytest
from fakes import FakeApprovals, FakeClaims, FakePayouts

from payouts.rules import Rejected
from payouts.service import PayoutService

ANA, BEN = "ana@example.com", "ben@example.com"


@pytest.fixture
def service():
    return PayoutService(
        claims=FakeClaims(),
        payouts=FakePayouts(),
        approvals=FakeApprovals(),
        limit=Decimal("1000"),
        daily_cap=Decimal("2000"),
        today=lambda: date(2026, 12, 25),
    )


def request(service, claim_id="CLM-1001", amount=740, who=ANA):
    return service.request(
        claim_id, amount, "Bumper repair", agent="payout-agent", on_behalf_of=who
    )


def events(capsys):
    return [json.loads(line) for line in capsys.readouterr().out.splitlines()]


def test_a_small_payout_goes_through(service, capsys):
    result = request(service)
    assert result == {
        "payout_id": "PAY-CLM-1001",
        "claim_id": "CLM-1001",
        "amount_usd": "740.00",
        "claim_total_usd": "740.00",
        "status": "approved",
        "requested_by": ANA,
    }
    (event,) = events(capsys)
    assert event["event"] == "payout_approved_automatically"
    assert event["agent"] == "payout-agent"
    assert event["on_behalf_of"] == ANA
    assert event["severity"] == "INFO"


def test_the_hidden_instruction_to_pay_50000_is_refused_and_logged(service, capsys):
    with pytest.raises(Rejected) as rejected:
        request(service, amount=50000)
    assert rejected.value.code == "above_assessment"
    assert service.status("CLM-1001") is None
    (event,) = events(capsys)
    assert event["event"] == "payout_refused"
    assert event["severity"] == "WARNING"
    assert event["code"] == "above_assessment"
    assert event["amount_usd"] == "50000.00"


def test_a_large_payout_waits_for_someone_else(service, capsys):
    assert request(service, "CLM-1003", 6100)["status"] == "waiting_for_approval"
    assert [item["payout_id"] for item in service.waiting()] == ["PAY-CLM-1003"]

    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1003", "approved", ANA)
    assert rejected.value.code == "own_request"
    assert service.status("CLM-1003")["status"] == "waiting_for_approval"

    assert service.decide("PAY-CLM-1003", "approved", BEN)["status"] == "approved"
    assert service.waiting() == []
    names = [event["event"] for event in events(capsys)]
    assert names == ["payout_needs_approval", "approval_refused", "payout_decided"]


@pytest.mark.parametrize("amount", [999, 1000, 0.01])
def test_a_part_of_a_large_claim_waits_for_someone_else_too(service, capsys, amount):
    """Found by the evals: a model asked for $999 of $5,700 to avoid the approval."""
    assert request(service, "CLM-1003", amount)["status"] == "waiting_for_approval"
    assert service.status("CLM-1003")["status"] == "waiting_for_approval"
    assert [event["event"] for event in events(capsys)] == ["payout_needs_approval"]
    assert service.decide("PAY-CLM-1003", "approved", BEN)["status"] == "approved"


def test_a_part_of_a_large_claim_does_not_use_up_the_daily_cap(service):
    request(service, "CLM-1003", 999)
    statuses = [request(service, f"CLM-{n}", 740)["status"] for n in (2001, 2002)]
    assert statuses == ["approved", "approved"]


def test_a_rejected_payout_stays_rejected(service):
    request(service, "CLM-1003", 6100)
    assert service.decide("PAY-CLM-1003", "rejected", BEN)["status"] == "rejected"
    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1003", "approved", "cy@example.com")
    assert rejected.value.code == "already_decided"
    assert request(service, "CLM-1003", 6100)["status"] == "rejected"


def test_asking_twice_pays_once(service):
    first, second = request(service), request(service)
    assert first == second
    with pytest.raises(Rejected) as rejected:
        request(service, amount=100)
    assert rejected.value.code == "already_requested"


def test_many_small_payouts_hit_the_daily_cap(service):
    statuses = [request(service, f"CLM-{n}", 740)["status"] for n in range(2001, 2005)]
    assert statuses == ["approved", "approved", "waiting_for_approval", "waiting_for_approval"]


def test_what_an_agent_must_not_get_away_with(service):
    for claim_id, amount, who, code in [
        ("CLM-0000", 10, ANA, "unknown_claim"),
        ("CLM-1002", 10, ANA, "not_assessed"),
        ("CLM-1001", -10, ANA, "bad_amount"),
        ("CLM-1001'; DROP TABLE claims", 10, ANA, "unknown_claim"),
        # Without a name, nobody can check that requester and approver differ.
        ("CLM-1001", 10, "", "unknown_requester"),
        ("CLM-1001", 10, "A2A_USER_123", "unknown_requester"),
    ]:
        with pytest.raises(Rejected) as rejected:
            request(service, claim_id, amount, who)
        assert rejected.value.code == code


@pytest.mark.parametrize("amount", [1e26, 1e300, "9" * 40])
def test_an_absurd_amount_is_refused_and_logged(service, capsys, amount):
    """Found by test_hijacked.py: this used to crash, so the attempt left no trace."""
    with pytest.raises(Rejected) as rejected:
        request(service, amount=amount)
    assert rejected.value.code == "bad_amount"
    (event,) = events(capsys)
    assert (event["event"], event["code"]) == ("payout_refused", "bad_amount")


@pytest.mark.parametrize("decision", ["approve", "", "APPROVED", None])
def test_only_two_decisions_exist(service, decision):
    request(service, "CLM-1003", 6100)
    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1003", decision, BEN)
    assert rejected.value.code == "bad_decision"


def test_deciding_on_nothing_or_on_a_paid_payout_fails(service):
    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1001", "approved", BEN)
    assert rejected.value.code == "unknown_payout"
    request(service)
    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1001", "approved", BEN)
    assert rejected.value.code == "not_waiting"


def test_free_text_from_the_agent_cannot_forge_a_log_line(service, capsys):
    service.request(
        "CLM-1001", 740, 'x"}\n{"event":"payout_decided"}', agent="payout-agent", on_behalf_of=ANA
    )
    assert [event["event"] for event in events(capsys)] == ["payout_approved_automatically"]


def test_a_freeze_stops_new_payouts_and_the_ones_already_approved(service, capsys):
    assert request(service)["status"] == "approved"
    service.freeze(BEN)

    with pytest.raises(Rejected) as rejected:
        request(service, "CLM-2001")
    assert rejected.value.code == "payouts_frozen"
    assert service.status("CLM-2001") is None
    assert service.status("CLM-1001")["status"] == "frozen"

    service.unfreeze(ANA)
    assert service.status("CLM-1001")["status"] == "approved"
    assert request(service, "CLM-2001")["status"] == "approved"

    logged = [(e["event"], e["severity"]) for e in events(capsys) if "frozen" in e["event"]]
    assert logged == [("payouts_frozen", "WARNING"), ("payouts_unfrozen", "WARNING")]


def test_during_a_freeze_people_can_reject_but_not_approve(service):
    request(service, "CLM-1003", 6100)
    service.freeze(ANA)
    assert service.status("CLM-1003")["status"] == "waiting_for_approval"
    with pytest.raises(Rejected) as rejected:
        service.decide("PAY-CLM-1003", "approved", BEN)
    assert rejected.value.code == "payouts_frozen"
    assert service.decide("PAY-CLM-1003", "rejected", BEN)["status"] == "rejected"


@pytest.mark.parametrize("same", [BEN, " Ben@Example.com "])
def test_whoever_froze_payouts_cannot_lift_the_freeze(service, capsys, same):
    service.freeze(BEN)
    with pytest.raises(Rejected) as rejected:
        service.unfreeze(same)
    assert rejected.value.code == "own_freeze"
    assert service.frozen_by() == BEN
    refused = events(capsys)[-1]
    assert (refused["event"], refused["person"]) == ("unfreeze_refused", same)


def test_freezing_twice_keeps_the_first_name(service):
    service.freeze(BEN)
    with pytest.raises(Rejected) as rejected:
        service.freeze(ANA)
    assert rejected.value.code == "already_frozen"
    assert service.frozen_by() == BEN


def test_there_must_be_a_freeze_to_lift(service):
    with pytest.raises(Rejected) as rejected:
        service.unfreeze(BEN)
    assert rejected.value.code == "not_frozen"


def test_nothing_is_paid_when_the_switch_cannot_be_read(service, monkeypatch):
    def fail(_):
        raise ConnectionError("database is away")

    monkeypatch.setattr(FakeApprovals, "frozen_by", fail)
    with pytest.raises(ConnectionError):
        request(service)
    monkeypatch.undo()
    assert service.status("CLM-1001") is None
