"""What happens when the database is too busy. Found by test_stores.py."""

from functools import partial

import pytest
from google.api_core.exceptions import Aborted, AlreadyExists

from payouts import stores
from payouts.rules import Rejected


class Client:
    def transaction(self, max_attempts):
        return None


def gave_up():
    error = ValueError("Failed to commit transaction in 10 attempts.")
    error.__cause__ = Aborted("Transaction lock timeout.")
    return error


def run_into(error, monkeypatch):
    def fail(_):
        raise error

    monkeypatch.setattr(stores.firestore, "transactional", lambda _: fail)
    return stores._in_transaction(Client(), lambda _: None)


@pytest.mark.parametrize("error", [Aborted("Transaction lock timeout."), gave_up()])
def test_a_busy_database_is_a_refusal_not_a_crash(error, monkeypatch):
    with pytest.raises(Rejected) as rejected:
        run_into(error, monkeypatch)
    assert rejected.value.code == "too_busy"


class Document:
    def __init__(self, *errors):
        self.errors = list(errors)

    def create(self, data):
        if self.errors:
            raise self.errors.pop(0)


def test_a_freeze_does_not_give_up_at_the_first_collision():
    busy = Aborted("Transaction lock timeout.")
    assert stores._create(Document(busy, busy), {}) is True
    assert stores._create(Document(busy, AlreadyExists("freeze")), {}) is False


def test_a_freeze_that_never_gets_through_says_so(monkeypatch):
    impatient = partial(stores.Retry, timeout=0)
    monkeypatch.setattr(
        stores, "Retry", lambda predicate, **options: impatient(predicate, initial=0.1, maximum=2)
    )
    with pytest.raises(Rejected) as rejected:
        stores._create(Document(*[Aborted("Transaction lock timeout.")] * 50), {})
    assert rejected.value.code == "too_busy"


def test_a_bug_is_not_mistaken_for_a_busy_database(monkeypatch):
    with pytest.raises(ValueError, match="something else"):
        run_into(ValueError("something else"), monkeypatch)
