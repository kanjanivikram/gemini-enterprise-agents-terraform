"""Starts one of the two apps. Both ship in the same image and run as different accounts."""

import os
from decimal import Decimal

from google.cloud import bigquery, firestore
from starlette.applications import Starlette

from . import approvals_app, tools_app
from .service import PayoutService
from .stores import BigQueryClaims, FirestoreApprovals, FirestorePayouts


def build(env: dict[str, str]) -> Starlette:
    project = env["GOOGLE_CLOUD_PROJECT"]
    payouts = FirestorePayouts(firestore.Client(project, database=env["PAYOUTS_DATABASE"]))
    approvals = FirestoreApprovals(firestore.Client(project, database=env["APPROVALS_DATABASE"]))
    limit = Decimal(env["AUTO_APPROVE_LIMIT_USD"])

    if env["APP"] == "tools":
        claims = BigQueryClaims(bigquery.Client(project), env["CLAIMS_DATASET"])
        service = PayoutService(payouts, approvals, limit, claims, Decimal(env["DAILY_CAP_USD"]))
        return tools_app.create_app(service, env["ALLOWED_HOSTS"].split(","))
    if env["APP"] == "approvals":
        service = PayoutService(payouts, approvals, limit)
        return approvals_app.create_app(service, approvals_app.iap_verifier(env["IAP_AUDIENCE"]))
    raise ValueError("APP must be tools or approvals")


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        build(dict(os.environ)),
        host="0.0.0.0",  # noqa: S104
        port=int(os.environ.get("PORT", "8080")),
        access_log=False,
    )
