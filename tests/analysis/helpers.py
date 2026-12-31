from pathlib import Path

import cv2


def make_video(path: Path, seconds: float, fps: int = 30, size=(320, 180)) -> Path:
    """Write a plain grey test video; size is (width, height)."""
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    frame = cv2.UMat(size[1], size[0], cv2.CV_8UC3, (90, 90, 90)).get()
    for _ in range(round(seconds * fps)):
        writer.write(frame)
    writer.release()
    return path


def keypoints_with(
    width=200,
    height=100,
    left=((0, 0), (0.5, 0.5), (1, 0)),
    right=((0, 0), (0.5, 0.5), (1, 0)),
    left_vis=1.0,
    right_vis=1.0,
    frames=1,
):
    """Keypoints with `frames` identical frames; left/right are (shoulder, elbow, wrist)."""
    from analysis.pose import Frame, Keypoints, Landmark

    lms = [Landmark(0.5, 0.5, 0.0, 0.0)] * 33
    for idx, pts, vis in (
        ((11, 13, 15), left, left_vis),
        ((12, 14, 16), right, right_vis),
    ):
        for i, (x, y) in zip(idx, pts, strict=True):
            lms[i] = Landmark(x, y, 0.0, vis)
    return Keypoints(
        "v.mp4", width, height, 1000, [Frame(t * 67, lms) for t in range(frames)]
    )


def wave(cycles, start="max", period_ms=2000, low=40, high=160, noise=0, fps=15):
    """A cosine sampled at fps for `cycles` cycles, starting at high (max) or low (min)."""
    import math
    import random

    rng = random.Random(0)
    mid, amp = (high + low) / 2, (high - low) / 2
    sign = 1 if start == "max" else -1
    n = round(cycles * period_ms * fps / 1000)
    points = []
    for i in range(n + 1):
        t = round(i * 1000 / fps)
        v = mid + sign * amp * math.cos(2 * math.pi * t / period_ms)
        points.append((t, v + (rng.uniform(-noise, noise) if noise else 0)))
    return points


def shift(points, by_ms):
    return [(t + by_ms, v) for t, v in points]


def keypoints_from_angles(points, video="v.mp4"):
    """Keypoints whose left elbow has the given angle at each (t_ms, degrees).

    Square 100x100 frame; the right arm is barely visible, so pick_side gives left.
    """
    import math

    from analysis.pose import Frame, Keypoints, Landmark

    frames = []
    for t, deg in points:
        lms = [Landmark(0.5, 0.5, 0.0, 0.1)] * 33
        th = math.radians(deg)
        lms[11] = Landmark(0.5, 0.3, 0.0, 0.99)  # shoulder above the elbow
        lms[13] = Landmark(0.5, 0.5, 0.0, 0.99)
        lms[15] = Landmark(
            0.5 + 0.2 * math.sin(th), 0.5 - 0.2 * math.cos(th), 0.0, 0.99
        )
        frames.append(Frame(t, lms))
    return Keypoints(video, 100, 100, points[-1][0], frames)
