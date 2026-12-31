"""Private, single-user, opt-in sync of immutable set summaries."""

import asyncio
import json
import os
import re
import secrets
from contextlib import asynccontextmanager
from datetime import datetime

import psycopg
from fastapi import FastAPI, HTTPException, Request
from psycopg.types.json import Jsonb

LIMIT = 1000


def validate(row):
    if not isinstance(row, dict) or set(row) != {
        "id",
        "date",
        "exercise",
        "reps",
        "score",
    }:
        raise ValueError
    if not isinstance(row["id"], str) or not re.fullmatch("[0-9a-f]{32}", row["id"]):
        raise ValueError
    if not isinstance(row["date"], str) or not re.fullmatch(
        r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(?:\d{3})?Z", row["date"]
    ):
        raise ValueError
    datetime.fromisoformat(row["date"])
    if row["exercise"] not in ("curl_side", "squat_side", "shoulder_press_front"):
        raise ValueError
    if type(row["reps"]) is not int or not 1 <= row["reps"] <= 1000:
        raise ValueError
    score = row["score"]
    if score is not None and (type(score) not in (float, int) or not 0 <= score <= 10):
        raise ValueError


def create_sync(dsn: str, token: str):
    if not token.isascii() or len(token.strip()) < 32:
        raise ValueError("A private sync token of at least 32 characters is required")

    def setup():
        with psycopg.connect(dsn, connect_timeout=5) as db:
            db.execute(
                "CREATE TABLE IF NOT EXISTS summaries(id text PRIMARY KEY, data jsonb NOT NULL)"
            )

    @asynccontextmanager
    async def lifespan(app):
        await asyncio.to_thread(setup)
        yield

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)

    def merge(rows):
        with psycopg.connect(dsn, connect_timeout=5) as db:
            db.execute("LOCK TABLE summaries IN SHARE ROW EXCLUSIVE MODE")
            current = dict(db.execute("SELECT id,data FROM summaries").fetchall())
            for row in rows:
                key = row["id"]
                if key in current:
                    if current[key] != row:
                        raise HTTPException(409, "summary conflict")
                    continue
                if len(current) >= LIMIT:
                    raise HTTPException(413, "history capacity reached")
                db.execute("INSERT INTO summaries VALUES (%s,%s)", (key, Jsonb(row)))
                current[key] = row
            return list(current.values())

    @app.get("/health")
    def health():
        return {"ready": True}

    @app.post("/sync")
    async def exchange(request: Request):
        if not secrets.compare_digest(
            request.headers.get("authorization", "").encode(),
            f"Bearer {token}".encode(),
        ):
            raise HTTPException(401, "unauthorized")
        if request.headers.get("content-type", "").split(";")[0] != "application/json":
            raise HTTPException(415, "expected JSON")
        raw = bytearray()
        async for chunk in request.stream():
            if len(raw) + len(chunk) > 262144:
                raise HTTPException(413, "body too large")
            raw.extend(chunk)
        try:
            rows = json.loads(raw)
            if not isinstance(rows, list) or len(rows) > LIMIT:
                raise ValueError
            for row in rows:
                validate(row)
        except (ValueError, RecursionError):
            raise HTTPException(422, "invalid summary") from None
        return await asyncio.to_thread(merge, rows)

    return app


def factory():
    return create_sync(
        os.environ["ZAGREUS_DATABASE_URL"], os.environ["ZAGREUS_SYNC_TOKEN"]
    )
