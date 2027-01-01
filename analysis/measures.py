"""One measured value per rep, from raw pose points in pixel space.

Never interpolated or smoothed values: a needed point that is missing makes the
value None. Pure Python, the Dart port must match it.
"""

from __future__ import annotations

import math
from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from typing import TYPE_CHECKING

from analysis.series import ARM, JOINTS, LEG, angle_deg

if TYPE_CHECKING:
    from analysis.config import ExerciseConfig, Fault
    from analysis.movement import Match
    from analysis.pose import Keypoints, Landmark
    from analysis.reps import Rep

Pixel = tuple[float, float]

_DECIMALS = {"deg": 1, "ratio": 2, "ms": None}  # None: round to an integer


def rounded(value: float | None, unit: str) -> float | None:
    """Half to even, like every number in a report."""
    return None if value is None else round(value, _DECIMALS[unit])


def excess(value: float, fault: Fault) -> float:
    """How far past the limit, in the flag's direction. 0 inside it."""
    if fault.flag == "above":
        return max(0, value - fault.limit)
    if fault.flag == "below":
        return max(0, fault.limit - value)
    low, high = fault.limit
    return max(low - value, value - high, 0)


def pixel(
    kp: Keypoints, points: list[Landmark] | None, index: int, minimum: float
) -> Pixel | None:
    """A point in pixels, only if it is visible enough."""
    if not points or index >= len(points):
        return None
    point = points[index]
    xy = point.x * kp.width, point.y * kp.height
    if point.visibility >= minimum and all(map(math.isfinite, xy)):
        return xy
    return None


def lean(shoulder: Pixel | None, hip: Pixel | None) -> float | None:
    """Signed angle of hip -> shoulder against the upward vertical."""
    if not shoulder or not hip:
        return None
    dx, dy = shoulder[0] - hip[0], hip[1] - shoulder[1]
    if dx == 0 and dy == 0:
        return None
    return math.degrees(math.atan2(dx, dy))


def joint_angle(
    kp: Keypoints,
    points: list[Landmark] | None,
    joint: str,
    side: str,
    minimum: float,
) -> float | None:
    """Angle at the joint. side is left, right or both (mean of the two)."""
    if side == "both":
        left = joint_angle(kp, points, joint, "left", minimum)
        right = joint_angle(kp, points, joint, "right", minimum)
        return None if left is None or right is None else (left + right) / 2
    a, b, c = (pixel(kp, points, i, minimum) for i in JOINTS[joint][side])
    return angle_deg(a, b, c) if a and b and c else None


def _centre(kp: Keypoints, points, indices: list[int], minimum: float) -> Pixel | None:
    found = [pixel(kp, points, i, minimum) for i in indices]
    if not all(found):
        return None
    return (
        (found[0][0] + found[-1][0]) / 2,
        (found[0][1] + found[-1][1]) / 2,
    )


def _torso_lean(kp: Keypoints, points, side: str, minimum: float) -> float | None:
    """Signed lean of one side's torso, or of the two centres for `both`."""
    sides = list(ARM) if side == "both" else [side]
    return lean(
        _centre(kp, points, [ARM[s][0] for s in sides], minimum),
        _centre(kp, points, [LEG[s][0] for s in sides], minimum),
    )


def _absolute(value: float | None) -> float | None:
    return None if value is None else abs(value)


def _side_gap(kp, points, cfg: ExerciseConfig, side: str) -> float | None:
    left, right = (
        joint_angle(kp, points, cfg.joint, s, cfg.min_visibility) for s in ARM
    )
    return None if left is None or right is None else abs(left - right)


def _joint(joint: str):
    return lambda kp, points, cfg, side: joint_angle(
        kp, points, joint, side, cfg.min_visibility
    )


# The value of one measure in one frame.
_FRAME = {
    **{joint: _joint(joint) for joint in JOINTS},
    "trunk": lambda kp, points, cfg, side: _absolute(
        _torso_lean(kp, points, side, cfg.min_visibility)
    ),
    "lateral": lambda kp, points, cfg, side: _absolute(
        _torso_lean(kp, points, "both", cfg.min_visibility)
    ),
    "side_gap": _side_gap,
}
# `change` compares signed values where the sign matters.
_SIGNED = {
    "trunk": lambda kp, points, cfg, side: _torso_lean(
        kp, points, side, cfg.min_visibility
    ),
}


