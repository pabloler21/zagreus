"""Process local analysis jobs, with the decoder isolated in a timed child process."""

import json
import subprocess
import sys
import time
from pathlib import Path
from tempfile import TemporaryDirectory

import psycopg

from analysis.config import load_exercise
from server.jobs import Jobs


def replay_track(data: dict, exercise: str) -> dict:
    """Keep decoded coordinates and timestamps, omit faces and unused depth."""
    cfg = load_exercise(exercise)
    samples = []
    for frame in data["frames"]:
        landmarks = frame["landmarks"]
        points = None
        if landmarks:
            points = [
                p[:2] if p[3] >= cfg.min_visibility else None for p in landmarks[11:33]
            ]
        samples.append([frame["t_ms"], points])
    return {
        "width": data["width"],
        "height": data["height"],
        "max_gap_ms": cfg.max_gap_ms,
        "samples": samples,
    }


def analyze(path: Path, heartbeat, interval: float):
    with TemporaryDirectory(prefix="analysis-") as output:
        command = [
            sys.executable,
            "-m",
            "analysis",
            str(path),
            "--experimental",
            "--out",
            output,
        ]
        with subprocess.Popen(
            command, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE
        ) as process:
            deadline = time.monotonic() + 110
            try:
                while True:
                    try:
                        _, err = process.communicate(timeout=interval)
                        break
                    except subprocess.TimeoutExpired:
                        if time.monotonic() >= deadline or not heartbeat():
                            raise TimeoutError(
                                "analysis timed out or lost ownership"
                            ) from None
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()
        if process.returncode:
            if b"el m\xc3\xa1ximo es 60 s" in err:
                raise ValueError("too_long")
            if b"no se pudo abrir el video" in err:
                raise ValueError("invalid_video")
            raise RuntimeError("analysis failed")
        report = json.loads(
            (Path(output) / (path.stem + ".report.json")).read_text(encoding="utf-8")
        )
        if report["duration_ms"] <= 0:
            raise ValueError("invalid_video")
        if report["exercise"] is not None:
            poses = json.loads(
                (Path(output) / (path.stem + ".keypoints.json")).read_text(
                    encoding="utf-8"
                )
            )
            report["replay"] = replay_track(poses, report["exercise"])
        return report


def process_one(jobs: Jobs, processor=analyze):
    job = jobs.claim()
    if not job:
        jobs.cleanup()
        return False
    try:
        report = processor(
            jobs.path(job["id"]), lambda: jobs.renew(**job), jobs.lease_seconds / 3
        )
    except ValueError as exc:
        reason = (
            str(exc) if str(exc) in {"too_long", "invalid_video"} else "invalid_video"
        )
        jobs.finish(**job, error=reason)
    except (OSError, RuntimeError, psycopg.Error):
        jobs.finish(**job, error="analysis_failed", retry=True)
    else:
        jobs.finish(**job, report=report)
    jobs.cleanup()
    return True


if __name__ == "__main__":
    queue = Jobs.local()
    queue.initialize()
    while True:
        try:
            if not process_one(queue):
                time.sleep(1)
        except psycopg.OperationalError:
            time.sleep(3)
