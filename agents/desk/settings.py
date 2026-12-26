"""Settings from the environment. A missing one stops the agent at startup."""

import os

from google.adk.models import Gemini
from google.genai import types

# ADK reads this in many places, such as when it turns another agent's answer
# into a message for the model.
os.environ["GOOGLE_GENAI_USE_ENTERPRISE"] = "true"


def required(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        raise RuntimeError(f"{name} isn't set")
    return value


def model() -> Gemini:
    """Gemini in the multi-region that keeps processing in one jurisdiction."""
    return Gemini(
        model=required("MODEL"),
        client_kwargs={"enterprise": True, "location": required("MODEL_LOCATION")},
        retry_options=types.HttpRetryOptions(attempts=4, initial_delay=1),
    )


# Low temperature: the same claim should get the same answer.
STEADY = types.GenerateContentConfig(temperature=0.1, max_output_tokens=2048)
