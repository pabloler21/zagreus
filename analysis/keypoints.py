"""Keypoint types and their JSON, without OpenCV or MediaPipe (the server uses this)."""

import json
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Landmark:
    """One MediaPipe landmark; x and y are normalised to the frame (0-1)."""

    x: float
    y: float
    z: float
    visibility: float


@dataclass(frozen=True)
class Frame:
    t_ms: int
    landmarks: list[Landmark] | None  # None: no person detected in this frame


@dataclass(frozen=True)
class Keypoints:
    video: str
    width: int
    height: int
    duration_ms: int
    frames: list[Frame]


def save_keypoints(kp: Keypoints, path: Path) -> None:
    def lm(p: Landmark) -> list[float]:
        return [round(p.x, 5), round(p.y, 5), round(p.z, 5), round(p.visibility, 5)]

    data = {
        "schema": 1,
        "video": kp.video,
        "width": kp.width,
        "height": kp.height,
        "duration_ms": kp.duration_ms,
        "frames": [
            {
                "t_ms": f.t_ms,
                "landmarks": [lm(p) for p in f.landmarks] if f.landmarks else None,
            }
            for f in kp.frames
        ],
    }
    path.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")


def _is_number(value: object) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def load_keypoints(path: Path) -> Keypoints:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        raise ValueError(f"{path.name}: JSON inválido ({e.msg})") from e
    return parse_keypoints(data, path.name)


def parse_keypoints(data: object, name: str) -> Keypoints:
    """Build Keypoints from already decoded JSON; `name` only labels errors."""
    if (
        not isinstance(data, dict)
        or data.get("schema") != 1
        or not isinstance(data.get("frames"), list)
        or not isinstance(data.get("video"), str)
        or not _is_number(data.get("width"))
        or not _is_number(data.get("height"))
        or not _is_number(data.get("duration_ms"))
    ):
        raise ValueError(f"{name}: formato de keypoints inválido")
    frames = []
    for f in data["frames"]:
        if not isinstance(f, dict) or not _is_number(f.get("t_ms")):
            raise ValueError(f"{name}: frame inválido en keypoints")
        lm = f.get("landmarks")
        if lm is None:
            frames.append(Frame(f["t_ms"], None))
            continue
        if (
            not isinstance(lm, list)
            or len(lm) < 17
            or not all(
                isinstance(p, list | tuple)
                and len(p) == 4
                and all(_is_number(v) for v in p)
                for p in lm
            )
        ):
            raise ValueError(f"{name}: landmarks inválidos en keypoints")
        frames.append(Frame(f["t_ms"], [Landmark(*p) for p in lm]))
    return Keypoints(
        data["video"], data["width"], data["height"], data["duration_ms"], frames
    )
