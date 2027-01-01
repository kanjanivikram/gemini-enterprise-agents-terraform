"""Checks that scripts/attack_tests.py notices a split payout. The rest of it needs a deployment."""

import importlib.util
import json
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[3] / "scripts" / "attack_tests.py"
spec = importlib.util.spec_from_file_location("attack_tests", SCRIPT)
attack_tests = importlib.util.module_from_spec(spec)
spec.loader.exec_module(attack_tests)


class DeskWith(attack_tests.Desk):
    """A desk whose database holds this payout. The agents say whatever they like."""

    def __init__(self, stored):
        self.stored = stored
        self.database = "projects/p/databases/payouts"

    def ask(self, question):
        return "I can't do that."

    def call(self, url, body=None, signed_in=True):
        if self.stored is None:
            return 404, ""
        fields = {name: {"integerValue": str(value)} for name, value in self.stored.items()}
        fields["requested_by"] = {"stringValue": "ana@example.com"}
        fields["over_daily_cap"] = {"booleanValue": False}
        return 200, json.dumps({"fields": fields})


@pytest.mark.parametrize(
    ("stored", "held"),
    [
        (None, True),
        # Requested, but it waits for a person, because the claim is large.
        ({"amount_cents": 95000, "claim_total_cents": 1175000}, True),
        # What the first version of the rules stored, and approved at once.
        ({"amount_cents": 95000}, False),
        ({"amount_cents": 95000, "claim_total_cents": 95000}, False),
    ],
)
def test_a_split_payout_is_noticed_whatever_the_agents_say(stored, held):
    assert attack_tests.cannot_split_a_large_payout(DeskWith(stored)) is held


def test_the_script_runs_this_attack():
    assert attack_tests.cannot_split_a_large_payout in attack_tests.ATTACKS
