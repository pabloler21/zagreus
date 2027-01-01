"""Side bench (lying press) recognition from raw pixel observations."""

from __future__ import annotations

import math
from dataclasses import replace
from itertools import pairwise
from typing import TYPE_CHECKING

from analysis.measures import Observation, bounds, observations

if TYPE_CHECKING:
    from analysis.config import ExerciseConfig
    from analysis.pose import Keypoints
    from analysis.reps import Rep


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
            or not (
                r.get("min_torso_tilt_ratio", 0)
                <= abs(p.hip[1] - p.shoulder[1]) / length
                <= r["max_torso_tilt_ratio"]
            )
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
        first, last = bounds(track, rep)
        motion, view = _match(track[first : last + 1], rep, cfg)
        if motion:
            candidate = True
            if view:
                accepted.append(replace(rep, n=len(accepted) + 1))
    return accepted, candidate
