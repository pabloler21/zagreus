"""Video reading and pose extraction: the only module that touches OpenCV and MediaPipe."""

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
