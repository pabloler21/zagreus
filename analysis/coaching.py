"""Describe a recognised set: tempo, range and patterns across reps. Never scores it.

Pure Python on lists, no numpy: this is the reference the Dart port must match.
"""

from __future__ import annotations

import math
from typing import TYPE_CHECKING

from analysis.series import ARM, LEG, joint_series, smooth, split_and_fill

if TYPE_CHECKING:
    from analysis.config import Coaching
    from analysis.movement import Match
    from analysis.pose import Keypoints, Landmark

_ALWAYS = ("lowering_ms", "lifting_ms", "hold_ms", "range_deg", "deviation_deg")
# Measurements an exercise also has; `steady` needs all of them.
_EXTRA = {
    "curl_side": ("torso_deg",),
    "squat_side": ("torso_deg",),
    "shoulder_press_front": ("left_deg", "right_deg", "side_gap_deg"),
    "bench_side": (),
}


def _crossing(
    times: list[int], v: dict[int, float], band_ratio: float
) -> tuple[int, int] | None:
    """Last sample still at the first position, then the first one at the last."""
    if not times:
        return None
    first, last = v[times[0]], v[times[-1]]
    band = band_ratio * abs(last - first)
    a = [t for t in times if abs(v[t] - first) <= band][-1]
    b = next((t for t in times if t > a and abs(v[t] - last) <= band), None)
    return None if b is None else (a, b)


def _lean(
    kp: Keypoints, points: list[Landmark] | None, side: str, minimum: float
) -> float | None:
    """Signed angle of hip -> shoulder against the upward vertical, in pixel space."""
    if not points:
        return None
    hip, shoulder = points[LEG[side][0]], points[ARM[side][0]]
    if hip.visibility < minimum or shoulder.visibility < minimum:
        return None
    dx = (shoulder.x - hip.x) * kp.width
    dy = (hip.y - shoulder.y) * kp.height
    if dx == 0 and dy == 0:
        return None
    return math.degrees(math.atan2(dx, dy))


def _measure_reps(
    kp: Keypoints, match: Match, result: dict, rules: Coaching
) -> list[dict]:
    cfg = match.config
    joints = LEG if cfg.angle == "knee" else ARM
    series = joint_series(kp, match.side, cfg.min_visibility, joints)
    raw = dict(series)
    # The same smoothed signal the reps were counted on.
    v = {
        t: value
        for segment in split_and_fill(series, cfg.max_gap_ms, cfg.max_speed_deg_s)
        for t, value in smooth(segment, cfg.smooth_window_ms)
    }
    frames = {f.t_ms: f.landmarks for f in kp.frames}
    elbows = (
        [dict(joint_series(kp, s, cfg.min_visibility, ARM)) for s in ARM]
        if cfg.exercise == "shoulder_press_front"
        else None
    )
    first = rules.first_phase[cfg.exercise]
    second = "lifting" if first == "lowering" else "lowering"

    out = []
    for rep, scored in zip(match.reps, result["reps"], strict=True):
        item = {
            "rep_id": rep.n,
            "lowering_ms": None,
            "lifting_ms": None,
            "hold_ms": None,
            "range_deg": None,
            "deviation_deg": scored["value_deg"],
            "left_deg": None,
            "right_deg": None,
            "side_gap_deg": None,
            "short_side": None,
            "torso_deg": None,
        }

        crossings = []
        for name, start, end in (
            (first, rep.start_ms, rep.turn_ms),
            (second, rep.turn_ms, rep.end_ms),
        ):
            times = [t for t in v if start <= t <= end]
            found = _crossing(times, v, rules.phase_band_ratio)
            if found and all(raw[t] is not None for t in found):
                item[f"{name}_ms"] = round(found[1] - found[0])
                crossings.append(found)
        if len(crossings) == 2:
            item["hold_ms"] = round(crossings[1][0] - crossings[0][1])

        seen = [
            x for t, x in series if rep.start_ms <= t <= rep.end_ms and x is not None
        ]
        if len(seen) >= 2:
            item["range_deg"] = round(max(seen) - min(seen), 1)

        if elbows:
            left, right = (e[rep.turn_ms] for e in elbows)
            if left is not None:
                item["left_deg"] = round(left, 1)
            if right is not None:
                item["right_deg"] = round(right, 1)
            if left is not None and right is not None:
                item["side_gap_deg"] = round(abs(left - right), 1)
                if item["side_gap_deg"]:
                    item["short_side"] = "left" if left < right else "right"

        if cfg.exercise == "squat_side":
            turn = _lean(kp, frames[rep.turn_ms], match.side, cfg.min_visibility)
            if turn is not None:
                item["torso_deg"] = round(abs(turn), 1)
        elif cfg.exercise == "curl_side":
            start, turn = (
                _lean(kp, frames[t], match.side, cfg.min_visibility)
                for t in (rep.start_ms, rep.turn_ms)
            )
            if start is not None and turn is not None:
                item["torso_deg"] = round(abs(turn - start), 1)
        out.append(item)
    return out


