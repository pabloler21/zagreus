"""Run with uv run python -m server.api. Bind only to the local machine."""

import asyncio
import os
import secrets
from contextlib import asynccontextmanager
from uuid import UUID, uuid4

import uvicorn
from fastapi import Depends, FastAPI, HTTPException, Request

from server.jobs import Jobs

MAX_BYTES = 128 * 1024 * 1024


def create_app(jobs: Jobs, token: str, limit=MAX_BYTES):
    if not token.strip() or not token.isascii():
        raise ValueError("set a nonempty ASCII ZAGREUS_TOKEN")

    def authorize(request: Request):
        auth = request.headers.get("authorization", "")
        if not secrets.compare_digest(auth.encode(), f"Bearer {token}".encode()):
            raise HTTPException(401, "unauthorized")

    @asynccontextmanager
    async def lifespan(app):
        await asyncio.to_thread(jobs.initialize)
        yield

    app = FastAPI(
        lifespan=lifespan,
        dependencies=[Depends(authorize)],
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
    )

    @app.post("/jobs", status_code=202)
    async def upload(request: Request):
        if request.headers.get("content-type") != "video/mp4":
            raise HTTPException(415, "expected video/mp4")
        length = request.headers.get("content-length")
        if length and (not length.isdecimal() or int(length) > limit):
            raise HTTPException(413, "file too large")
        job_id = uuid4()
        target = jobs.path(job_id)
        tmp = target.with_suffix(".part")
        size = 0
        try:
            async with asyncio.timeout(120):
                with tmp.open("xb") as sink:
                    async for chunk in request.stream():
                        size += len(chunk)
                        if size > limit:
                            raise HTTPException(413, "file too large")
                        if chunk:
                            await asyncio.to_thread(sink.write, chunk)
            if not size:
                raise HTTPException(400, "empty video")
            tmp.replace(target)
            # After a DB connection failure the commit outcome is unknown. Let the
            # orphan sweep decide whether the renamed input can be removed.
            await asyncio.to_thread(jobs.enqueue, job_id)
        except TimeoutError as exc:
            raise HTTPException(408, "upload timeout") from exc
        finally:
            tmp.unlink(missing_ok=True)
        return {"id": job_id, "state": "queued"}

    @app.get("/jobs/{job_id}")
    def status(job_id: UUID):
        result = jobs.get(job_id)
        if result is None:
            raise HTTPException(404, "unknown job")
        return result

    return app


if __name__ == "__main__":
    uvicorn.run(
        create_app(Jobs.local(), os.environ["ZAGREUS_TOKEN"]),
        host="127.0.0.1",
        port=8000,
        access_log=False,
    )
