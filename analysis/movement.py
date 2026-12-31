"""Match joint cycles to the supported views and trajectories."""

from __future__ import annotations

from dataclasses import dataclass, replace
from statistics import median
from typing import TYPE_CHECKING

from analysis import bench
from analysis.report import detect_cycles
from analysis.series import ARM, LEG, angle_deg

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


def _match(
    poses: dict[int, Pose | None], rep: Rep, cfg: ExerciseConfig
) -> tuple[bool, bool]:
    start, turn, end = (poses.get(t) for t in (rep.start_ms, rep.turn_ms, rep.end_ms))
    if not start or not turn or not end:
        return False, False
    r = cfg.recognition
    # Body rotation and hand-off frames can distort either endpoint.
    width = median(
        p.width for t, p in poses.items() if p and rep.start_ms <= t <= rep.end_ms
    )
    if cfg.exercise == "curl_side":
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


def _squat(kp, frames, rep, side, cfg):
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


def recognize(kp: Keypoints, configs: list[ExerciseConfig]) -> tuple[Match | None, str]:
    """Keep only cycles supported by all three landmarks in time. Reject mixed sets."""
    if not any(f.landmarks for f in kp.frames):
        return None, "no_pose"
    matches = []
    candidates = set()
    for cfg in configs:
        side, reps = detect_cycles(kp, cfg)
        if cfg.exercise == "bench_side":
            accepted, motion = bench.select(kp, side, reps, cfg)
            if motion:
                candidates.add(cfg.exercise)
            if accepted:
                matches.append(Match(cfg, side, accepted))
            continue
        raw = {f.t_ms: f.landmarks for f in kp.frames}
        poses = (
            {}
            if cfg.angle == "knee"
            else {
                f.t_ms: _pose(kp, f.landmarks, side, cfg.min_visibility)
                for f in kp.frames
            }
        )
        accepted = []
        for rep in reps:
            motion, view = (
                _squat(kp, raw, rep, side, cfg)
                if cfg.angle == "knee"
                else _match(poses, rep, cfg)
            )
            if motion:
                candidates.add(cfg.exercise)
                if view:
                    accepted.append(replace(rep, n=len(accepted) + 1))
        if accepted:
            matches.append(Match(cfg, side, accepted))
    if len(candidates) > 1:
        return None, "ambiguous"
    if not matches:
        return None, "unsupported_view" if candidates else "unknown"
    return matches[0], "recognized"


def _angle(
    kp: Keypoints, points: list[Landmark], indices: tuple[int, int, int]
) -> float | None:
    return angle_deg(
        *((points[i].x * kp.width, points[i].y * kp.height) for i in indices)
    )


def _measure(
    kp: Keypoints, match: Match, start: list[Landmark], turn: list[Landmark]
) -> float | None:
    if match.config.angle == "knee":
        return _angle(kp, turn, LEG[match.side])
    if match.side == "both":
        a, b = (_angle(kp, turn, arm) for arm in ARM.values())
    else:
        shoulder, elbow, _ = ARM[match.side]
        arm = (23 if match.side == "left" else 24, shoulder, elbow)
        a, b = (_angle(kp, p, arm) for p in (start, turn))
    return None if a is None or b is None else abs(a - b)


def feedback(kp: Keypoints, match: Match) -> dict:
    """Experimental measurements on already accepted cycles, never on abstentions."""
    rule = match.config.experiment
    frames = {f.t_ms: f.landmarks for f in kp.frames}
    track = (
        bench.observations(kp, match.side, match.config.min_visibility)
        if match.config.exercise == "bench_side"
        else None
    )
    results = []
    scores = []
    for rep in match.reps:
        item = {
            "rep_id": rep.n,
            "t_ms": rep.turn_ms,
            "metric": rule.id,
            "value_deg": None,
            "threshold_deg": rule.threshold_deg,
            "score": None,
            "flags": [],
        }
        if track is not None:
            value, item["elbow_rom_deg"] = bench.measure(track, rep, match.config)
        else:
            value = _measure(kp, match, frames[rep.start_ms], frames[rep.turn_ms])
        if value is not None:
            value = round(value, 1)
            excess = max(0, value - rule.threshold_deg)
            score = round(10 - min(rule.max_penalty, excess * rule.penalty_per_deg), 1)
            item.update(value_deg=value, score=score)
            scores.append(score)
            if excess:
                item["flags"].append(
                    {
                        "error_id": rule.id,
                        "excess_deg": round(excess, 1),
                        "cue": rule.cue,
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
