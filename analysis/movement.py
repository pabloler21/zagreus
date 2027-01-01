"""Match joint cycles to the supported views and trajectories."""

from __future__ import annotations

import math
from dataclasses import dataclass, replace
from statistics import median
from typing import TYPE_CHECKING

from analysis import bench
from analysis.measures import (
    excess,
    joint_angle,
    measure,
    pixel,
    rounded,
    torso_lean,
    value_at,
)
from analysis.report import detect_cycles
from analysis.series import ARM, LEG

if TYPE_CHECKING:
    from analysis.config import ExerciseConfig
    from analysis.pose import Keypoints, Landmark
    from analysis.reps import Rep


@dataclass(frozen=True)
class Match:
    config: ExerciseConfig
    side: str
    reps: list[Rep]


def _visible(points: list[Landmark] | None, indices: set[int], minimum: float) -> bool:
    return bool(points) and all(
        i < len(points) and points[i].visibility >= minimum for i in indices
    )


@dataclass(frozen=True)
class Pose:
    width: float
    span: float
    wrists: list[float]
    elbows: list[float]


def _pose(
    kp: Keypoints, points: list[Landmark] | None, side: str, minimum: float
) -> Pose | None:
    """Lengths in units of projected torso height. Positive heights point up."""
    sides = list(ARM) if side == "both" else [side]
    needed = {11, 12, 23, 24}.union(*(ARM[s] for s in sides))
    if not _visible(points, needed, minimum):
        return None
    torso = (points[23].y + points[24].y - points[11].y - points[12].y) / 2
    if torso <= 0 or kp.height <= 0 or kp.width <= 0:
        return None
    scale = kp.width / (kp.height * torso)
    return Pose(
        abs(points[11].x - points[12].x) * scale,
        abs(points[13].x - points[14].x) * scale,
        [(points[ARM[s][0]].y - points[ARM[s][2]].y) / torso for s in sides],
        [(points[ARM[s][0]].y - points[ARM[s][1]].y) / torso for s in sides],
    )


def _arms_rep(
    poses: dict[int, Pose | None], rep: Rep, cfg: ExerciseConfig
) -> tuple[bool, bool]:
    """(movement of a curl or front press, seen from the view it needs)."""
    start, turn, end = (poses.get(t) for t in (rep.start_ms, rep.turn_ms, rep.end_ms))
    if not start or not turn or not end:
        return False, False
    r = cfg.recognition
    # Body rotation and hand-off frames can distort either endpoint.
    width = median(
        p.width for t, p in poses.items() if p and rep.start_ms <= t <= rep.end_ms
    )
    if cfg.family == "curl":
        motion = (
            max(start.wrists[0], end.wrists[0]) <= -r["min_wrist_drop_ratio"]
            and abs(turn.wrists[0]) <= r["max_wrist_offset_ratio"]
            and turn.elbows[0] <= -r["min_elbow_drop_ratio"]
        )
        return motion, width <= r["max_shoulder_width_ratio"]
    motion = (
        min(turn.wrists) >= r["min_wrist_rise_ratio"]
        and min(turn.elbows) >= r["min_elbow_rise_ratio"]
        and max(start.elbows + end.elbows) < 0
    )
    return motion, (
        width >= r["min_shoulder_width_ratio"]
        and (start.span + end.span) / 2 >= r["min_elbow_span_ratio"]
    )


def _squat_rep(kp, frames, rep, side, cfg):
    hip, knee, ankle = LEG[side]
    poses = [frames[t] for t in (rep.start_ms, rep.turn_ms, rep.end_ms)]
    if not all(
        _visible(p, {11, 12, hip, knee, ankle}, cfg.min_visibility) for p in poses
    ):
        return False, False
    start, turn, end = poses
    torso = start[hip].y - (start[11].y + start[12].y) / 2
    if torso <= 0 or kp.height <= 0 or kp.width <= 0:
        return False, False
    ratios = cfg.recognition
    ratio = kp.width / kp.height
    width = median(abs(p[11].x - p[12].x) * ratio for p in poses)
    drop = turn[hip].y - max(start[hip].y, end[hip].y)
    travel = max(
        (
            (p[ankle].y - start[ankle].y) ** 2
            + ((p[ankle].x - start[ankle].x) * ratio) ** 2
        )
        ** 0.5
        for p in poses
    )
    motion = (
        drop / torso >= ratios["min_hip_drop_ratio"]
        and travel / torso <= ratios["max_ankle_travel_ratio"]
    )
    return motion, width / torso <= ratios["max_shoulder_width_ratio"]


