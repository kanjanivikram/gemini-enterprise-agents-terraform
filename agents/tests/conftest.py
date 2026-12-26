"""Settings the agents need to start, and stand-ins for Google's services."""

import os

import pytest
from google.adk.models import BaseLlm, LlmResponse
from google.genai import types

os.environ.update(
    MODEL="gemini-test",
    MODEL_LOCATION="us",
    GOOGLE_CLOUD_LOCATION="us-central1",
    GOOGLE_CLOUD_PROJECT="acme-claims",
    DATA_PROJECT="acme-claims",
    CLAIMS_DATASET="acme-claims.claims_desk",
    PROMPT_TEMPLATE="projects/acme-claims/locations/us-central1/templates/prompts",
    ANSWER_TEMPLATE="projects/acme-claims/locations/us-central1/templates/answers",
    WORDINGS_INDEX="projects/acme-claims/locations/us/collections/default_collection/dataStores/desk",
    PAYOUTS_URL="https://payouts-1.us-central1.run.app",
    POLICY_AGENT="projects/1/locations/us-central1/reasoningEngines/11",
    CLAIMS_AGENT="projects/1/locations/us-central1/reasoningEngines/12",
    PAYOUT_AGENT="projects/1/locations/us-central1/reasoningEngines/13",
)


@pytest.fixture(autouse=True)
def signed_in(monkeypatch):
    """Google clients can be created without an account. Any real call would still fail."""
    import google.auth
    from google.auth.credentials import AnonymousCredentials

    monkeypatch.setattr(google.auth, "default", lambda *_, **__: (AnonymousCredentials(), "p"))


class ScriptedModel(BaseLlm):
    """Plays back answers, and remembers what it was shown."""

    model: str = "scripted"
    script: list = []
    seen: list = []

    async def generate_content_async(self, llm_request, stream=False):
        self.seen.append(llm_request)
        parts = [part for content in llm_request.contents for part in content.parts or []]
        assert all(part.part_metadata is None for part in parts), (
            "Gemini on Google Cloud refuses it"
        )
        step = self.script[len(self.seen) - 1]
        part = (
            types.Part(text=step)
            if isinstance(step, str)
            else types.Part.from_function_call(name=step[0], args=step[1])
        )
        yield LlmResponse(content=types.Content(role="model", parts=[part]))


@pytest.fixture
def scripted():
    return lambda *script: ScriptedModel(script=list(script), seen=[])