def _measured(reps: list[dict], key: str) -> list[dict]:
    return [r for r in reps if r[key] is not None]


def _mean(reps: list[dict], key: str) -> float:
    """Rounded like its unit. A plain loop: sum() compensates floats, Dart does not."""
    total = 0
    for r in reps:
        total += r[key]
    mean = total / len(reps)
    return round(mean) if key.endswith("_ms") else round(mean, 1)


def _pattern(name, reps, *, key=None, side=None, before=None, after=None) -> dict:
    return {
        "id": name,
        "reps": [r["rep_id"] for r in reps],
        "side": side,
        "from": before,
        "to": after,
        "unit": "" if key is None else "ms" if key.endswith("_ms") else "deg",
    }


def _trend(reps: list[dict], key: str, rules: Coaching):
    """(last third, mean of the first third, mean of the last), or None if too short."""
    measured = _measured(reps, key)
    if len(measured) < rules.min_reps_for_trend:
        return None
    third = len(measured) // 3
    last = measured[-third:]
    return last, _mean(measured[:third], key), _mean(last, key)


def find_patterns(
    reps: list[dict], exercise: str, threshold_deg: float, rules: Coaching
) -> list[dict]:
    """Patterns over the rep measurements, in the contract's order."""
    out = []

    evaluated = _measured(reps, "side_gap_deg")
    sides = []
    for side in ARM:
        hits = [
            r
            for r in evaluated
            if r["short_side"] == side and r["side_gap_deg"] > threshold_deg
        ]
        if (
            len(hits) >= rules.min_side_reps
            and len(hits) / len(evaluated) >= rules.min_side_share
        ):
            sides.append((side, hits))
    if len(sides) == 1:  # alternating sides are not one short side
        side, hits = sides[0]
        key = "side_gap_deg"
        out.append(
            _pattern("side_shorter", hits, key=key, side=side, after=_mean(hits, key))
        )

    for name, key, sign, limit in (
        ("deviation_grows", "deviation_deg", 1, rules.deviation_change_deg),
        ("range_shorter", "range_deg", -1, rules.range_change_deg),
    ):
        trend = _trend(reps, key, rules)
        if trend:
            last, before, after = trend
            if round(sign * (after - before), 1) >= limit:
                out.append(_pattern(name, last, key=key, before=before, after=after))

    torso = _measured(reps, "torso_deg")
    if exercise == "curl_side" and len(torso) >= 2:
        mean = _mean(torso, "torso_deg")
        if mean >= rules.torso_change_deg:
            out.append(_pattern("torso_moves", torso, key="torso_deg", after=mean))

    for name, key, limit in (
        ("lowering_brief", "lowering_ms", rules.brief_lowering_ms),
        ("lifting_brief", "lifting_ms", rules.brief_lifting_ms),
    ):
        measured = _measured(reps, key)
        if len(measured) >= 2:
            mean = _mean(measured, key)
            if mean < limit:
                out.append(_pattern(name, measured, key=key, after=mean))

    for phase in ("lowering", "lifting"):
        key = f"{phase}_ms"
        trend = _trend(reps, key, rules)
        if trend:
            last, before, after = trend
            change = abs(after - before)
            if (
                change >= rules.min_tempo_change_ms
                and change >= rules.tempo_change_ratio * before
            ):
                name = f"{phase}_{'faster' if after < before else 'slower'}"
                out.append(_pattern(name, last, key=key, before=before, after=after))

    if (
        not out
        and len(reps) >= rules.min_reps_for_trend
        and all(r[k] is not None for r in reps for k in _ALWAYS + _EXTRA[exercise])
    ):
        out.append(_pattern("steady", reps))
    return out


def summarize(kp: Keypoints, match: Match, result: dict, rules: Coaching) -> dict:
    """`result` is movement.feedback's answer for the same match."""
    reps = _measure_reps(kp, match, result, rules)
    return {
        "version": rules.version,
        "reps": reps,
        "patterns": find_patterns(
            reps,
            match.config.exercise,
            match.config.experiment.threshold_deg,
            rules,
        ),
    }
