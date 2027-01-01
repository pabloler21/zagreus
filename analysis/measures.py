"""One measured value per rep, from raw pose points in pixel space.

Never interpolated or smoothed values: a needed point that is missing makes the
value None. Pure Python, the Dart port must match it.
"""

from __future__ import annotations

import math
from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from itertools import pairwise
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


def torso_lean(kp: Keypoints, points, side: str, minimum: float) -> float | None:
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


def _front_knee(kp, points, cfg: ExerciseConfig, side: str) -> float | None:
    """Knee of the leg whose ankle is further forward, where the toes point."""
    minimum = cfg.min_visibility
    direction = 0
    for heel, toe in ((29, 31), (30, 32)):
        a, b = (pixel(kp, points, i, minimum) for i in (heel, toe))
        if a and b:
            direction += b[0] - a[0]
    left, right = (pixel(kp, points, LEG[s][2], minimum) for s in ARM)
    if not direction or not left or not right or left[0] == right[0]:
        return None
    front = "left" if (left[0] - right[0]) * direction > 0 else "right"
    return joint_angle(kp, points, "knee", front, minimum)


def _hip_line(sign: int):
    """How far the hip bends out of the shoulder-ankle line, below (1) or above."""

    def read(kp, points, cfg: ExerciseConfig, side: str) -> float | None:
        s, h, a = (
            pixel(kp, points, i, cfg.min_visibility)
            for i in (ARM[side][0], LEG[side][0], LEG[side][2])
        )
        if not s or not h or not a or s[0] == a[0]:
            return None
        angle = angle_deg(s, h, a)
        if angle is None:
            return None
        line_y = s[1] + (h[0] - s[0]) / (a[0] - s[0]) * (a[1] - s[1])
        return 180 - angle if sign * (h[1] - line_y) > 0 else 0

    return read


def _segment_distance(p: Pixel, a: Pixel, b: Pixel) -> float:
    """From p to the segment a-b, which ends at its points."""
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = dx * dx + dy * dy
    along = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length if length else 0
    along = max(0, min(1, along))
    return math.dist(p, (a[0] + along * dx, a[1] + along * dy))


def _wrist_leg(kp, points, cfg: ExerciseConfig, side: str) -> float | None:
    """Distance from the wrist to the thigh or shin, over the torso length."""
    s, w, h, k, a = (
        pixel(kp, points, i, cfg.min_visibility)
        for i in (ARM[side][0], ARM[side][2], *LEG[side])
    )
    if not s or not w or not h or not k or not a or s == h:
        return None
    nearest = min(_segment_distance(w, h, k), _segment_distance(w, k, a))
    return nearest / math.dist(h, s)


def _joint(joint: str):
    return lambda kp, points, cfg, side: joint_angle(
        kp, points, joint, side, cfg.min_visibility
    )


# The value of one measure in one frame.
_FRAME = {
    **{joint: _joint(joint) for joint in JOINTS},
    "trunk": lambda kp, points, cfg, side: _absolute(
        torso_lean(kp, points, side, cfg.min_visibility)
    ),
    "lateral": lambda kp, points, cfg, side: _absolute(
        torso_lean(kp, points, "both", cfg.min_visibility)
    ),
    "side_gap": _side_gap,
    "front_knee": _front_knee,
    "hip_sag": _hip_line(1),
    "hip_pike": _hip_line(-1),
    "wrist_leg": _wrist_leg,
}
# `change` compares signed values where the sign matters.
_SIGNED = {
    "trunk": lambda kp, points, cfg, side: torso_lean(
        kp, points, side, cfg.min_visibility
    ),
}


def _hip_height(kp, frames, cfg: ExerciseConfig, side: str, rep: Rep):
    """How far the hip moved up or down by the turn, over the torso at the start."""
    shoulder, hip, turn = (
        pixel(kp, frames.get(t), i, cfg.min_visibility)
        for t, i in (
            (rep.start_ms, ARM[side][0]),
            (rep.start_ms, LEG[side][0]),
            (rep.turn_ms, LEG[side][0]),
        )
    )
    if not shoulder or not hip or not turn or shoulder == hip:
        return None
    return abs(turn[1] - hip[1]) / math.dist(shoulder, hip)


def value_at(
    kp: Keypoints, match: Match, measure_name: str, at: str, rep: Rep
) -> float | None:
    """Unrounded value of a measure at a moment of the rep."""
    cfg = match.config
    if measure_name == "wrist_return":
        return _wrist_return(observations(kp, match.side, cfg.min_visibility), rep, cfg)

    frames = {f.t_ms: f.landmarks for f in kp.frames}
    if measure_name == "hip_height":  # its only moment is `change`
        return _hip_height(kp, frames, cfg, match.side, rep)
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
    if at in ("first_max", "first_rise"):
        seen = [
            (t, v)
            for t in frames
            if rep.start_ms <= t <= rep.turn_ms and (v := value(t)) is not None
        ]
        if (
            not seen
            or seen[0][0] != rep.start_ms
            or seen[-1][0] != rep.turn_ms
            or any(b[0] - a[0] > cfg.max_gap_ms for a, b in pairwise(seen))
        ):
            return None
        highest = max(v for _, v in seen)
        return highest if at == "first_max" else highest - seen[0][1]
    if at == "change":
        a, b = value(rep.start_ms), value(rep.turn_ms)
        return None if a is None or b is None else abs(b - a)
    pick = {"rest_min": min, "rest_max": max}[at]
    # A rep that ends with the recording may not have reached its rest.
    if not any(
        rep.end_ms < t <= rep.end_ms + cfg.max_gap_ms
        and joint_angle(kp, points, cfg.joint, match.side, cfg.min_visibility)
        is not None
        for t, points in frames.items()
    ):
        return None
    a, b = value(rep.start_ms), value(rep.end_ms)
    return None if a is None or b is None else pick(a, b)


def measure(kp: Keypoints, match: Match, fault: Fault, rep: Rep) -> float | None:
    """The value a fault is judged on, unrounded. `lifting_ms` is coaching's."""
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
