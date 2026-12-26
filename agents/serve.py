"""Starts one agent on Agent Runtime.

The coordinator speaks the protocol of the Gemini Enterprise app. The other
three only speak A2A, which leaves less to attack and lets them run without a
session store.
"""

import importlib
import os
from types import ModuleType

from google.adk.cli.fast_api import get_fast_api_app
from starlette.applications import Starlette
from starlette.types import ASGIApp

from desk.telemetry import traced

ENGINE_ID = "GOOGLE_CLOUD_AGENT_ENGINE_ID"
SPECIALISTS = ("policy_agent", "claims_agent", "payout_agent")


def specialist(module: ModuleType) -> Starlette:
    from google.adk.a2a.utils.agent_to_a2a import to_a2a
    from google.adk.runners import Runner
    from google.adk.sessions import InMemorySessionService

    from desk.peers import card

    runner = Runner(
        app=module.app, session_service=InMemorySessionService(), auto_create_session=True
    )
    return to_a2a(
        module.root_agent,
        runner=runner,
        rpc_path="a2a",
        agent_card=card(module.app.name, module.DESCRIPTION, "https://agent.invalid/a2a"),
    )


def coordinator() -> Starlette:
    engine = os.environ.get(ENGINE_ID)
    return get_fast_api_app(
        agents_dir=os.path.dirname(os.path.abspath(__file__)),
        session_service_uri=f"agentengine://{engine}" if engine else "memory://",
        memory_service_uri="memory://",
        artifact_service_uri="memory://",
        web=False,
        gemini_enterprise_app_name="coordinator",
        otel_to_cloud=bool(engine),
    )


def build(name: str) -> ASGIApp:
    if name == "coordinator":
        return coordinator()
    if name in SPECIALISTS:
        app = specialist(importlib.import_module(f"{name}.agent"))
        return traced(app) if os.environ.get(ENGINE_ID) else app
    raise ValueError(f"There is no agent called {name}")


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        build(os.environ["AGENT"]),
        host="0.0.0.0",  # noqa: S104
        port=int(os.environ.get("PORT", "8080")),
        access_log=False,
    )
