"""Video reading and pose extraction: the only module that touches OpenCV and MediaPipe."""

from collections.abc import Iterator
from pathlib import Path

import cv2

TARGET_FPS = 15
MAX_DURATION_MS = 60_000
# 1 ms of slack so 30 and 60 fps timestamps (33.33 ms steps) land on every 2nd/4th frame.
_ROUNDING_SLACK_MS = 1


def keep_frame(last_kept_ms: float | None, t_ms: float, fps: float) -> bool:
    """Whether a frame at t_ms is kept, given the last kept one.

    Kept frames are about 1000/fps ms apart and their rounded timestamps strictly
    increase, as MediaPipe's detect_for_video requires.
    """
    if last_kept_ms is None:
        return True
    return t_ms >= last_kept_ms + 1000 / fps - _ROUNDING_SLACK_MS and round(
        t_ms
    ) > round(last_kept_ms)


def sample_indices(timestamps_ms: list[float], fps: float) -> list[int]:
    """Indices of the frames kept when sampling at fps by real timestamp."""
    kept: list[int] = []
    last: float | None = None
    for i, t in enumerate(timestamps_ms):
        if keep_frame(last, t, fps):
            kept.append(i)
            last = t
    return kept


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
        last: float | None = None
        while True:
            ok, frame = cap.read()
            if not ok:
                return
            # After read(), POS_MSEC is the timestamp of the frame just decoded.
            t = cap.get(cv2.CAP_PROP_POS_MSEC)
            if keep_frame(last, t, fps):
                last = t
                yield round(t), frame
    finally:
        cap.release()
