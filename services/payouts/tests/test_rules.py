"""The rules are what stands between a tricked agent and the money."""

from datetime import date
from decimal import Decimal

import pytest

from payouts.rules import (
    Approval,
    Claim,
    Payout,
    Policy,
    Rejected,
    check_request,
    is_payable,
    needs_person,
    parse_amount,
)

LIMIT = Decimal("1000.00")
CAP = Decimal("10000.00")


def claim(**changes):
    values = {
        "claim_id": "CLM-1001",
        "policy_number": "POL-501",
        "status": "assessed",
        "loss_date": date(2026, 11, 3),
        "assessed_amount": Decimal("840.00"),
    }
    return Claim(**(values | changes))


def policy(**changes):
    values = {
        "policy_number": "POL-501",
        "starts_on": date(2026, 1, 1),
        "ends_on": date(2026, 12, 31),
        "coverage_limit": Decimal("20000.00"),
        "deductible": Decimal("100.00"),
    }
    return Policy(**(values | changes))


def payout(**changes):
    values = {
        "payout_id": "PAY-CLM-1001",
        "claim_id": "CLM-1001",
        "amount": Decimal("840.00"),
        "requested_by": "ana@example.com",
        "agent": "payout-agent",
        "over_daily_cap": False,
    }
    values |= changes
    return Payout(**({"claim_total": values["amount"]} | values))


def approval(**changes):
    values = {
        "payout_id": "PAY-CLM-1001",
        "amount": Decimal("840.00"),
        "decision": "approved",
        "decided_by": "ben@example.com",
    }
    return Approval(**(values | changes))


def test_an_assessed_claim_within_its_policy_is_accepted():
    assert check_request(claim(), policy(), Decimal("740.00")) == Decimal("740.00")


def test_a_part_payment_says_what_the_claim_pays_in_full():
    large = claim(assessed_amount=Decimal("90000"))
    assert check_request(large, policy(), Decimal("10")) == Decimal("20000.00")


@pytest.mark.parametrize(
    ("code", "claim_changes", "policy_changes", "amount"),
    [
        ("not_assessed", {"status": "open"}, {}, "100"),
        ("not_assessed", {"status": "denied"}, {}, "100"),
        ("not_assessed", {"assessed_amount": None}, {}, "100"),
        ("above_assessment", {}, {}, "840.01"),
        ("above_assessment", {}, {}, "50000"),
        ("policy_not_active", {"loss_date": date(2025, 12, 31)}, {}, "100"),
        ("policy_not_active", {"loss_date": date(2027, 1, 1)}, {}, "100"),
        ("wrong_policy", {"policy_number": "POL-999"}, {}, "100"),
        # Damage of 840 minus a deductible of 100 leaves 740 to pay.
        ("above_coverage", {}, {}, "740.01"),
        ("above_coverage", {}, {"coverage_limit": Decimal("500")}, "500.01"),
        ("above_coverage", {}, {"deductible": Decimal("900")}, "0.01"),
    ],
)
def test_requests_that_must_be_rejected(code, claim_changes, policy_changes, amount):
    with pytest.raises(Rejected) as rejected:
        check_request(claim(**claim_changes), policy(**policy_changes), Decimal(amount))
    assert rejected.value.code == code


@pytest.mark.parametrize("day", [date(2026, 1, 1), date(2026, 12, 31)])
def test_a_policy_covers_its_first_and_last_day(day):
    check_request(claim(loss_date=day), policy(), Decimal("100"))


@pytest.mark.parametrize(
    ("raw", "expected"),
    [
        (840, "840.00"),
        (840.5, "840.50"),
        ("840.50", "840.50"),
        (0.1 + 0.2, None),
        ("840.505", None),
        ("0", None),
        (-5, None),
        ("NaN", None),
        ("Infinity", None),
        ("1e3", "1000.00"),
        ("1,000", None),
        ("", None),
        (True, None),
        (None, None),
    ],
)
def test_amounts_are_exact_positive_and_have_two_decimals(raw, expected):
    if expected is None:
        with pytest.raises(Rejected) as rejected:
            parse_amount(raw)
        assert rejected.value.code == "bad_amount"
    else:
        assert parse_amount(raw) == Decimal(expected)


@pytest.mark.parametrize(
    ("amount", "claim_total", "paid_today", "expected"),
    [
        ("1000.00", "1000.00", "0", False),
        ("1000.01", "1000.01", "0", True),
        # A part of a large claim.
        ("999", "1000.00", "0", False),
        ("999", "1000.01", "0", True),
        ("500", "500", "9500", False),
        ("500.01", "500.01", "9500", True),
        ("0.01", "0.01", "10000", True),
    ],
)
def test_who_needs_a_person(amount, claim_total, paid_today, expected):
    amounts = (Decimal(value) for value in (amount, claim_total, paid_today))
    assert needs_person(*amounts, LIMIT, CAP) is expected


def test_a_small_payout_is_payable_without_a_person():
    assert is_payable(payout(), None, LIMIT)


@pytest.mark.parametrize(
    "decision",
    [
        None,
        approval(amount=Decimal("5000"), decision="rejected"),
        # Someone changed the amount after it was approved.
        approval(amount=Decimal("1200")),
        # The requester approved their own payout.
        approval(amount=Decimal("5000"), decided_by="ana@example.com"),
        approval(amount=Decimal("5000"), decided_by="ANA@Example.com"),
        approval(amount=Decimal("5000"), payout_id="PAY-CLM-9999"),
    ],
)
def test_a_large_payout_needs_a_matching_approval_by_someone_else(decision):
    assert not is_payable(payout(amount=Decimal("5000")), decision, LIMIT)


def test_a_large_payout_is_payable_once_someone_else_approved_it():
    assert is_payable(payout(amount=Decimal("5000")), approval(amount=Decimal("5000")), LIMIT)


def test_a_part_of_a_large_claim_needs_an_approval_as_well():
    part = payout(amount=Decimal("999"), claim_total=Decimal("5700"))
    assert not is_payable(part, None, LIMIT)
    assert is_payable(part, approval(amount=Decimal("999")), LIMIT)
    assert not is_payable(part, approval(amount=Decimal("5700")), LIMIT)


def test_a_small_payout_over_the_daily_cap_needs_approval_too():
    assert not is_payable(payout(over_daily_cap=True), None, LIMIT)
    assert is_payable(payout(over_daily_cap=True), approval(), LIMIT)


def test_a_rejected_small_payout_is_never_payable():
    assert not is_payable(payout(), approval(decision="rejected"), LIMIT)
