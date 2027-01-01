"""The pose points a browser sends: the trust boundary. Never written or logged."""

import hashlib
import json

from analysis.keypoints import Keypoints, parse_keypoints

MAX_FRAMES = 1000
MAX_T_MS = 60_000
# The container duration of a 60 s recording can run a bit over, as on the phone.
MAX_DURATION_MS = 61_000
MAX_SIZE_PX = 100_000
# MediaPipe coordinates are relative to the frame; far beyond this is not a pose.
MAX_COORDINATE = 1000
LANDMARKS = 33


class InvalidPointsError(ValueError):
    pass


def _within(value: object, low: float, high: float) -> bool:
    """A number in range. NaN, infinities and huge integers all fail here."""
    return type(value) in (int, float) and low <= value <= high


def validate(data: object) -> Keypoints:
    if not (
        isinstance(data, dict)
        and type(data.get("schema")) is int
        and data["schema"] == 1
        and _within(data.get("width"), 1, MAX_SIZE_PX)
        and _within(data.get("height"), 1, MAX_SIZE_PX)
        and _within(data.get("duration_ms"), 0, MAX_DURATION_MS)
        and isinstance(data.get("frames"), list)
        and len(data["frames"]) <= MAX_FRAMES
    ):
        raise InvalidPointsError
    previous = -1
    for frame in data["frames"]:
        if not isinstance(frame, dict):
            raise InvalidPointsError
        t, landmarks = frame.get("t_ms"), frame.get("landmarks")
        if not (_within(t, 0, MAX_T_MS) and t == int(t) and t > previous):
            raise InvalidPointsError
        previous = t
        if landmarks is None:
            continue
        if not (
            isinstance(landmarks, list)
            and len(landmarks) == LANDMARKS
            and all(
                isinstance(point, list)
                and len(point) == 4
                and all(_within(v, -MAX_COORDINATE, MAX_COORDINATE) for v in point)
                for point in landmarks
            )
        ):
            raise InvalidPointsError
    frames = [{**f, "t_ms": int(f["t_ms"])} for f in data["frames"]]
    # The browser's file name is never used, so it is not even kept.
    return parse_keypoints({**data, "video": "web", "frames": frames}, "points")


def points_hash(kp: Keypoints) -> bytes:
    """Identifies a series, so that repeating it is not charged again."""
    canonical = [
        float(kp.width),
        float(kp.height),
        [
            [
                f.t_ms,
                f.landmarks
                and [
                    [float(v) for v in (p.x, p.y, p.z, p.visibility)]
                    for p in f.landmarks
                ],
            ]
            for f in kp.frames
        ],
    ]
    return hashlib.sha256(json.dumps(canonical).encode()).digest()
