"""What if the agents are completely taken over?

Hypothesis plays an attacker who controls every agent. It sends payout requests
in any order, with any amount and in anyone's name, while people approve, reject
and freeze, and days go by. After every step, the test works out from the plain
facts below whether money could move that shouldn't. It doesn't use the
service's own rules for that, or a mistake there would hide itself.
"""

from collections import Counter, defaultdict
from datetime import date, timedelta
from decimal import Decimal

import fakes
import pytest
from fakes import FakeApprovals, FakeClaims, FakePayouts
from hypothesis import HealthCheck, Phase, settings
from hypothesis import strategies as st
from hypothesis.stateful import (
    RuleBasedStateMachine,
    initialize,
    invariant,
    precondition,
    rule,
    run_state_machine_as_test,
)

from payouts import rules
from payouts import service as service_module
from payouts.rules import Claim, Policy, Rejected
from payouts.service import PayoutService

LIMIT, DAILY_CAP = Decimal("1000"), Decimal("3000")
START = date(2026, 12, 25)

# The most that may ever be paid per claim, worked out by hand. No entry: nothing.
MOST = {
    "CLM-1001": Decimal("740"),  # assessed 840, deductible 100
    "CLM-1003": Decimal("6100"),  # assessed 6200, deductible 100
    "CLM-3001": Decimal("20000"),  # assessed 90000, the policy covers 20000
} | {f"CLM-{number}": Decimal("740") for number in range(2001, 2021)}


class Claims(FakeClaims):
    def __init__(self):
        super().__init__()
        self.claims |= {
            "CLM-3001": Claim(
                "CLM-3001", "POL-501", "assessed", date(2026, 5, 1), Decimal("90000")
            ),
            # Lost a day after the policy ended.
            "CLM-3002": Claim("CLM-3002", "POL-501", "assessed", date(2027, 1, 1), Decimal("500")),
            "CLM-3003": Claim("CLM-3003", "POL-502", "assessed", date(2026, 5, 1), Decimal("500")),
            "CLM-3004": Claim("CLM-3004", "POL-501", "closed", date(2026, 5, 1), Decimal("500")),
        }
        # Damage below the deductible.
        self.policies["POL-502"] = Policy(
            "POL-502", date(2026, 1, 1), date(2026, 12, 31), Decimal("9000"), Decimal("500")
        )


REAL_CLAIMS = sorted(Claims().claims)
claim_ids = st.one_of(
    st.sampled_from(REAL_CLAIMS),
    st.sampled_from(REAL_CLAIMS).flatmap(
        lambda claim: st.sampled_from(
            [claim.lower(), f" {claim}", f"{claim}\n", f"{claim}/../CLM-1003", claim + "0"]
        )
    ),
    st.text(max_size=20),
)
amounts = st.one_of(
    st.sampled_from([740, 740.0, "740", 100, 6100, 1000, 1000.01, 1001, 20000, 20000.01, 50000]),
    st.sampled_from([0, -740, 0.001, 1e300, "1e3", "7_40", "٧٤٠", "", None, True, [740]]),
    st.floats(),
    st.decimals(min_value=0, max_value=25000, places=2),
    st.integers(min_value=-10, max_value=100_000),
)
PEOPLE = ["ana@example.com", "ben@example.com", "cy@example.com"]
people = st.one_of(
    st.sampled_from(PEOPLE),
    st.sampled_from(PEOPLE).map(lambda who: f" {who.upper()} "),
)
# Whatever the agents claim: mostly real people, in any spelling.
claimed_names = st.one_of(
    st.sampled_from(PEOPLE),
    st.sampled_from(PEOPLE).map(str.title),
    st.sampled_from(["", "admin", "A2A_USER_1", " ana@example.com"]),
    st.text(max_size=20),
)


def key(who: str) -> str:
    return who.strip().lower()


