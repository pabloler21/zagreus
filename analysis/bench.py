"""Side bench recognition and return measurements from raw pixel observations."""

from __future__ import annotations

import math
from bisect import bisect_left, bisect_right
from dataclasses import dataclass, replace
from itertools import pairwise
from typing import TYPE_CHECKING

from analysis.series import ARM, LEG, angle_deg

if TYPE_CHECKING:
    from analysis.config import ExerciseConfig
    from analysis.pose import Keypoints
    from analysis.reps import Rep

Pixel = tuple[float, float]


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

    def pixel(points, index: int) -> Pixel | None:
        if not points or index >= len(points):
            return None
        point = points[index]
        xy = point.x * kp.width, point.y * kp.height
        if point.visibility >= minimum and all(map(math.isfinite, xy)):
            return xy
        return None

    track = []
    for frame in kp.frames:
        s, h, o, e, w = (
            pixel(frame.landmarks, i) for i in (shoulder, hip, opposite, elbow, wrist)
        )
        angle = angle_deg(s, e, w) if s and e and w else None
        track.append(Observation(frame.t_ms, s, h, o, e, w, angle))
    return track


def _bounds(track: list[Observation], rep: Rep) -> tuple[int, int]:
    def time(p: Observation) -> int:
        return p.t_ms

    first = bisect_left(track, rep.start_ms, key=time)
    last = bisect_right(track, rep.end_ms, key=time) - 1
    return first, last


def _match(
    window: list[Observation], rep: Rep, cfg: ExerciseConfig
) -> tuple[bool, bool]:
    """Require a complete descent and ascent before testing the camera view."""
    r = cfg.recognition
    # For counting only, a hidden high point can use nearby evidence inside
    # this rep. Never borrow the other phase of a neighbouring repetition.
    visible = [p for p in window if p.complete]
    turn = next((p for p in visible if p.t_ms == rep.turn_ms), None)
    if not turn:
        return False, False
    start, end = visible[0], visible[-1]
    if (
        not start.t_ms < turn.t_ms < end.t_ms
        or start.t_ms - rep.start_ms > cfg.max_gap_ms
        or rep.end_ms - end.t_ms > cfg.max_gap_ms
        or any(b.t_ms - a.t_ms > cfg.max_gap_ms for a, b in pairwise(visible))
        or min(start.angle, end.angle) < r["min_top_angle_deg"]
    ):
        return False, False

    scale = math.dist(start.shoulder, start.hip)
    if not scale:
        return False, False
    direction = start.hip[0] - start.shoulder[0]
    widths = []
    for p in window:
        if p.elbow and p.wrist and p.wrist[1] >= p.elbow[1]:
            return False, False
        if not p.shoulder:
            continue
        if (
            math.dist(p.shoulder, start.shoulder) / scale
            > r["max_shoulder_travel_ratio"]
        ):
            return False, False
        if not p.hip:
            continue
        length = math.dist(p.shoulder, p.hip)
        if (
            not length
            or (p.hip[0] - p.shoulder[0]) * direction <= 0
            or abs(p.hip[1] - p.shoulder[1]) / length > r["max_torso_tilt_ratio"]
            or abs(length - scale) / scale > r["max_torso_change_ratio"]
        ):
            return False, False
        if p.opposite:
            widths.append(math.dist(p.shoulder, p.opposite) / length)

    def height(p: Observation) -> float:
        return p.shoulder[1] - p.wrist[1]

    drop = min(height(start), height(end)) - height(turn)
    if drop / scale < r["min_wrist_drop_ratio"]:
        return False, False
    # A full press without the far shoulder leaves the camera view unproven.
    return True, bool(widths) and max(widths) <= r["max_shoulder_width_ratio"]


def select(
    kp: Keypoints, side: str, reps: list[Rep], cfg: ExerciseConfig
) -> tuple[list[Rep], bool]:
    """Return accepted cycles and whether any bench motion was observed."""
    if not reps or kp.width <= 0 or kp.height <= 0:
        return [], False
    track = observations(kp, side, cfg.min_visibility)
    accepted = []
    candidate = False
    for rep in reps:
        first, last = _bounds(track, rep)
        motion, view = _match(track[first : last + 1], rep, cfg)
        if motion:
            candidate = True
            if view:
                accepted.append(replace(rep, n=len(accepted) + 1))
    return accepted, candidate


def measure(
    track: list[Observation], rep: Rep, cfg: ExerciseConfig
) -> tuple[float | None, float | None]:
    """Return angular drift and observed elbow range, independently of scoring."""
    first, last = _bounds(track, rep)
    angles = [p.angle for p in track[first : last + 1] if p.angle is not None]
    rom = round(max(angles) - min(angles), 1) if len(angles) >= 2 else None
    if (
        first >= last
        or track[first].t_ms != rep.start_ms
        or track[last].t_ms != rep.end_ms
    ):
        return None, rom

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
        return None, rom
    cross = u[0] * v[1] - u[1] * v[0]
    dot = u[0] * v[0] + u[1] * v[1]
    return math.degrees(math.atan2(abs(cross), dot)), rom