def value_at(
    kp: Keypoints, match: Match, measure_name: str, at: str, rep: Rep
) -> float | None:
    """Unrounded value of a measure at a moment of the rep."""
    cfg = match.config
    if measure_name == "wrist_return":
        return _wrist_return(observations(kp, match.side, cfg.min_visibility), rep, cfg)

    frames = {f.t_ms: f.landmarks for f in kp.frames}
    read = _FRAME[measure_name]
    if at == "change":
        read = _SIGNED.get(measure_name, read)

    def value(t_ms: int) -> float | None:
        return read(kp, frames.get(t_ms), cfg, match.side)

    if at == "turn":
        return value(rep.turn_ms)
    if at == "range":
        seen = [
            v
            for t in frames
            if rep.start_ms <= t <= rep.end_ms and (v := value(t)) is not None
        ]
        return max(seen) - min(seen) if len(seen) >= 2 else None
    if at == "change":
        a, b = value(rep.start_ms), value(rep.turn_ms)
        return None if a is None or b is None else abs(b - a)
    pick = {"rest_min": min, "rest_max": max}[at]
    a, b = value(rep.start_ms), value(rep.end_ms)
    return None if a is None or b is None else pick(a, b)


def measure(kp: Keypoints, match: Match, fault: Fault, rep: Rep) -> float | None:
    """The value a fault is judged on, unrounded."""
    return value_at(kp, match, fault.measure, fault.at, rep)


@dataclass(frozen=True)
class Observation:
    t_ms: int
    shoulder: Pixel | None
    hip: Pixel | None
    opposite: Pixel | None
    elbow: Pixel | None
    wrist: Pixel | None
    angle: float | None

    @property
    def complete(self) -> bool:
        return self.angle is not None and self.hip is not None


def observations(kp: Keypoints, side: str, minimum: float) -> list[Observation]:
    """Keep the same arm throughout, even where only the other arm is visible."""
    shoulder, elbow, wrist = ARM[side]
    hip = LEG[side][0]
    opposite = ARM["right" if side == "left" else "left"][0]

    track = []
    for frame in kp.frames:
        s, h, o, e, w = (
            pixel(kp, frame.landmarks, i, minimum)
            for i in (shoulder, hip, opposite, elbow, wrist)
        )
        angle = angle_deg(s, e, w) if s and e and w else None
        track.append(Observation(frame.t_ms, s, h, o, e, w, angle))
    return track


def bounds(track: list[Observation], rep: Rep) -> tuple[int, int]:
    """Indices of the first and last observation inside the rep."""

    def time(p: Observation) -> int:
        return p.t_ms

    first = bisect_left(track, rep.start_ms, key=time)
    last = bisect_right(track, rep.end_ms, key=time) - 1
    return first, last


def _wrist_return(
    track: list[Observation], rep: Rep, cfg: ExerciseConfig
) -> float | None:
    """Angle between shoulder -> wrist at the start and at the end of the rep."""
    first, last = bounds(track, rep)
    if (
        first >= last
        or track[first].t_ms != rep.start_ms
        or track[last].t_ms != rep.end_ms
    ):
        return None

    def vector(index: int) -> Pixel | None:
        p = track[index]
        # Smoothing or trimming a gap can move a hidden peak onto its visible
        # neighbour. Neither that substitute nor an interpolated peak is evidence.
        if not p.complete or p.angle < cfg.recognition["min_top_angle_deg"]:
            return None
        for neighbour in track[max(0, index - 1) : index + 2]:
            if (
                not neighbour.complete
                and abs(neighbour.t_ms - p.t_ms) <= cfg.max_gap_ms
            ):
                return None
        if p.wrist == p.shoulder:
            return None
        return p.wrist[0] - p.shoulder[0], p.wrist[1] - p.shoulder[1]

    u, v = vector(first), vector(last)
    if not u or not v:
        return None
    cross = u[0] * v[1] - u[1] * v[0]
    dot = u[0] * v[0] + u[1] * v[1]
    return math.degrees(math.atan2(abs(cross), dot))