def _accept(reps: list[Rep], check) -> tuple[list[Rep], bool]:
    """Number the reps that pass; also say whether any showed the movement."""
    accepted = []
    candidate = False
    for rep in reps:
        motion, view = check(rep)
        if motion:
            candidate = True
            if view:
                accepted.append(replace(rep, n=len(accepted) + 1))
    return accepted, candidate


def _arms(kp, side, reps, cfg):
    poses = {
        f.t_ms: _pose(kp, f.landmarks, side, cfg.min_visibility) for f in kp.frames
    }
    return _accept(reps, lambda rep: _arms_rep(poses, rep, cfg))


def _squat(kp, side, reps, cfg):
    frames = {f.t_ms: f.landmarks for f in kp.frames}
    return _accept(reps, lambda rep: _squat_rep(kp, frames, rep, side, cfg))


def _within(value: float | None, limits: tuple[float, float]) -> bool:
    return value is not None and limits[0] <= value <= limits[1]


def _posture_rep(kp, frames, rep, side, cfg) -> bool:
    """Every movement check the card declares, on this rep."""
    r = cfg.recognition
    minimum = cfg.min_visibility
    sides = list(ARM) if side == "both" else [side]
    window = [(t, p) for t, p in frames.items() if rep.start_ms <= t <= rep.end_ms]

    def near(moment: int, read):
        """For counting only: what `read` gives on the nearest frame that has it."""
        for t, points in sorted(window, key=lambda f: (abs(f[0] - moment), f[0])):
            if abs(t - moment) > cfg.max_gap_ms:
                break
            if (found := read(points)) is not None:
                return found
        return None

    def on_every_side(points, *indices):
        """Per side, these (landmarks of ARM or LEG, position). None if one is hidden."""
        found = [
            [pixel(kp, points, joints[s][i], minimum) for joints, i in indices]
            for s in sides
        ]
        return found if all(all(group) for group in found) else None

    if "trunk_deg" in r:
        for moment in (rep.start_ms, rep.turn_ms, rep.end_ms):
            lean = near(moment, lambda p: torso_lean(kp, p, side, minimum))
            if lean is None or not _within(abs(lean), r["trunk_deg"]):
                return False
    if "wrists" in r:
        sign = 1 if r["wrists"] == "above" else -1  # image y grows downwards
        for moment in (rep.start_ms, rep.end_ms):
            arms = near(moment, lambda p: on_every_side(p, (ARM, 0), (ARM, 2)))
            if arms is None or any(sign * (s[1] - w[1]) <= 0 for s, w in arms):
                return False
    for joint, moments in r.get("joint_deg", {}).items():
        for when, limits in moments.items():
            rest = (rep.start_ms, rep.end_ms)
            for moment in rest if when == "rest" else (rep.turn_ms,):
                angle = near(
                    moment, lambda p, j=joint: joint_angle(kp, p, j, side, minimum)
                )
                if not _within(angle, limits):
                    return False
    if "max_ankle_travel_ratio" in r:
        # The start position and the torso come from the same frame.
        first = near(
            rep.start_ms, lambda p: on_every_side(p, (ARM, 0), (LEG, 0), (LEG, 2))
        )
        later = [
            near(moment, lambda p: on_every_side(p, (LEG, 2)))
            for moment in (rep.turn_ms, rep.end_ms)
        ]
        if first is None or None in later:
            return False
        for i, (shoulder, hip, ankle) in enumerate(first):
            limit = r["max_ankle_travel_ratio"] * math.dist(shoulder, hip)
            if not limit or any(math.dist(m[i][0], ankle) > limit for m in later):
                return False
    return True


