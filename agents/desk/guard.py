"""Plugins that every agent runs with. An agent can't be built without them."""

import asyncio
import json
import sys
from typing import Any

from google.adk.agents import BaseAgent
from google.adk.apps import App
from google.adk.integrations.model_armor import ModelArmorConfig, ModelArmorPlugin
from google.adk.plugins.base_plugin import BasePlugin
from google.adk.tools import BaseTool, ToolContext

from .people import employee
from .settings import required

BLOCKED = "A security check stopped this message."
TOOL_BLOCKED = "A security check stopped this content. Don't guess what it said."
# Numbers, names and dates. They're still part of the check of the whole result.
SHORT = 40


class AuditPlugin(BasePlugin):
    """Logs which agent used which tool for whom. Arguments stay out of the log."""

    def __init__(self):
        super().__init__("audit")

    async def before_tool_callback(
        self, *, tool: BaseTool, tool_args: dict[str, Any], tool_context: ToolContext
    ) -> None:
        entry = {
            "severity": "INFO",
            "message": f"{tool_context.agent_name} used {tool.name}",
            "event": "tool_used",
            "agent": tool_context.agent_name,
            "tool": tool.name,
            "on_behalf_of": employee(tool_context.user_id, tool_context.custom_metadata),
        }
        print(json.dumps(entry), file=sys.stdout, flush=True)


class Screening(ModelArmorPlugin):
    """Model Armor for prompts, answers and tool results, with a closer look at tool results.

    ADK screens a tool result as one piece of JSON. Model Armor finds the note in the sample
    invoice when it reads the invoice, and misses it when it reads that JSON. So every text in
    the result is screened on its own first, and only the bad ones are taken out.
    """

    async def after_tool_callback(self, *, result: Any, **call: Any) -> dict[str, Any] | None:
        check = super().after_tool_callback

        async def clean(value: Any) -> Any:
            if isinstance(value, dict):
                return dict(
                    zip(value, await asyncio.gather(*map(clean, value.values())), strict=True)
                )
            if isinstance(value, list):
                return await asyncio.gather(*map(clean, value))
            if isinstance(value, str) and len(value) > SHORT and await check(result=value, **call):
                return TOOL_BLOCKED
            return value

        cleaned = await clean(result)
        return await check(result=cleaned, **call) or (cleaned if cleaned != result else None)


def screening() -> ModelArmorPlugin:
    """If the check can't run, nothing passes."""
    return Screening(
        config=ModelArmorConfig(
            prompt_template_name=required("PROMPT_TEMPLATE"),
            response_template_name=required("ANSWER_TEMPLATE"),
            tool_output_template_name=required("PROMPT_TEMPLATE"),
            input_blocked_message=BLOCKED,
            output_blocked_message=BLOCKED,
            tool_output_blocked_message=TOOL_BLOCKED,
            block_on_screening_failure=True,
        )
    )


def guarded(name: str, agent: BaseAgent) -> App:
    return App(name=name, root_agent=agent, plugins=[AuditPlugin(), screening()])
