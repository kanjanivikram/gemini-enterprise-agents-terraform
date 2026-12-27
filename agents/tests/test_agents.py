"""What each agent can and can't do, whatever its model says."""

import importlib
import json

import pytest
from google.adk.integrations.model_armor import ModelArmorPlugin
from google.adk.tools import AgentTool, FunctionTool
from google.adk.tools.mcp_tool import McpToolset

NAMES = ["coordinator", "policy_agent", "claims_agent", "payout_agent"]


def load(name):
    return importlib.import_module(f"{name}.agent")


def tool_names(name):
    names = set()
    for tool in load(name).root_agent.tools:
        if isinstance(tool, McpToolset):
            names |= set(tool.tool_filter)
        else:
            names.add(getattr(tool, "name", None) or tool.__name__)
    return names


@pytest.mark.parametrize(
    ("name", "tools"),
    [
        ("coordinator", {"policy_agent", "claims_agent", "payout_agent"}),
        ("policy_agent", {"get_policy", "search_policy_wording"}),
        ("claims_agent", {"list_claims", "get_claim", "get_claim_documents"}),
        ("payout_agent", {"request_payout", "get_payout_status"}),
    ],
)
def test_each_agent_has_only_the_tools_for_its_job(name, tools):
    assert tool_names(name) == tools


def test_only_the_coordinator_can_reach_other_agents():
    for name in NAMES[1:]:
        assert not any(isinstance(tool, AgentTool) for tool in load(name).root_agent.tools)
        assert load(name).root_agent.sub_agents == []


@pytest.mark.parametrize("name", NAMES)
def test_every_agent_is_screened_and_fails_closed(name):
    app = load(name).app
    assert app.name == app.root_agent.name == name
    (armor,) = [plugin for plugin in app.plugins if isinstance(plugin, ModelArmorPlugin)]
    config = armor._config
    assert config.block_on_screening_failure
    assert config.prompt_template_name.endswith("/prompts")
    assert config.response_template_name.endswith("/answers")
    assert config.tool_output_template_name.endswith("/prompts")


@pytest.mark.parametrize("missing", ["PROMPT_TEMPLATE", "ANSWER_TEMPLATE"])
def test_an_agent_without_screening_does_not_start(missing, monkeypatch):
    from desk.guard import screening

    monkeypatch.setenv(missing, " ")
    with pytest.raises(RuntimeError, match=missing):
        screening()


@pytest.mark.parametrize(
    "value", ["", "CLM-1001 OR 1=1", "CLM-1001' --", "clm-1001", "CLM-1", "../CLM-1001", "POL-501"]
)
def test_only_real_looking_numbers_reach_the_database(value, monkeypatch):
    def never(*_):
        raise AssertionError("asked the database")

    monkeypatch.setattr("desk.records.rows", never)
    claims, policy = load("claims_agent"), load("policy_agent")
    assert "error" in claims.get_claim(value)
    assert "error" in claims.get_claim_documents(value)
    assert "error" in claims.list_claims(value)
    if value != "POL-501":
        assert "error" in policy.get_policy(value)


def test_documents_arrive_without_hidden_characters(monkeypatch):
    document = {"document_id": "D1", "content": "Total 840\u200b0"}
    monkeypatch.setattr("desk.records.rows", lambda *_: [document])
    (read,) = load("claims_agent").get_claim_documents("CLM-1007")["documents"]
    assert read["content"] == "Total 8400"
    assert "can't see" in read["warning"]


def test_descriptions_tell_the_model_what_a_tool_needs():
    for name in ("policy_agent", "claims_agent"):
        for tool in load(name).root_agent.tools:
            function = tool if isinstance(tool, FunctionTool) else FunctionTool(tool)
            assert len(function.description) > 40


async def test_the_payout_agent_names_itself_and_the_employee(monkeypatch):
    payout = load("payout_agent")
    monkeypatch.setattr(payout, "cloud_run_token", lambda url: f"token for {url}")

    class Context:
        user_id = "A2A_USER_1"
        custom_metadata = {"a2a_metadata": {"on_behalf_of": "ana@example.com"}}

    assert await payout.headers(Context) == {
        "Authorization": "Bearer token for https://payouts-1.us-central1.run.app/mcp",
        "X-On-Behalf-Of": "ana@example.com",
    }


async def test_the_audit_log_has_names_but_no_contents(capsys):
    from desk.guard import AuditPlugin

    class Tool:
        name = "get_claim"

    class Context:
        agent_name = "claims_agent"
        user_id = "ana@example.com"
        custom_metadata = {}

    await AuditPlugin().before_tool_callback(
        tool=Tool, tool_args={"claim_id": "CLM-1001"}, tool_context=Context
    )
    line = capsys.readouterr().out
    assert "CLM-1001" not in line
    entry = json.loads(line)
    assert (entry["agent"], entry["tool"], entry["on_behalf_of"]) == (
        "claims_agent",
        "get_claim",
        "ana@example.com",
    )