def _view_width(kp, points, minimum: float) -> float | None:
    """Shoulder width over the length between the shoulder and hip centres."""
    found = [pixel(kp, points, i, minimum) for i in (11, 12, 23, 24)]
    if not all(found):
        return None
    left, right, hip_left, hip_right = found
    torso = math.dist(
        ((left[0] + right[0]) / 2, (left[1] + right[1]) / 2),
        ((hip_left[0] + hip_right[0]) / 2, (hip_left[1] + hip_right[1]) / 2),
    )
    return math.dist(left, right) / torso if torso else None


def _posture(kp, side, reps, cfg):
    r = cfg.recognition
    frames = {f.t_ms: f.landmarks for f in kp.frames}
    widths = {
        t: width
        for t, points in frames.items()
        if (width := _view_width(kp, points, cfg.min_visibility)) is not None
    }

    moving = [rep for rep in reps if _posture_rep(kp, frames, rep, side, cfg)]
    # The view is a property of the set: one median, all reps or none.
    seen = [
        width
        for t, width in widths.items()
        if any(rep.start_ms <= t <= rep.end_ms for rep in moving)
    ]
    view = bool(seen) and (
        r.get("min_shoulder_width_ratio", 0)
        <= median(seen)
        <= r.get("max_shoulder_width_ratio", math.inf)
    )
    return _accept(reps, lambda rep: (rep in moving, view))


# (kp, side, reps, cfg) -> (accepted reps, whether the movement was seen)
_FAMILIES = {
    "curl": _arms,
    "front_press": _arms,
    "squat": _squat,
    "lying_press": bench.select,
    "posture": _posture,
}


def recognize(
    kp: Keypoints, configs: list[ExerciseConfig], exercise: str | None = None
) -> tuple[list[Match], str]:
    """Every card compatible with the set, most reps first; config order on ties."""
    if not any(f.landmarks for f in kp.frames):
        return [], "no_pose"
    matches = []
    candidate = False
    for cfg in configs:
        if exercise and cfg.exercise != exercise:
            continue
        side, reps = detect_cycles(kp, cfg)
        accepted, motion = _FAMILIES[cfg.family](kp, side, reps, cfg)
        candidate = candidate or motion
        if accepted:
            matches.append(Match(cfg, side, accepted))
    if not matches:
        return [], "unsupported_view" if candidate else "unknown"
    matches.sort(key=lambda m: -len(m.reps))
    return matches, "recognized" if len(matches) == 1 else "ambiguous"


def feedback(kp: Keypoints, match: Match) -> dict:
    """Score the first fault on already accepted cycles, never on abstentions."""
    fault = match.config.faults[0]
    results = []
    scores = []
    for rep in match.reps:
        item = {
            "rep_id": rep.n,
            "t_ms": rep.turn_ms,
            "metric": fault.id,
            "value_deg": None,
            "threshold_deg": fault.limit,
            "score": None,
            "flags": [],
        }
        if match.config.family == "lying_press":
            rom = value_at(kp, match, "elbow", "range", rep)
            item["elbow_rom_deg"] = rounded(rom, "deg")
        value = rounded(measure(kp, match, fault, rep), fault.unit)
        if value is not None:
            over = excess(value, fault)
            penalty = min(fault.score.max_penalty, over * fault.score.penalty_per_deg)
            score = round(10 - penalty, 1)
            item.update(value_deg=value, score=score)
            scores.append(score)
            if over:
                item["flags"].append(
                    {
                        "error_id": fault.id,
                        "excess_deg": round(over, 1),
                        "cue": fault.cue,
                    }
                )
        results.append(item)
    return {
        "experimental": True,
        "score": round(sum(scores) / len(scores), 1) if scores else None,
        "assessed": len(scores),
        "total": len(results),
        "reps": results,
    }
