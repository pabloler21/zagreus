"""Match joint cycles to the supported views and trajectories."""

from __future__ import annotations

from dataclasses import dataclass, replace
from statistics import median
from typing import TYPE_CHECKING

from analysis import bench
from analysis.measures import excess, measure, rounded, value_at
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


# (kp, side, reps, cfg) -> (accepted reps, whether the movement was seen)
_FAMILIES = {
    "curl": _arms,
    "front_press": _arms,
    "squat": _squat,
    "lying_press": bench.select,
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
