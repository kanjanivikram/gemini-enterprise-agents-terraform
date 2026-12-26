"""Traces, metrics and logs, sent to Google Cloud with OpenTelemetry.

One question becomes one trace, across all the agents that worked on it. ADK
leaves prompts and answers out of the traces unless you ask for them.
"""

import google.auth
from google.adk.telemetry.google_cloud import get_gcp_exporters, get_gcp_resource
from google.adk.telemetry.setup import maybe_set_otel_providers
from opentelemetry.instrumentation.asgi import OpenTelemetryMiddleware
from starlette.types import ASGIApp

from .identity import SCOPE


def traced(app: ASGIApp) -> ASGIApp:
    """Continues the caller's trace, so the specialists show up under the coordinator."""
    credentials, project = google.auth.default(scopes=[SCOPE])
    exporters = get_gcp_exporters(
        enable_cloud_tracing=True,
        enable_cloud_metrics=True,
        enable_cloud_logging=True,
        google_auth=(credentials, project),
    )
    maybe_set_otel_providers([exporters], get_gcp_resource(project))
    return OpenTelemetryMiddleware(app)
