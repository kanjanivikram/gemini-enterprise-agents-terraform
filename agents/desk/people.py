"""Which employee is behind a request.

Gemini Enterprise tells the coordinator who is signed in. The coordinator passes
the name on outside the conversation, so a prompt or a document can't change it.
"""

import re
from collections.abc import Mapping
from typing import Any

EMAIL = re.compile(r"[^@\s]+@[^@\s]+\.[^@\s]+")
KEY = "on_behalf_of"


def employee(user_id: str, metadata: Mapping[str, Any]) -> str:
    """The employee's email address, or an empty string if nobody is known."""
    passed_on = (metadata.get("a2a_metadata") or {}).get(KEY)
    for candidate in (passed_on, user_id):
        if isinstance(candidate, str) and EMAIL.fullmatch(candidate):
            return candidate
    return ""
