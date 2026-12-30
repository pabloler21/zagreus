from concurrent.futures import ThreadPoolExecutor
from uuid import UUID, uuid4

from server.worker import process_one, replay_track
from tests.analysis.helpers import make_video


def queued(jobs):
    key = uuid4()
    jobs.path(key).write_bytes(b"test video")
    jobs.enqueue(key)
    return key


def test_replay_track_uses_decoded_dimensions_and_real_frame_times():
    points = [[0.1, 0.7, 0.2, 1.0]] * 33
    points[13] = [0.4, 0.5, 0.2, 0.0]
    track = replay_track(
        {
            "width": 720,
            "height": 1280,
            "frames": [
                {"t_ms": 17, "landmarks": points},
                {"t_ms": 92, "landmarks": None},
            ],
        },
        "curl_side",
    )
    assert (track["width"], track["height"]) == (720, 1280)
    (time, visible), missing = track["samples"]
    assert time == 17 and len(visible) == 22
    assert visible[0] == [0.1, 0.7] and visible[2] is None
    assert missing == [92, None]


def expire(jobs):
    with jobs.connect() as db:
        db.execute(
            "UPDATE analysis_jobs SET expires_at=now()-interval '1 second' WHERE state='running'"
        )


def test_only_one_worker_can_finish_and_clean(jobs):
    key = queued(jobs)
    with ThreadPoolExecutor(2) as pool:
        claims = list(pool.map(lambda _: jobs.claim(), range(2)))
    assert claims.count(None) == 1
    first = next(c for c in claims if c)
    assert jobs.renew(**first)
    expire(jobs)
    assert not jobs.renew(**first)
    second = jobs.claim()
    assert not jobs.finish(**first, report={"stale": True})
    jobs.cleanup()
    assert jobs.path(key).exists()
    assert jobs.finish(**second, report={"ok": True})
    assert not jobs.finish(**first, error="late")
    jobs.cleanup()
    assert not jobs.path(key).exists()
    assert jobs.get(key)["report"] == {"ok": True}


def test_retry_exhaustion_and_crash_cleanup(jobs):
    key = queued(jobs)
    for _ in range(jobs.attempts):
        assert jobs.claim()
        expire(jobs)
    assert not process_one(jobs)
    assert jobs.get(key)["state"] == "failed"
    assert not jobs.path(key).exists()


def test_recoverable_worker_failure(jobs):
    key = queued(jobs)

    def fail(*args):
        raise RuntimeError("transient")

    process_one(jobs, fail)
    assert jobs.get(key)["state"] == "queued" and jobs.path(key).exists()
    process_one(jobs, lambda *_: {"ok": True})
    assert jobs.get(key)["state"] == "done" and not jobs.path(key).exists()


def test_auth_upload_validation_and_unknown_job(api, jobs):
    assert api(body=b"data", auth=False)[0] == 401
    assert api(body=b"data", mime="text/plain")[0] == 415
    assert api(body=b"")[0] == 400
    assert api(body=b"x" * 2_000_001)[0] == 413
    assert api("/jobs/" + str(uuid4()))[0] == 404
    assert not list(jobs.spool.iterdir())


def test_ten_simulated_uploads(api, jobs):
    from analysis.config import load_exercise
    from analysis.movement import feedback, recognize
    from tests.analysis.test_simulated_sets import EXERCISES, simulate

    profiles = [load_exercise(name) for name in EXERCISES]
    for n in range(10):
        name = EXERCISES[n % 2]
        data = bytes([n])
        code, job = api(body=data)
        assert code == 202
        path = "/jobs/" + job["id"]
        assert api(path, auth=False)[0] == 401
        assert api(path)[1]["state"] == "queued"

        def simulated(file, heartbeat, interval, data=data, name=name):
            assert file.read_bytes() == data and heartbeat()
            kp = simulate(name, [0, 30])
            match, status = recognize(kp, profiles)
            return {
                "exercise": match.config.exercise,
                "status": status,
                "feedback": feedback(kp, match),
            }

        assert process_one(jobs, simulated)
        result = api(path)[1]
        assert result["state"] == "done" and result["report"]["exercise"] == name
        assert result["report"]["feedback"]["reps"][1]["flags"]
        assert not jobs.path(UUID(job["id"])).exists()


def test_invalid_mp4_fails_terminally(api, jobs):
    _, job = api(body=b"invalid")
    assert process_one(jobs)
    assert api("/jobs/" + job["id"])[1]["error"] == "invalid_video"
    assert not list(jobs.spool.iterdir())


def test_overlong_clip_is_rejected(api, jobs, tmp_path):
    video = make_video(tmp_path / "too-long.mp4", 61, fps=2, size=(64, 64))
    _, job = api(body=video.read_bytes())
    assert process_one(jobs)
    assert api("/jobs/" + job["id"])[1]["error"] == "too_long"
    assert not list(jobs.spool.iterdir())


def test_orphan_sweep_only_removes_old_unclaimed_inputs(jobs):
    import os

    active = jobs.path(queued(jobs))
    stale = jobs.path(uuid4())
    stale.write_bytes(b"orphan")
    recent = jobs.path(uuid4())
    recent.write_bytes(b"new")
    for path in (stale, active):
        os.utime(path, (1, 1))
    jobs.cleanup()
    assert not stale.exists()
    assert recent.exists() and active.exists()


def test_synthetic_video_abstention(api, jobs, tmp_path):
    from analysis.pose import MODEL_PATH

    if not MODEL_PATH.exists():
        import pytest

        pytest.skip("local pose model required")
    video = make_video(tmp_path / "blank.mp4", 1)
    _, job = api(body=video.read_bytes())
    assert process_one(jobs)
    result = api("/jobs/" + job["id"])[1]
    assert result["state"] == "done" and result["report"]["status"] == "no_pose"
    assert "feedback" not in result["report"]
    assert not list(jobs.spool.iterdir())
