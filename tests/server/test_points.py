"""Validation at the trust boundary. No database needed."""

import copy
import subprocess
import sys

import pytest

from analysis.keypoints import load_keypoints, parse_keypoints
from server.points import InvalidPointsError, points_hash, validate
from tests.server.conftest import GOLDEN, golden_points

LANDMARKS = [[0.5, 0.5, 0.0, 1.0]] * 33


def points(**changes) -> dict:
    data = {
        "schema": 1,
        "width": 640,
        "height": 480,
        "duration_ms": 1000,
        "frames": [
            {"t_ms": 0, "landmarks": LANDMARKS},
            {"t_ms": 67, "landmarks": None},
        ],
    }
    return {**data, **changes}


def frame(t_ms=0, landmarks=LANDMARKS) -> dict:
    return {"t_ms": t_ms, "landmarks": landmarks}


def bad_point(value) -> list:
    return [[value, 0.5, 0, 1], *LANDMARKS[1:]]


def test_parse_keypoints_matches_load_keypoints():
    path = GOLDEN / "coach_curl_three.json"
    data = golden_points("coach_curl_three")
    assert parse_keypoints(data, path.name) == load_keypoints(path)


def test_accepts_valid_points():
    kp = validate(points())
    assert (kp.width, len(kp.frames), len(kp.frames[0].landmarks)) == (640, 2, 33)


@pytest.mark.parametrize(
    "data",
    [
        None,
        [],
        points(schema=2),
        points(schema=True),
        points(width=0),
        points(height=-1),
        points(width=float("nan")),
        points(width=10**400),
        points(duration_ms=61_001),
        points(duration_ms=None),
        points(frames=None),
        points(frames=[frame(t) for t in range(1001)]),
        points(frames=[frame(-1)]),
        points(frames=[frame(0), frame(0)]),
        points(frames=[frame(67), frame(0)]),
        points(frames=[frame(60_001)]),
        points(frames=[frame(1.5)]),
        points(frames=[frame(float("nan"))]),
        points(frames=[{"landmarks": None}]),
        points(frames=[frame(0, LANDMARKS[:32])]),
        points(frames=[frame(0, [*LANDMARKS, LANDMARKS[0]])]),
        points(frames=[frame(0, [[0.5, 0.5, 0]] * 33)]),
        points(frames=[frame(0, bad_point(float("nan")))]),
        points(frames=[frame(0, bad_point(float("inf")))]),
        points(frames=[frame(0, bad_point(1e300))]),
        points(frames=[frame(0, bad_point("0.5"))]),
        points(frames=[frame(0, bad_point(True))]),
    ],
)
def test_rejects_invalid_points(data):
    with pytest.raises(InvalidPointsError):
        validate(data)


def test_hash_depends_on_the_frames_only():
    original = points_hash(validate(points()))
    same = copy.deepcopy(points(duration_ms=999, video="other.mp4", width=640.0))
    assert points_hash(validate(same)) == original
    moved = points(frames=[frame(0, bad_point(0.4))])
    assert points_hash(validate(moved)) != original


def test_server_imports_neither_opencv_nor_mediapipe():
    code = (
        "import sys, server.app\n"
        "print([m for m in ('cv2', 'mediapipe') if m in sys.modules])"
    )
    out = subprocess.run(
        [sys.executable, "-c", code], capture_output=True, text=True, check=True
    )
    assert out.stdout.strip() == "[]"
