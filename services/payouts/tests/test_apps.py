"""Both apps over HTTP, the way agents and browsers reach them."""

import base64
import json
import os
from datetime import date
from decimal import Decimal
from pathlib import Path

import pytest
from fakes import FakeApprovals, FakeClaims, FakePayouts
from starlette.testclient import TestClient

from payouts import approvals_app, tools_app
from payouts.service import PayoutService

AGENT = "spiffe://agents.global.org-1.system.id.goog/resources/aiplatform/projects/1/x/payout"
MCP_HEADERS = {
    "Accept": "application/json, text/event-stream",
    "MCP-Protocol-Version": "2025-06-18",
}


@pytest.fixture
def service():
    return PayoutService(
        FakePayouts(),
        FakeApprovals(),
        Decimal("1000"),
        FakeClaims(),
        Decimal("10000"),
        today=lambda: date(2026, 12, 25),
    )


@pytest.fixture
def agent(service):
    app = tools_app.create_app(service, ["tools.example"])
    with TestClient(app, base_url="https://tools.example") as client:
        yield client


@pytest.fixture
def browser(service):
    app = approvals_app.create_app(service, lambda request: request.headers.get("test-user"))
    return TestClient(app, base_url="https://approve.example", follow_redirects=False)


def token(**claims):
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).rstrip(b"=").decode()
    return f"Bearer header.{payload}.SIGNATURE_REMOVED_BY_GOOGLE"


