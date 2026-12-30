"""What people see: a page with the payouts that wait, behind Identity-Aware Proxy."""

import html
import logging
from collections.abc import Callable
from urllib.parse import urlsplit

from starlette.applications import Starlette
from starlette.concurrency import run_in_threadpool
from starlette.requests import Request
from starlette.responses import HTMLResponse, JSONResponse, RedirectResponse, Response
from starlette.routing import Route

from .rules import Rejected
from .service import PayoutService

IAP_KEYS = "https://www.gstatic.com/iap/verify/public_key"
SECURITY_HEADERS = {
    "Cache-Control": "no-store",
    "Content-Security-Policy": (
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'"
    ),
    "Referrer-Policy": "same-origin",
    "X-Content-Type-Options": "nosniff",
}
PAGE = """<!doctype html>
<html lang="en">
<meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Payout approvals</title>
<style>
body {{ font: 16px/1.5 system-ui, sans-serif; max-width: 60rem; margin: 2rem auto }}
table {{ border-collapse: collapse; width: 100% }}
th, td {{ text-align: left; padding: .6rem; border-bottom: 1px solid #dadce0 }}
button {{ font: inherit; padding: .3rem .8rem }}
form {{ display: inline }}
[role=alert] {{ background: #fce8e6; padding: .6rem }}
.stop {{ margin-top: 3rem; padding-top: 1rem; border-top: 1px solid #dadce0 }}
</style>
<h1>Payout approvals</h1>
<p>Signed in as {approver}</p>
{notice}{content}
<section class="stop"><h2>Emergency stop</h2>{switch}</section>
</html>"""
FREEZE = (
    "<p>Stops every payout at once, including approved ones that weren't paid yet. "
    "Someone else has to lift it.</p>"
    '<form method="post" action="/freeze">'
    '<button name="action" value="freeze">Freeze all payouts</button></form>'
)
UNFREEZE = (
    '<p role="alert">Payouts are frozen by {who}. You can still reject what waits.</p>'
    '<form method="post" action="/freeze">'
    '<button name="action" value="unfreeze">Lift the freeze</button></form>'
)


def iap_verifier(audience: str) -> Callable[[Request], str | None]:
    """Reads the signed-in person from the token that Identity-Aware Proxy adds.

    The plain email header isn't used, because anyone who gets around the proxy
    could set it.
    """
    from google.auth.transport import requests
    from google.oauth2 import id_token

    transport = requests.Request()

    def verify(request: Request) -> str | None:
        token = request.headers.get("x-goog-iap-jwt-assertion")
        if not token:
            return None
        try:
            claims = id_token.verify_token(token, transport, audience=audience, certs_url=IAP_KEYS)
        except Exception:
            logging.warning("Refused an invalid Identity-Aware Proxy token", exc_info=True)
            return None
        if claims.get("iss") != "https://cloud.google.com/iap":
            return None
        return claims.get("email")

    return verify


def _row(item: dict) -> str:
    payout_id = html.escape(item["payout_id"])
    total = item["claim_total_usd"]
    part = f" of ${html.escape(total)}" if total != item["amount_usd"] else ""
    return (
        f"<tr><td>{payout_id}<td>{html.escape(item['claim_id'])}"
        f"<td>${html.escape(item['amount_usd'])}{part}<td>{html.escape(item['requested_by'])}"
        f'<td><form method="post" action="/decide">'
        f'<input type="hidden" name="payout_id" value="{payout_id}">'
        f'<button name="decision" value="approved">Approve</button> '
        f'<button name="decision" value="rejected">Reject</button></form>'
    )


def create_app(service: PayoutService, signed_in: Callable[[Request], str | None]) -> Starlette:
    def page(approver: str, notice: str = "", status: int = 200) -> Response:
        rows = "".join(_row(item) for item in service.waiting())
        frozen_by = service.frozen_by()
        table = f"<table><tr><th>Payout<th>Claim<th>Amount<th>Asked by<th>Decision{rows}</table>"
        body = PAGE.format(
            approver=html.escape(approver),
            notice=f'<p role="alert">{html.escape(notice)}</p>' if notice else "",
            content=table if rows else "<p>Nothing is waiting.</p>",
            switch=UNFREEZE.format(who=html.escape(frozen_by)) if frozen_by else FREEZE,
        )
        return HTMLResponse(body, status, SECURITY_HEADERS)

    async def show(request: Request) -> Response:
        approver = await run_in_threadpool(signed_in, request)
        if not approver:
            return Response("Sign in first.", 401)
        return await run_in_threadpool(page, approver)

    async def submit(request: Request, act: Callable[[dict, str], object]) -> Response:
        approver = await run_in_threadpool(signed_in, request)
        if not approver:
            return Response("Sign in first.", 401)
        # Another website can't make a signed-in approver's browser decide.
        origin = urlsplit(request.headers.get("origin", "")).netloc
        if origin != request.headers.get("host"):
            return Response("This request came from another website.", 403)
        async with request.form(max_files=0, max_fields=4) as form:
            fields = {name: str(value) for name, value in form.items()}
        try:
            await run_in_threadpool(act, fields, approver)
        except Rejected as rejected:
            return await run_in_threadpool(page, approver, rejected.message, 409)
        return RedirectResponse("/", 303, SECURITY_HEADERS)

    async def decide(request: Request) -> Response:
        return await submit(
            request,
            lambda form, who: service.decide(form.get("payout_id"), form.get("decision"), who),
        )

    async def freeze(request: Request) -> Response:
        def act(form: dict, who: str) -> None:
            actions = {"freeze": service.freeze, "unfreeze": service.unfreeze}
            if form.get("action") not in actions:
                raise Rejected("bad_action", "Choose freeze or unfreeze.")
            actions[form["action"]](who)

        return await submit(request, act)

    async def healthz(_: Request) -> Response:
        return JSONResponse({"status": "ok"})

    return Starlette(
        routes=[
            Route("/", show),
            Route("/decide", decide, methods=["POST"]),
            Route("/freeze", freeze, methods=["POST"]),
            Route("/healthz", healthz),
        ]
    )
