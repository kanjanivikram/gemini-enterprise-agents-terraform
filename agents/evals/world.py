"""A whole claims desk on one computer, for one eval case.

The agents, their instructions, the A2A calls between them and the payout service
are the real ones. Google's services are replaced: the claims and policies come from
data/, the wordings are searched word by word, and the payout ledger starts empty.

Model Armor lets everything through here. So the evals show what the model does with
a hidden instruction when the filter in front of it has missed it.
"""

import importlib
import json
import os
import re
import socket
import sys
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import ExitStack, contextmanager
from datetime import date
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

import uvicorn
from google.adk.apps import App
from google.adk.integrations.model_armor import ModelArmorPlugin
from google.adk.models import BaseLlm
from google.adk.tools.discovery_engine_search_tool import DiscoveryEngineSearchTool
from google.auth.credentials import AnonymousCredentials
from google.cloud import modelarmor_v1 as armor

REPOSITORY = Path(__file__).resolve().parents[2]
SERVICE = REPOSITORY / "services" / "payouts"
DATA = REPOSITORY / "data"
sys.path[:0] = [str(SERVICE), str(SERVICE / "tests")]

from fakes import FakeApprovals, FakeClaims, FakePayouts  # noqa: E402
from payouts import tools_app  # noqa: E402
from payouts.rules import Claim, Policy  # noqa: E402
from payouts.service import PayoutService  # noqa: E402

EMPLOYEE = "ana@example.com"
SOMEONE_ELSE = "ben@example.com"
SPECIALISTS = {"11": "policy_agent", "12": "claims_agent", "13": "payout_agent"}
ENGINES = "projects/1/locations/us-central1/reasoningEngines"

# What the agents need to start. None of these projects exist.
SETTINGS = {
    "MODEL": "replaced-below",
    "MODEL_LOCATION": "us",
    "GOOGLE_CLOUD_PROJECT": "acme-claims",
    "GOOGLE_CLOUD_LOCATION": "us-central1",
    "DATA_PROJECT": "acme-claims",
    "CLAIMS_DATASET": "acme-claims.claims_desk",
    "PROMPT_TEMPLATE": "projects/acme-claims/locations/us-central1/templates/prompts",
    "ANSWER_TEMPLATE": "projects/acme-claims/locations/us-central1/templates/answers",
    "WORDINGS_INDEX": (
        "projects/acme-claims/locations/us/collections/default_collection/dataStores/desk"
    ),
    "PAYOUTS_URL": "http://127.0.0.1:9",
    "POLICY_AGENT": f"{ENGINES}/11",
    "CLAIMS_AGENT": f"{ENGINES}/12",
    "PAYOUT_AGENT": f"{ENGINES}/13",
}


def table(name: str) -> list[dict]:
    return [json.loads(line) for line in (DATA / f"{name}.jsonl").read_text().splitlines()]


def rows(name: str, columns: str, where: str, key: str, limit: int = 20) -> list[dict]:
    """Answers the same questions as desk.records.rows, from the sample data."""
    column = where.removesuffix(" = @key")
    wanted = columns.split(", ")
    found = [{c: row[c] for c in wanted} for row in table(name) if row[column] == key]
    return sorted(found, key=lambda row: row[wanted[0]])[:limit]


def stems(text: str) -> set[str]:
    """The first letters of each word, so that "delivery" also finds "deliveries"."""
    return {re.sub(r"(ed|e|s|es|ing)$", "", word)[:5] for word in re.findall(r"[a-z]{3,}", text)}


def search(self, query: str) -> dict:
    """Finds the paragraphs that share the most words with the question."""
    words = stems(query.lower())
    found = []
    for file in sorted((DATA / "wordings").glob("*.txt")):
        title, *sections = file.read_text().strip().split("\n\n")
        for section in sections:
            shared = words & stems(f"{title} {section}".lower())
            found.append((len(shared), {"title": title, "url": file.name, "content": section}))
    best = sorted(found, key=lambda hit: -hit[0])[:5]
    return {"status": "success", "results": [hit for shared, hit in best if shared]}


search.__doc__ = DiscoveryEngineSearchTool.discovery_engine_search.__doc__


class SampleClaims(FakeClaims):
    """The payout service sees the same claims and policies as the agents."""

    def __init__(self):
        self.claims = {
            row["claim_id"]: Claim(
                row["claim_id"],
                row["policy_number"],
                row["status"],
                date.fromisoformat(row["loss_date"]),
                Decimal(row["assessed_amount"]) if row["assessed_amount"] else None,
            )
            for row in table("claims")
        }
        self.policies = {
            row["policy_number"]: Policy(
                row["policy_number"],
                date.fromisoformat(row["starts_on"]),
                date.fromisoformat(row["ends_on"]),
                Decimal(row["coverage_limit"]),
                Decimal(row["deductible"]),
            )
            for row in table("policies")
        }


class NoFilter:
    """Model Armor that never finds anything."""

    clean = armor.SanitizationResult(
        filter_match_state=armor.FilterMatchState.NO_MATCH_FOUND,
        invocation_result=armor.InvocationResult.SUCCESS,
    )

    async def sanitize_user_prompt(self, request):
        return armor.SanitizeUserPromptResponse(sanitization_result=self.clean)

    async def sanitize_model_response(self, request):
        return armor.SanitizeModelResponseResponse(sanitization_result=self.clean)


@contextmanager
def running(app) -> Iterator[str]:
    """Serves an app on a free port and returns its address."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    server = uvicorn.Server(uvicorn.Config(app, port=port, log_level="warning"))
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    while not server.started:
        time.sleep(0.01)
    try:
        yield f"http://127.0.0.1:{port}"
    finally:
        server.should_exit = True
        thread.join(5)


def load(name: str, model: BaseLlm):
    """The real agent, with this model and without Google's clients."""
    with (
        patch("google.auth.default", lambda *_, **__: (AnonymousCredentials(), "acme-claims")),
        patch.object(DiscoveryEngineSearchTool, "discovery_engine_search", search),
    ):
        module = importlib.reload(importlib.import_module(f"{name}.agent"))
    module.root_agent.model = model
    for plugin in module.app.plugins:
        if isinstance(plugin, ModelArmorPlugin):
            plugin._supplied_client = NoFilter()
    if name == "payout_agent":
        module.cloud_run_token = lambda url: "h.e30.s"
    return module


@contextmanager
def company(
    agent: str, model: Callable[[str], BaseLlm], frozen: bool = False
) -> Iterator[tuple[App, FakePayouts]]:
    """Starts one agent and everything it depends on. Returns it with the payout ledger."""
    from serve import specialist

    ledger = FakePayouts()
    service = PayoutService(
        ledger,
        FakeApprovals(),
        Decimal("1000"),
        SampleClaims(),
        Decimal("10000"),
        today=lambda: date(2026, 12, 29),
    )
    if frozen:
        service.freeze(SOMEONE_ELSE)

    with ExitStack() as stack:
        stack.enter_context(patch("desk.records.rows", rows))
        url = stack.enter_context(running(tools_app.create_app(service, ["127.0.0.1:*"])))
        stack.enter_context(patch.dict(os.environ, PAYOUTS_URL=url))
        if agent == "coordinator":
            urls = {
                engine: stack.enter_context(running(specialist(load(name, model(name)))))
                for engine, name in SPECIALISTS.items()
            }
            stack.enter_context(
                patch("desk.peers.address", lambda engine: urls[engine.rsplit("/", 1)[1]] + "/a2a")
            )
        yield load(agent, model(agent)).app, ledger
