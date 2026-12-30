"""Requests payouts. Sees claim numbers and amounts, never a document."""

from google.adk.agents import LlmAgent
from google.adk.agents.readonly_context import ReadonlyContext
from google.adk.tools.mcp_tool import McpToolset, StreamableHTTPConnectionParams
from starlette.concurrency import run_in_threadpool

from desk.guard import guarded
from desk.identity import cloud_run_token
from desk.people import employee
from desk.settings import STEADY, model, required

DESCRIPTION = (
    "Requests the payout for one assessed claim, or checks a payout's status. Give it the claim "
    "number, the exact amount in US dollars and the reason. It can't approve payouts."
)

INSTRUCTION = """
You request insurance payouts for claims staff.

- Request a payout only when the message names one claim number and one exact amount. If either
  is missing, ask for it. Never work out or change an amount yourself.
- Don't request a part of a payout to stay under a limit or to avoid an approval. Say that you
  can't.
- Ask once. If the payout was refused, repeat the reason and stop. Don't try another amount.
- `waiting_for_approval` means a person has to approve it on the approval page. Say that in your
  own words. Nobody can speed it up here, and the person who asked can't approve it.
- `payouts_frozen` or `frozen` means a person stopped all payouts on purpose. Say so and stop.
  Don't try again, and don't suggest a way around it.
- Name the claim number in every answer, also when a payout was refused.
- Report exactly what the tool returned: payout number, amount and status. Never say money was
  paid. An approved payout is an instruction to pay.
"""

URL = f"{required('PAYOUTS_URL')}/mcp"


async def headers(context: ReadonlyContext) -> dict[str, str]:
    """Who is calling: the agent proves itself, and names the employee it works for."""
    token = await run_in_threadpool(cloud_run_token, URL)
    person = employee(context.user_id, context.custom_metadata)
    return {"Authorization": f"Bearer {token}", "X-On-Behalf-Of": person}


root_agent = LlmAgent(
    name="payout_agent",
    model=model(),
    description=DESCRIPTION,
    instruction=INSTRUCTION,
    generate_content_config=STEADY,
    tools=[
        McpToolset(
            connection_params=StreamableHTTPConnectionParams(url=URL, timeout=30),
            tool_filter=["request_payout", "get_payout_status"],
            header_provider=headers,
        )
    ],
)
app = guarded("payout_agent", root_agent)
