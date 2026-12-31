"""Video reading and pose extraction: OpenCV and MediaPipe keypoint I/O (drawing lives in draw.py)."""

import argparse
import json
import sys
import time
from collections.abc import Iterable, Iterator
from dataclasses import dataclass
from pathlib import Path

import cv2
import mediapipe as mp
from mediapipe.tasks.python import BaseOptions, vision

MODEL_PATH = Path("models/pose_landmarker_full.task")
MODEL_URL = (
    "https://storage.googleapis.com/mediapipe-models/pose_landmarker/"
    "pose_landmarker_full/float16/latest/pose_landmarker_full.task"
)
TARGET_FPS = 15
MAX_DURATION_MS = 60_000
# 1 ms of slack so 30 and 60 fps timestamps (33.33 ms steps) land on every 2nd/4th frame.
_ROUNDING_SLACK_MS = 1


def sampled[T](
    items: Iterable[tuple[float, T]], fps: float
) -> Iterator[tuple[float, T]]:
    """Keep the (t_ms, item) pairs that fall on a fixed time grid of 1000/fps ms.

    The grid is fixed in time, not measured from the last kept frame, so any source
    rate averages fps (24 fps keeps 15 per second, not 12). After a stall the grid
    restarts at the next frame instead of letting a burst through. Rounded timestamps
    strictly increase, as MediaPipe's detect_for_video requires.
    """
    step = 1000 / fps
    last: float | None = None
    due = 0.0
    for t, item in items:
        if last is not None and (
            round(t) <= round(last) or t < due - _ROUNDING_SLACK_MS
        ):
            continue
        yield t, item
        due = t + step if last is None else due + step
        if due <= t:
            due = t + step
        last = t


def sample_indices(timestamps_ms: list[float], fps: float) -> list[int]:
    """Indices of the frames kept when sampling at fps by real timestamp."""
    return [i for _, i in sampled(((t, i) for i, t in enumerate(timestamps_ms)), fps)]


class VideoTooLongError(ValueError):
    pass


def _open(path: Path) -> cv2.VideoCapture:
    cap = cv2.VideoCapture(str(path))
    if not cap.isOpened():
        raise FileNotFoundError(f"no se pudo abrir el video: {path}")
    return cap


def video_duration_ms(path: Path) -> int:
    """Duration from the container metadata. Only a guard for the length limit."""
    cap = _open(path)
    try:
        fps = cap.get(cv2.CAP_PROP_FPS)
        frames = cap.get(cv2.CAP_PROP_FRAME_COUNT)
        return round(frames / fps * 1000) if fps > 0 else 0
    finally:
        cap.release()


def read_frames(
    path: Path, fps: float = TARGET_FPS
) -> Iterator[tuple[int, "cv2.typing.MatLike"]]:
    """Yield (t_ms, frame_bgr) for the frames kept at about fps, by real timestamp."""
    duration = video_duration_ms(path)
    if duration > MAX_DURATION_MS:
        raise VideoTooLongError(
            f"{path.name} dura {duration / 1000:.1f} s; el máximo es 60 s"
        )
    cap = _open(path)
    try:
        for t, frame in sampled(_decoded(cap), fps):
            yield round(t), frame
    finally:
        cap.release()


def _decoded(cap: cv2.VideoCapture) -> Iterator[tuple[float, "cv2.typing.MatLike"]]:
    while True:
        ok, frame = cap.read()
        if not ok:
            return
        # After read(), POS_MSEC is the timestamp of the frame just decoded.
        yield cap.get(cv2.CAP_PROP_POS_MSEC), frame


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


class ModelMissingError(FileNotFoundError):
    pass


def extract(video: Path, model: Path = MODEL_PATH) -> Keypoints:
    """Run MediaPipe Pose Landmarker (VIDEO mode) on the sampled frames of a video."""
    if not model.exists():
        raise ModelMissingError(
            f"falta el modelo de pose en {model}; bajalo con: "
            f"mkdir -p {model.parent.as_posix()} && curl -L -o {model.as_posix()} {MODEL_URL}"
        )
    options = vision.PoseLandmarkerOptions(
        base_options=BaseOptions(model_asset_path=str(model)),
        running_mode=vision.RunningMode.VIDEO,
        num_poses=1,
    )
    frames: list[Frame] = []
    width = height = 0
    with vision.PoseLandmarker.create_from_options(options) as landmarker:
        for t_ms, bgr in read_frames(video):
            if not frames:
                height, width = bgr.shape[:2]  # decoded frame, so rotation is applied
            rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
            image = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
            result = landmarker.detect_for_video(image, t_ms)
            pose = result.pose_landmarks[0] if result.pose_landmarks else None
            landmarks = (
                [Landmark(p.x, p.y, p.z, p.visibility) for p in pose] if pose else None
            )
            frames.append(Frame(t_ms, landmarks))
    return Keypoints(video.name, width, height, video_duration_ms(video), frames)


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
    if (
        not isinstance(data, dict)
        or data.get("schema") != 1
        or not isinstance(data.get("frames"), list)
        or not isinstance(data.get("video"), str)
        or not _is_number(data.get("width"))
        or not _is_number(data.get("height"))
        or not _is_number(data.get("duration_ms"))
    ):
        raise ValueError(f"{path.name}: formato de keypoints inválido")
    frames = []
    for f in data["frames"]:
        if not isinstance(f, dict) or not _is_number(f.get("t_ms")):
            raise ValueError(f"{path.name}: frame inválido en keypoints")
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
            raise ValueError(f"{path.name}: landmarks inválidos en keypoints")
        frames.append(Frame(f["t_ms"], [Landmark(*p) for p in lm]))
    return Keypoints(
        data["video"], data["width"], data["height"], data["duration_ms"], frames
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Extract pose keypoints from a video.")
    parser.add_argument("video", type=Path)
    parser.add_argument("--out", type=Path, default=Path("out"))
    args = parser.parse_args()
    # Windows consoles default to cp1252, which breaks "·" and accents.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

    start = time.perf_counter()
    kp = extract(args.video)
    seconds = time.perf_counter() - start
    args.out.mkdir(parents=True, exist_ok=True)
    out_path = args.out / f"{args.video.stem}.keypoints.json"
    save_keypoints(kp, out_path)

    times = [f.t_ms for f in kp.frames]
    span = times[-1] - times[0] if len(times) > 1 else 0
    fps = (len(times) - 1) / span * 1000 if span else 0
    with_person = sum(f.landmarks is not None for f in kp.frames)
    print(f"{out_path}")
    print(f"frames {len(times)} · {kp.width}x{kp.height} · fps efectivo {fps:.2f}")
    print(f"con persona {with_person / max(len(times), 1):.0%}")
    print(
        f"t_ms primero {times[0] if times else '-'} · último {times[-1] if times else '-'}"
    )
    print(f"duración (metadatos) {kp.duration_ms} ms · tardó {seconds:.1f} s")


if __name__ == "__main__":
    main()
