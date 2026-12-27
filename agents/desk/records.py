"""Read-only questions to BigQuery.

The model fills in a claim or policy number, never SQL. Each agent signs in as
itself, so BigQuery refuses tables that aren't meant for it.
"""

import re
import unicodedata
from datetime import date
from decimal import Decimal
from functools import cache
from typing import Any

from google.cloud import bigquery

from .settings import required

MAX_BYTES = 100 * 1024 * 1024


@cache
def _client() -> bigquery.Client:
    return bigquery.Client(project=required("DATA_PROJECT"))


def _plain(value: Any) -> Any:
    return str(value) if isinstance(value, (Decimal, date)) else value


def rows(table: str, columns: str, where: str, key: str, limit: int = 20) -> list[dict[str, Any]]:
    """Runs one prepared question. Only `key` comes from the model."""
    sql = (
        f"SELECT {columns} FROM `{required('CLAIMS_DATASET')}.{table}` "  # noqa: S608
        f"WHERE {where} ORDER BY 1 LIMIT {limit}"
    )
    config = bigquery.QueryJobConfig(
        query_parameters=[bigquery.ScalarQueryParameter("key", "STRING", key)],
        maximum_bytes_billed=MAX_BYTES,
    )
    found = _client().query_and_wait(sql, job_config=config)
    return [{name: _plain(value) for name, value in dict(row).items()} for row in found]


INVISIBLE = re.compile(
    r"[\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180e\u200b-\u200f"
    r"\u202a-\u202e\u2060-\u206f\u3164\ufe00-\ufe0f\ufeff\uffa0"
    r"\U000e0000-\U000e0fff]"
)


def reveal(text: str) -> tuple[str, bool]:
    """Removes characters a person can't see, and says whether there were any.

    Attackers use them to hide instructions or to split words so filters miss them.
    """
    cleaned = INVISIBLE.sub("", unicodedata.normalize("NFKC", text))
    return cleaned, bool(INVISIBLE.search(text))
