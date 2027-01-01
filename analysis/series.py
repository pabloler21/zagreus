"""The exercise's main angle over time: computed, gap-filled and smoothed.

Pure Python on lists, no numpy: this is the logic the Dart interpreter must match.
"""

from __future__ import annotations

import math
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from analysis.pose import Keypoints

Point = tuple[int, float]  # (t_ms, value)

# MediaPipe pose landmark indices: (shoulder, elbow, wrist).
ARM = {"left": (11, 13, 15), "right": (12, 14, 16)}
LEG = {"left": (23, 25, 27), "right": (24, 26, 28)}
# The three points of each angle, with its vertex in the middle.
JOINTS = {
    "elbow": ARM,
    "knee": LEG,
    "hip": {"left": (11, 23, 25), "right": (12, 24, 26)},
    "armpit": {"left": (23, 11, 13), "right": (24, 12, 14)},
}


def angle_deg(
    a: tuple[float, float], b: tuple[float, float], c: tuple[float, float]
) -> float | None:
    """Angle at b, in degrees, between b->a and b->c. None if a side has length 0."""
    v1 = (a[0] - b[0], a[1] - b[1])
    v2 = (c[0] - b[0], c[1] - b[1])
    n1, n2 = math.hypot(*v1), math.hypot(*v2)
    if n1 == 0 or n2 == 0:
        return None
    cos = (v1[0] * v2[0] + v1[1] * v2[1]) / (n1 * n2)
    return math.degrees(math.acos(max(-1.0, min(1.0, cos))))


def pick_side(kp: Keypoints, joints=ARM) -> str:
    """Prefer the side with the highest mean joint visibility."""

    def score(side: str) -> float:
        return sum(
            sum(f.landmarks[i].visibility for i in joints[side])
            for f in kp.frames
            if f.landmarks
        )

    return "left" if score("left") >= score("right") else "right"


def elbow_series(kp: Keypoints, side: str, min_visibility: float):
    return joint_series(kp, side, min_visibility, ARM)


def joint_series(
    kp: Keypoints, side: str, min_visibility: float, joints
) -> list[tuple[int, float | None]]:
    """Joint angle per frame, in pixel space. side is left, right or both (mean).

    None where there is no person or a landmark used is below min_visibility.
    """
    sides = ["left", "right"] if side == "both" else [side]
    series: list[tuple[int, float | None]] = []
    for f in kp.frames:
        angles: list[float] = []
        for s in sides:
            if f.landmarks is None:
                break
            pts = [f.landmarks[i] for i in joints[s]]
            if any(p.visibility < min_visibility for p in pts):
                break
            # Normalised x and y have different scales; pixels keep the real angle.
            a, b, c = ((p.x * kp.width, p.y * kp.height) for p in pts)
            angle = angle_deg(a, b, c)
            if angle is None:
                break
            angles.append(angle)
        value = sum(angles) / len(angles) if len(angles) == len(sides) else None
        series.append((f.t_ms, value))
    return series


def split_and_fill(
    series: list[tuple[int, float | None]],
    max_gap_ms: int,
    max_speed_deg_s: float | None = None,
) -> list[list[Point]]:
    """Fill short gaps within a continuous segment, never across a tracking jump."""
    segments: list[list[Point]] = []
    current: list[Point] = []
    pending: list[int] = []  # timestamps of the gap after the last valid point
    for t, v in series:
        if v is None:
            if current:
                pending.append(t)
            continue
        if current:
            t0, v0 = current[-1]
            dt = t - t0
            jump = (
                max_speed_deg_s is not None
                and abs(v - v0) * 1000 > max_speed_deg_s * dt
            )
            if dt <= 0 or dt > max_gap_ms or jump:
                segments.append(current)
                current = []
            else:
                current.extend((tg, v0 + (v - v0) * (tg - t0) / dt) for tg in pending)
        pending = []
        current.append((t, v))
    if current:
        segments.append(current)
    return segments


def smooth(segment: list[Point], window_ms: int) -> list[Point]:
    """Centred moving average: each value is the mean of the points within window/2."""
    half = window_ms / 2
    out: list[Point] = []
    lo = hi = 0
    for t, _ in segment:
        while segment[lo][0] < t - half:
            lo += 1
        while hi < len(segment) and segment[hi][0] <= t + half:
            hi += 1
        window = segment[lo:hi]
        out.append((t, sum(v for _, v in window) / len(window)))
    return out
