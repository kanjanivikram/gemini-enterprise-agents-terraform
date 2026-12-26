"""Calls to the other agents, over the A2A protocol."""

from typing import Any

import httpx
from a2a.client import ClientConfig, ClientFactory
from a2a.types import AgentCapabilities, AgentCard, AgentInterface
from google.adk.agents.invocation_context import InvocationContext
from google.adk.agents.remote_a2a_agent import RemoteA2aAgent
from google.adk.tools import AgentTool

from .identity import GoogleToken
from .people import KEY, employee

TIMEOUT = 120


def address(engine: str) -> str:
    """The web address of an agent, from projects/P/locations/L/reasoningEngines/ID."""
    location = engine.split("/")[3]
    host = f"{location}-aiplatform.googleapis.com"
    return f"https://{host}/reasoningEngines/v1/{engine}/api/a2a"


def card(name: str, description: str, url: str) -> AgentCard:
    return AgentCard(
        name=name,
        description=description,
        version="1.0.0",
        supported_interfaces=[
            AgentInterface(url=url, protocol_binding="JSONRPC", protocol_version="1.0")
        ],
        capabilities=AgentCapabilities(streaming=False),
        default_input_modes=["text/plain"],
        default_output_modes=["text/plain"],
    )


def _who(context: InvocationContext, _message: Any) -> dict[str, str]:
    metadata = context.run_config.custom_metadata if context.run_config else None
    return {KEY: employee(context.user_id, metadata or {})}


def ask(
    name: str, description: str, url: str, client: httpx.AsyncClient | None = None
) -> AgentTool:
    """Another agent, as a tool. The answer comes back as text, and the caller stays in charge."""
    client = client or httpx.AsyncClient(auth=GoogleToken(), timeout=TIMEOUT)
    return AgentTool(
        RemoteA2aAgent(
            name=name,
            description=description,
            agent_card=card(name, description, url),
            timeout=TIMEOUT,
            a2a_client_factory=ClientFactory(ClientConfig(httpx_client=client, streaming=False)),
            a2a_request_meta_provider=_who,
        )
    )
