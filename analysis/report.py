"""From keypoints to reps, and the JSON report."""

from __future__ import annotations

from dataclasses import asdict
from typing import TYPE_CHECKING

from analysis import bench
from analysis.reps import count_reps
from analysis.series import ARM, LEG, joint_series, pick_side, smooth, split_and_fill

if TYPE_CHECKING:
    from analysis.config import ExerciseConfig
    from analysis.pose import Keypoints
    from analysis.reps import Rep


def detect_cycles(kp: Keypoints, cfg: ExerciseConfig) -> tuple[str, list[Rep]]:
    """Detect candidate joint cycles before checking movement and view."""
    joints = LEG if cfg.angle == "knee" else ARM
    side = pick_side(kp, joints) if cfg.side == "nearest" else "both"
    series = joint_series(kp, side, cfg.min_visibility, joints)
    segments = [
        smooth(segment, cfg.smooth_window_ms)
        for segment in split_and_fill(series, cfg.max_gap_ms, cfg.max_speed_deg_s)
    ]
    reps = count_reps(
        segments, cfg.rep_starts_at, cfg.min_amplitude_deg, cfg.min_rep_ms
    )
    return side, reps


def analyze(kp: Keypoints, cfg: ExerciseConfig) -> tuple[str, list[Rep]]:
    """Keep the legacy angle-only baseline for the original explicit profiles."""
    side, reps = detect_cycles(kp, cfg)
    if cfg.exercise == "bench_side":
        reps, _ = bench.select(kp, side, reps, cfg)
    return side, reps


def build_report(
    kp: Keypoints, cfg: ExerciseConfig, side: str, reps: list[Rep], processing_ms: int
) -> dict:
    return {
        "schema": 1,
        "video": kp.video,
        "exercise": cfg.exercise,
        "duration_ms": kp.duration_ms,
        "processing_ms": processing_ms,
        "side": side,
        "reps": [asdict(r) for r in reps],
    }
