"""How many series are left, and charging one exactly once.

A series is charged to its owner by the hash of its points, so repeating it,
confirming its exercise or changing it costs nothing.
"""

from datetime import datetime, timedelta, timezone

from server.settings import Settings

# Argentina has had no daylight saving since 2009.
ARGENTINA = timezone(timedelta(hours=-3))


def day_start(now: datetime) -> datetime:
    return now.astimezone(ARGENTINA).replace(hour=0, minute=0, second=0, microsecond=0)


def next_reset(now: datetime) -> datetime:
    return day_start(now) + timedelta(days=1)


def _owner(user_id: int | None, anon_id: str) -> str:
    return f"u:{user_id}" if user_id else f"a:{anon_id}"


def _count(conn, where: str, *values) -> int:
    query = f"SELECT count(*) AS n FROM uses WHERE {where}"
    return conn.execute(query, values).fetchone()["n"]


def status(
    conn, s: Settings, user_id: int | None, anon_id: str, ip_hash: bytes, now: datetime
) -> dict:
    owner = _owner(user_id, anon_id)
    if user_id:
        limit = s.daily_limit
        used = _count(conn, "owner = %s AND created_at >= %s", owner, day_start(now))
        remaining = max(limit - used, 0)
        resets_at, kind = next_reset(now), "account"
    else:
        limit = s.anonymous_limit
        remaining = max(limit - _count(conn, "owner = %s", owner), 0)
        resets_at, kind = None, "anonymous"
        by_ip = _count(
            conn, "ip_hash = %s AND created_at >= %s", ip_hash, day_start(now)
        )
        if remaining and by_ip >= s.ip_daily_limit:
            remaining, resets_at = 0, next_reset(now)
    return {
        "remaining": remaining,
        "limit": limit,
        "resets_at": resets_at and resets_at.isoformat(),
        "kind": kind,
    }


def charged(conn, user_id: int | None, anon_id: str, points_hash: bytes) -> bool:
    """An account also gets for free what this browser paid before signing in."""
    owners = [_owner(user_id, anon_id), f"a:{anon_id}"]
    found = conn.execute(
        "SELECT 1 FROM uses WHERE owner = ANY(%s) AND points_hash = %s",
        (owners, points_hash),
    )
    return found.fetchone() is not None


def charge(
    conn,
    s: Settings,
    user_id: int | None,
    anon_id: str,
    ip_hash: bytes,
    points_hash: bytes,
    now: datetime,
) -> bool:
    """False if nothing is left. Holds its locks until the transaction ends."""
    # Always the IP before the owner, so two requests cannot deadlock.
    keys = [] if user_id else [f"ip:{ip_hash.hex()}"]
    for key in (*keys, _owner(user_id, anon_id)):
        conn.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (key,))
    if charged(conn, user_id, anon_id, points_hash):
        return True
    if not status(conn, s, user_id, anon_id, ip_hash, now)["remaining"]:
        return False
    conn.execute(
        "INSERT INTO uses (owner, points_hash, user_id, ip_hash, created_at)"
        " VALUES (%s, %s, %s, %s, %s)",
        (
            _owner(user_id, anon_id),
            points_hash,
            user_id,
            None if user_id else ip_hash,
            now,
        ),
    )
    return True