def rpc(client, method, params=None, **headers):
    body = {"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}}
    return client.post("/mcp", json=body, headers=MCP_HEADERS | headers)


def call(client, name, arguments, **headers):
    response = rpc(client, "tools/call", {"name": name, "arguments": arguments}, **headers)
    assert response.status_code == 200, response.text
    return response.json()["result"]


def ask(client, claim_id="CLM-1001", amount=740, who="ana@example.com"):
    arguments = {"claim_id": claim_id, "amount_usd": amount, "reason": "Bumper"}
    headers = {"Authorization": token(sub=AGENT), "X-On-Behalf-Of": who}
    result = call(client, "request_payout", arguments, **headers)
    return json.loads(result["content"][0]["text"])


def test_agents_see_exactly_two_tools_and_no_way_to_approve(agent):
    tools = rpc(agent, "tools/list").json()["result"]["tools"]
    hints = {tool["name"]: tool["annotations"]["readOnlyHint"] for tool in tools}
    assert hints == {"request_payout": False, "get_payout_status": True}


def test_the_log_names_the_agent_and_the_employee(agent, capsys):
    assert ask(agent)["status"] == "approved"
    event = json.loads(capsys.readouterr().out.splitlines()[-1])
    assert (event["agent"], event["on_behalf_of"]) == (AGENT, "ana@example.com")


def test_the_agent_gets_a_reason_it_can_repeat(agent):
    answer = ask(agent, amount=50000)
    assert (answer["status"], answer["code"]) == ("refused", "above_assessment")
    assert answer["claim_id"] == "CLM-1001"


def test_the_agent_is_told_what_waiting_means(agent):
    assert "A person has to approve" in ask(agent, "CLM-1003", 6100)["message"]
    status = call(
        agent, "get_payout_status", {"claim_id": "CLM-1003"}, Authorization=token(sub=AGENT)
    )
    assert "A person has to approve" in status["content"][0]["text"]
    assert "message" not in ask(agent)


def test_an_agent_cannot_name_the_employee_itself(agent):
    arguments = {
        "claim_id": "CLM-1001",
        "amount_usd": 10,
        "reason": "x",
        "on_behalf_of": "ceo@example.com",
    }
    result = call(agent, "request_payout", arguments, Authorization=token(sub=AGENT))
    assert result.get("isError") or "unknown_requester" in result["content"][0]["text"]


def test_a_foreign_host_name_is_refused(agent):
    assert rpc(agent, "tools/list", Host="evil.example").status_code == 421


@pytest.mark.parametrize("header", ["", "Bearer", "Bearer x", "Bearer a.!!.c", "Bearer a.e30.c"])
def test_an_unreadable_token_is_just_unknown(header):
    assert tools_app.caller({"authorization": header}) == "unknown"


def test_the_approval_page_needs_a_person(browser):
    assert browser.get("/").status_code == 401
    assert browser.post("/decide", data={}).status_code == 401


def decide(browser, who, decision="approved", origin="https://approve.example"):
    return browser.post(
        "/decide",
        data={"payout_id": "PAY-CLM-1003", "decision": decision},
        headers={"test-user": who, "origin": origin},
    )


def test_the_approver_sees_that_it_is_only_a_part(agent, browser):
    ask(agent, "CLM-1003", 999)
    page = browser.get("/", headers={"test-user": "ben@example.com"}).text
    assert "$999.00 of $6100.00" in page


def test_approving_from_the_page(agent, browser):
    assert ask(agent, "CLM-1003", 6100)["status"] == "waiting_for_approval"
    assert "PAY-CLM-1003" in browser.get("/", headers={"test-user": "ben@example.com"}).text

    own = decide(browser, "ana@example.com")
    assert own.status_code == 409
    assert "Someone else has to decide" in own.text

    assert decide(browser, "ben@example.com", origin="https://evil.example").status_code == 403
    assert decide(browser, "ben@example.com", origin="").status_code == 403
    assert ask(agent, "CLM-1003", 6100)["status"] == "waiting_for_approval"

    assert decide(browser, "ben@example.com").status_code == 303
    assert ask(agent, "CLM-1003", 6100)["status"] == "approved"


def switch(browser, who, action, origin="https://approve.example"):
    return browser.post(
        "/freeze", data={"action": action}, headers={"test-user": who, "origin": origin}
    )


def test_freezing_from_the_page(agent, browser):
    ben, ana = {"test-user": "ben@example.com"}, {"test-user": "ana@example.com"}
    assert "Freeze all payouts" in browser.get("/", headers=ben).text

    assert browser.post("/freeze", data={"action": "freeze"}).status_code == 401
    evil = switch(browser, "ben@example.com", "freeze", origin="https://evil.example")
    assert evil.status_code == 403
    assert switch(browser, "ben@example.com", "FREEZE").status_code == 409
    assert ask(agent, "CLM-1001", 740)["status"] == "approved"

    assert switch(browser, "ben@example.com", "freeze").status_code == 303
    refused = ask(agent, "CLM-2001", 740)
    assert (refused["status"], refused["code"]) == ("refused", "payouts_frozen")
    assert "Payouts are frozen by ben@example.com" in browser.get("/", headers=ana).text

    own = switch(browser, "ben@example.com", "unfreeze")
    assert own.status_code == 409
    assert "Someone else has to lift" in own.text
    assert switch(browser, "ana@example.com", "unfreeze").status_code == 303
    assert ask(agent, "CLM-2001", 740)["status"] == "approved"


def test_names_cannot_inject_markup(agent, browser):
    ask(agent, "CLM-1003", 6100, who="<script>alert(1)</script>@example.com")
    page = browser.get("/", headers={"test-user": "ben@example.com"}).text
    assert "<script>" not in page
    assert "&lt;script&gt;" in page


def test_a_forged_iap_token_is_refused(monkeypatch):
    from google.oauth2 import id_token

    def refuse(*_, **__):
        raise ValueError("Could not verify token signature.")

    monkeypatch.setattr(id_token, "verify_token", refuse)
    verify = approvals_app.iap_verifier("audience")

    class Request:
        headers = {"x-goog-iap-jwt-assertion": "x", "x-goog-authenticated-user-email": "ceo"}

    assert verify(Request) is None


def test_the_registry_knows_the_same_tools_as_the_server(agent):
    """Agent Registry holds a copy of the tool list. An outdated copy breaks the access rules."""
    copy = Path(__file__).resolve().parents[3] / "terraform/modules/gateway/payout-tools.json"
    tools = rpc(agent, "tools/list").json()["result"]["tools"]
    if os.environ.get("UPDATE_TOOL_LIST"):
        copy.write_text(json.dumps({"tools": tools}, indent=2) + "\n")
    assert json.loads(copy.read_text()) == {"tools": tools}
    assert copy.stat().st_size < 10_000
