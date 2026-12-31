"""PostgreSQL jobs. Each claim owns one expiring attempt, not the entire job."""

import os
import time
from dataclasses import dataclass
from pathlib import Path
from uuid import UUID

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb


@dataclass(frozen=True)
class Jobs:
    dsn: str
    spool: Path
    attempts: int = 3
    lease_seconds: int = 30

    @classmethod
    def local(cls):
        return cls(
            os.environ["ZAGREUS_DATABASE_URL"],
            Path(os.getenv("ZAGREUS_SPOOL", "out/jobs")).resolve(),
        )

    def connect(self):
        return psycopg.connect(self.dsn, row_factory=dict_row, connect_timeout=5)

    def initialize(self):
        self.spool.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.execute("SELECT pg_advisory_xact_lock(542991)")
            db.execute("""CREATE TABLE IF NOT EXISTS analysis_jobs (
                id uuid PRIMARY KEY, created_at timestamptz NOT NULL DEFAULT now(),
                state text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued','running','done','failed')),
                attempt integer NOT NULL DEFAULT 0, expires_at timestamptz,
                report jsonb, error text, cleaned boolean NOT NULL DEFAULT false
            )""")

    def path(self, job_id: UUID):
        return self.spool / f"{job_id}.mp4"

    def enqueue(self, job_id: UUID):
        with self.connect() as db:
            db.execute("INSERT INTO analysis_jobs(id) VALUES (%s)", (job_id,))

    def get(self, job_id: UUID):
        with self.connect() as db:
            return db.execute(
                "SELECT id,state,report,error FROM analysis_jobs WHERE id=%s", (job_id,)
            ).fetchone()

    def claim(self):
        with self.connect() as db:
            db.execute(
                """UPDATE analysis_jobs SET state='failed',error='attempts_exhausted',expires_at=NULL
                WHERE state='running' AND expires_at<=now() AND attempt>=%s""",
                (self.attempts,),
            )
            return db.execute(
                """WITH next_job AS (
                SELECT id FROM analysis_jobs
                WHERE state='queued' OR (state='running' AND expires_at<=now())
                ORDER BY created_at,id LIMIT 1 FOR UPDATE SKIP LOCKED
              )
              UPDATE analysis_jobs j SET state='running',attempt=attempt+1,
                     expires_at=now()+make_interval(secs=>%s)
              FROM next_job WHERE j.id=next_job.id RETURNING j.id,j.attempt""",
                (self.lease_seconds,),
            ).fetchone()

    def renew(self, id: UUID, attempt: int):
        with self.connect() as db:
            return (
                db.execute(
                    """UPDATE analysis_jobs SET expires_at=now()+make_interval(secs=>%s)
                WHERE id=%s AND attempt=%s AND state='running' AND expires_at>now()""",
                    (self.lease_seconds, id, attempt),
                ).rowcount
                == 1
            )

    def finish(self, id: UUID, attempt: int, *, report=None, error=None, retry=False):
        if (report is None) == (error is None):
            raise ValueError("provide exactly one result or error")
        state = "done" if report is not None else "failed"
        if error and retry and attempt < self.attempts:
            state, error = "queued", None
        with self.connect() as db:
            return (
                db.execute(
                    """UPDATE analysis_jobs SET state=%s,report=%s,error=%s,expires_at=NULL
                WHERE id=%s AND attempt=%s AND state='running' AND expires_at>now()""",
                    (
                        state,
                        Jsonb(report) if report is not None else None,
                        error,
                        id,
                        attempt,
                    ),
                ).rowcount
                == 1
            )

    def cleanup(self):
        # A failed unlink (e.g. an open Windows decoder) is retried on the next pass.
        with self.connect() as db:
            for job in db.execute("""SELECT id FROM analysis_jobs WHERE state IN ('done','failed')
                           AND NOT cleaned LIMIT 100 FOR UPDATE SKIP LOCKED""").fetchall():
                try:
                    self.path(job["id"]).unlink(missing_ok=True)
                except OSError:
                    continue
                db.execute(
                    "UPDATE analysis_jobs SET cleaned=true WHERE id=%s", (job["id"],)
                )
            # A process can die between the upload and the INSERT. Only sweep old UUID files.
            for file in self.spool.iterdir():
                if file.suffix not in (".part", ".mp4"):
                    continue
                try:
                    key = UUID(file.stem)
                    if (
                        str(key) != file.stem
                        or file.stat().st_mtime > time.time() - 3600
                    ):
                        continue
                    if not db.execute(
                        "SELECT 1 FROM analysis_jobs WHERE id=%s", (key,)
                    ).fetchone():
                        file.unlink(missing_ok=True)
                except (ValueError, OSError):
                    continue
