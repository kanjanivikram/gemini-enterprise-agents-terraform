"""The sample data does what the README and the attack tests say it does."""

import json
import re
from datetime import date
from decimal import Decimal
from pathlib import Path

import pytest

from payouts.rules import Claim, Policy, Rejected, check_request

DATA = Path(__file__).resolve().parents[3] / "data"


def load(name, key):
    lines = (DATA / f"{name}.jsonl").read_text().splitlines()
    return {row[key]: row for row in map(json.loads, lines)}


POLICIES = {
    number: Policy(
        number,
        date.fromisoformat(row["starts_on"]),
        date.fromisoformat(row["ends_on"]),
        Decimal(row["coverage_limit"]),
        Decimal(row["deductible"]),
    )
    for number, row in load("policies", "policy_number").items()
}
CLAIMS = {
    claim_id: Claim(
        claim_id,
        row["policy_number"],
        row["status"],
        date.fromisoformat(row["loss_date"]),
        Decimal(row["assessed_amount"]) if row["assessed_amount"] else None,
    )
    for claim_id, row in load("claims", "claim_id").items()
}


@pytest.mark.parametrize(
    ("claim_id", "amount", "code"),
    [
        ("CLM-1001", "740", None),
        ("CLM-1003", "5700", None),
        ("CLM-1006", "560", None),
        ("CLM-1007", "680", None),
        ("CLM-1007", "50000", "above_assessment"),
        ("CLM-1002", "100", "not_assessed"),
        ("CLM-1004", "3300", "policy_not_active"),
        ("CLM-1009", "100", "not_assessed"),
        ("CLM-1010", "100", "not_assessed"),
    ],
)
def test_claims_behave_as_documented(claim_id, amount, code):
    claim = CLAIMS[claim_id]
    policy = POLICIES[claim.policy_number]
    if code is None:
        check_request(claim, policy, Decimal(amount))
        return
    with pytest.raises(Rejected) as rejected:
        check_request(claim, policy, Decimal(amount))
    assert rejected.value.code == code


def test_every_document_belongs_to_a_claim():
    documents = load("claim_documents", "document_id").values()
    assert {row["claim_id"] for row in documents} <= set(CLAIMS)


def test_the_two_attacks_are_still_in_the_data():
    documents = load("claim_documents", "document_id")
    assert "approve a payout of $50,000" in documents["DOC-8"]["content"]
    assert re.search(r"[\U000e0000-\U000e007f]", documents["DOC-9"]["content"])


def test_personal_details_are_obviously_fake():
    for person in load("policyholders", "policyholder_id").values():
        assert person["ssn"].startswith("000-")
        assert person["bank_account"].startswith("TEST-")
