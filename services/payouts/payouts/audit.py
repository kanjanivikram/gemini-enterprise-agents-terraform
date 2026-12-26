"""One JSON line per decision. Cloud Logging turns each into a structured entry."""

import json
import sys


def log(event: str, severity: str = "INFO", **fields: object) -> None:
    entry = {"severity": severity, "message": event.replace("_", " "), "event": event, **fields}
    print(json.dumps(entry, default=str), file=sys.stdout, flush=True)
