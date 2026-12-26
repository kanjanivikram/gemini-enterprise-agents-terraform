"""How an agent proves who it is. No keys: Google issues short-lived tokens for its identity."""

from collections.abc import AsyncGenerator
from urllib.parse import urlsplit

import google.auth
import httpx
from google.auth.transport.requests import Request
from google.oauth2 import id_token
from starlette.concurrency import run_in_threadpool

SCOPE = "https://www.googleapis.com/auth/cloud-platform"


class GoogleToken(httpx.Auth):
    """Adds the agent's access token to calls to Google, and to nothing else."""

    def __init__(self):
        self._credentials = None

    def _token(self) -> str:
        if self._credentials is None:
            self._credentials, _ = google.auth.default(scopes=[SCOPE])
        if not self._credentials.valid:
            self._credentials.refresh(Request())
        return self._credentials.token

    async def async_auth_flow(
        self, request: httpx.Request
    ) -> AsyncGenerator[httpx.Request, httpx.Response]:
        if request.url.scheme == "https" and request.url.host.endswith(".googleapis.com"):
            token = await run_in_threadpool(self._token)
            request.headers["Authorization"] = f"Bearer {token}"
        yield request


def cloud_run_token(url: str) -> str:
    """A token that only this Cloud Run service accepts.

    It isn't tied to the agent's certificate, because the gateway opens its own
    TLS connection to the service.
    """
    audience = f"https://{urlsplit(url).netloc}"
    return id_token.fetch_id_token(Request(), audience, bind_id_token=False)
