"""What agents see: two tools over MCP."""

import base64
import json
import logging
from typing import Annotated

from mcp.server.mcpserver import Context, MCPServer
from mcp.server.transport_security import TransportSecuritySettings
from mcp_types import ToolAnnotations
from pydantic import Field
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse

from .rules import Rejected
from .service import PayoutService

ClaimId = Annotated[str, Field(description="Claim number, such as CLM-1001.")]


def caller(headers) -> str:
    """The agent's identity, from the token Cloud Run already checked.

    Cloud Run refuses requests without a valid token and removes the signature
    before it passes the token on, so this only reads who it belongs to.
    """
    token = headers.get("authorization", "").partition(" ")[2]
    try:
        payload = token.split(".")[1]
        claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        return str(claims.get("sub") or claims.get("email") or "unknown")
    except (IndexError, ValueError, AttributeError):
        return "unknown"


def create_app(service: PayoutService, allowed_hosts: list[str]) -> Starlette:
    server = MCPServer(
        "payouts",
        instructions="Requests claim payouts. The server decides whether a person must approve.",
        log_level="WARNING",
    )

    @server.tool(
        title="Request a payout",
        description=(
            "Requests a payout for a claim that an adjuster has assessed. Small amounts are "
            "approved at once. Larger ones wait for a person, and asking again doesn't speed "
            "that up."
        ),
        annotations=ToolAnnotations(
            read_only_hint=False, destructive_hint=False, idempotent_hint=True
        ),
    )
    def request_payout(
        ctx: Context,
        claim_id: ClaimId,
        amount_usd: Annotated[float, Field(description="Amount in US dollars.", gt=0)],
        reason: Annotated[str, Field(description="Why this is paid, in one sentence.")],
    ) -> dict:
        headers = ctx.headers or {}
        try:
            return service.request(
                claim_id,
                amount_usd,
                reason,
                agent=caller(headers),
                on_behalf_of=headers.get("x-on-behalf-of", ""),
            )
        except Rejected as rejected:
            return {"status": "refused", "code": rejected.code, "message": rejected.message}

    @server.tool(
        title="Check a payout",
        description="Shows the payout for a claim and whether it still waits for approval.",
        annotations=ToolAnnotations(read_only_hint=True),
    )
    def get_payout_status(claim_id: ClaimId) -> dict:
        return service.status(claim_id) or {"claim_id": claim_id, "status": "none"}

    @server.custom_route("/healthz", methods=["GET"])
    async def healthz(_: Request) -> JSONResponse:
        return JSONResponse({"status": "ok"})

    logging.getLogger("mcp").setLevel(logging.WARNING)
    return server.streamable_http_app(
        stateless_http=True,
        json_response=True,
        max_request_body_size=64 * 1024,
        transport_security=TransportSecuritySettings(allowed_hosts=allowed_hosts),
    )