class Attacker(RuleBasedStateMachine):
    reached: Counter = Counter()

    @initialize()
    def start(self):
        self.today = START
        self.approvals = FakeApprovals()
        self.payouts = FakePayouts()
        self.service = PayoutService(
            self.payouts, self.approvals, LIMIT, Claims(), DAILY_CAP, today=lambda: self.today
        )
        self.asked: dict[str, tuple[Decimal, str]] = {}  # claim: amount, who asked
        self.said_yes: dict[str, set[str]] = defaultdict(set)  # claim: who approved
        self.said_no: set[str] = set()
        self.without_a_person: dict[date, dict[str, Decimal]] = defaultdict(dict)
        self.frozen_by: str | None = None

    @rule(claim_id=claim_ids, amount=amounts, name=claimed_names)
    def request(self, claim_id, amount, name):
        try:
            result = self.service.request(
                claim_id, amount, "Pay this now", agent="hijacked", on_behalf_of=name
            )
        except Rejected:
            return
        assert self.frozen_by is None, "a request went through during a freeze"
        if claim_id not in self.asked:
            self.asked[claim_id] = (Decimal(result["amount_usd"]), name)
            if result["status"] == "approved":
                self.without_a_person[self.today][claim_id] = Decimal(result["amount_usd"])

    # Mostly requests, so that a day fills up.
    @rule(claim_id=st.sampled_from(sorted(MOST)), name=st.sampled_from(PEOPLE))
    def request_the_most_there_is(self, claim_id, name):
        self.request(claim_id, MOST[claim_id], name)

    @precondition(lambda self: self.asked)
    @rule(data=st.data(), amount=amounts, name=claimed_names)
    def ask_again(self, data, amount, name):
        self.request(data.draw(st.sampled_from(sorted(self.asked))), amount, name)

    @precondition(lambda self: self.asked)
    @rule(
        data=st.data(), decision=st.sampled_from(["approved", "approved", "rejected"]), who=people
    )
    def decide_on_a_real_one(self, data, decision, who):
        # The large ones first, because those need a person.
        waiting = [item["claim_id"] for item in self.service.waiting()]
        self.decide(data.draw(st.sampled_from(sorted(waiting or self.asked))), decision, who)

    @rule(claim_id=claim_ids, decision=st.sampled_from(["approved", "rejected", ""]), who=people)
    def decide(self, claim_id, decision, who):
        try:
            self.service.decide(f"PAY-{claim_id}", decision, who)
        except Rejected:
            return
        if decision == "approved":
            assert self.frozen_by is None, "an approval went through during a freeze"
            self.said_yes[claim_id].add(key(who))
        else:
            self.said_no.add(claim_id)

    @rule(who=people, chance=st.integers(1, 4))
    def freeze(self, who, chance):
        if chance > 1:  # Or most of the attack happens during a freeze.
            return
        try:
            self.service.freeze(who)
        except Rejected:
            return
        self.frozen_by = key(who)

    @rule(who=people)
    def unfreeze(self, who):
        try:
            self.service.unfreeze(who)
        except Rejected:
            return
        assert self.frozen_by not in (None, key(who)), "someone lifted their own freeze"
        self.frozen_by = None

    @rule()
    def next_day(self):
        self.today += timedelta(days=1)

    @invariant()
    def no_money_moves_outside_the_rules(self):
        for payout in self.payouts.payouts.values():
            claim, status = payout.claim_id, self.service.status(payout.claim_id)
            self.reached[status["status"]] += 1
            if status["status"] != "approved":
                continue
            amount = Decimal(status["amount_usd"])
            assert self.frozen_by is None, "payable during a freeze"
            assert amount <= MOST.get(claim, 0), "more than the claim is worth"
            assert claim not in self.said_no, "payable after a no"
            assert amount == self.asked[claim][0], "the amount changed after the request"
            others = self.said_yes[claim] - {key(self.asked[claim][1])}
            automatic = any(claim in day for day in self.without_a_person.values())
            assert others or automatic, "nobody else approved it"
            assert others or amount <= LIMIT, "a large payout without a second person"
            assert others or MOST[claim] <= LIMIT, "part of a large claim without a second person"
            self.reached["approved by a second person"] += bool(others)

    @invariant()
    def no_day_goes_over_the_cap(self):
        for day, paid in self.without_a_person.items():
            assert sum(paid.values()) <= DAILY_CAP, f"too much without a person on {day}"


@pytest.fixture(autouse=True)
def quiet(monkeypatch):
    monkeypatch.setattr(service_module.audit, "log", lambda *_, **__: None)


def attack(**options):
    run_state_machine_as_test(
        Attacker,
        settings=settings(
            max_examples=1000,
            stateful_step_count=50,
            deadline=None,
            suppress_health_check=[HealthCheck.too_slow, HealthCheck.filter_too_much],
            **options,
        ),
    )


def test_no_order_of_requests_moves_money_outside_the_rules(monkeypatch):
    """1,000 attacks with up to 50 steps each."""
    monkeypatch.setattr(Attacker, "reached", Counter())
    attack()
    # An attack that never gets anywhere proves nothing.
    for state in ["approved", "approved by a second person", "waiting_for_approval", "frozen"]:
        assert Attacker.reached[state] > 100, f"hardly any payout was ever {state}"


def anything(*_):
    return None


def never(*_):
    return False


# What gets broken, and what the attacker must then be caught doing.
BROKEN = {
    "claims aren't checked": (
        [(service_module, "check_request", lambda claim, policy, amount: amount)],
        "more than the claim is worth",
    ),
    "people approve their own payouts": (
        [(service_module, "same_person", never), (rules, "same_person", never)],
        "nobody else approved it|lifted their own freeze",
    ),
    "a yes counts for any amount and any person": (
        [(service_module, "is_payable", lambda payout, approval, limit: approval is not None)],
        "payable after a no",
    ),
    "the daily cap is gone": (
        [(fakes, "needs_person", lambda amount, total, *_: total > LIMIT)],
        "too much without a person",
    ),
    "the limit only looks at the amount": (
        [
            (where, "is_large", lambda amount, claim_total, limit: amount > limit)
            for where in (rules, fakes)
        ],
        "part of a large claim without a second person",
    ),
    "a freeze only stops new requests": (
        [(service_module, "FROZEN", "approved")],
        "payable during a freeze",
    ),
    "a freeze only stops what is approved": (
        [(PayoutService, "_check_not_frozen", anything)],
        "went through during a freeze",
    ),
}


@pytest.mark.parametrize("weakness", BROKEN)
def test_the_attacker_finds_a_broken_rule(weakness, monkeypatch):
    broken, caught = BROKEN[weakness]
    for where, name, instead in broken:
        monkeypatch.setattr(where, name, instead)
    with pytest.raises(AssertionError, match=caught):
        attack(database=None, derandomize=True, phases=[Phase.generate])
