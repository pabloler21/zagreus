"""One PostgreSQL connection per request, plain SQL."""

from datetime import datetime, timedelta
from pathlib import Path

import psycopg
from psycopg.rows import dict_row

SCHEMA = Path(__file__).with_name("schema.sql")
ANON_DAYS = 400  # the anonymous cookie's life, the longest a browser keeps one


def connect(url: str) -> psycopg.Connection:
    """`with connect(url) as conn:` is one transaction, committed on success."""
    # ponytail: no pool; add psycopg_pool if connecting shows up in the latency.
    return psycopg.connect(url, row_factory=dict_row, connect_timeout=5)


def init(url: str) -> None:
    with connect(url) as conn:
        conn.execute(SCHEMA.read_text(encoding="utf-8"))


def purge(conn: psycopg.Connection, now: datetime) -> None:
    """Delete what is no longer needed."""
    # The daily IP cap only looks at today.
    conn.execute(
        "UPDATE uses SET ip_hash = NULL WHERE ip_hash IS NOT NULL AND created_at < %s",
        (now - timedelta(days=1),),
    )
    # Anonymous uses are a lifetime limit: they go when no cookie can claim them.
    conn.execute(
        "DELETE FROM uses WHERE user_id IS NULL AND created_at < %s",
        (now - timedelta(days=ANON_DAYS),),
    )
    conn.execute("DELETE FROM login_tokens WHERE expires_at < %s", (now,))
    conn.execute("DELETE FROM sessions WHERE expires_at < %s", (now,))
