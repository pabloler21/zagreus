"""Describe a recognised set: tempo, range and patterns across reps. Never scores it.

Pure Python on lists, no numpy: this is the reference the Dart port must match.
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from analysis.measures import excess, joint_angle, measure, rounded
from analysis.series import ARM, JOINTS, joint_series, smooth, split_and_fill

if TYPE_CHECKING:
    from analysis.config import Coaching, ExerciseConfig
    from analysis.movement import Match
    from analysis.pose import Keypoints

_MEASURED = ("lowering_ms", "lifting_ms", "hold_ms", "range_deg")
_SIDES = ("left_deg", "right_deg", "side_gap_deg")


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


def _measure_reps(
    kp: Keypoints, match: Match, result: dict, rules: Coaching
) -> list[dict]:
    cfg = match.config
    series = joint_series(kp, match.side, cfg.min_visibility, JOINTS[cfg.joint])
    raw = dict(series)
    # The same smoothed signal the reps were counted on.
    v = {
        t: value
        for segment in split_and_fill(series, cfg.max_gap_ms, cfg.max_speed_deg_s)
        for t, value in smooth(segment, cfg.smooth_window_ms)
    }
    frames = {f.t_ms: f.landmarks for f in kp.frames}
    first = cfg.first_phase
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

        if cfg.side == "both_mean":
            left, right = (
                joint_angle(
                    kp, frames[rep.turn_ms], cfg.joint, side, cfg.min_visibility
                )
                for side in ARM
            )
            item["left_deg"] = rounded(left, "deg")
            item["right_deg"] = rounded(right, "deg")
            if left is not None and right is not None:
                item["side_gap_deg"] = rounded(abs(left - right), "deg")
                if item["side_gap_deg"]:
                    larger, smaller = ("left", "right")[:: 1 if left > right else -1]
                    # The side that went less far from where the rep starts.
                    item["short_side"] = (
                        larger if cfg.rep_starts_at == "max" else smaller
                    )

        values = {cfg.faults[0].id: scored["value_deg"]}
        for fault in cfg.faults[1:]:
            values[fault.id] = (
                item["lifting_ms"]  # a phase, already measured above
                if fault.measure == "lifting_ms"
                else rounded(measure(kp, match, fault, rep), fault.unit)
            )
        item["torso_deg"] = next(
            (
                values[f.id]
                for f in cfg.faults
                if f.measure == "trunk" and f.at in ("turn", "change")
            ),
            None,
        )
        item["faults"] = values
        item["flags"] = [
            f.id
            for f in cfg.faults
            if values[f.id] is not None and excess(values[f.id], f) > 0
        ]
        out.append(item)
    return out


def _column(reps: list[dict], key: str) -> list[tuple[int, float]]:
    """(rep_id, value) of the reps where `key` was measured."""
    return [(r["rep_id"], r[key]) for r in reps if r[key] is not None]


def _mean(column: list[tuple[int, float]], unit: str) -> float:
    """Rounded like its unit. A plain loop: sum() compensates floats, Dart does not."""
    total = 0
    for _, value in column:
        total += value
    return rounded(total / len(column), unit)


def _pattern(name, column, *, unit="", side=None, before=None, after=None) -> dict:
    return {
        "id": name,
        "reps": [rep_id for rep_id, _ in column],
        "side": side,
        "from": before,
        "to": after,
        "unit": unit,
    }


def _trend(column: list[tuple[int, float]], unit: str, rules: Coaching):
    """(last third, mean of the first third, mean of the last), or None if too short."""
    if len(column) < rules.min_reps_for_trend:
        return None
    third = len(column) // 3
    last = column[-third:]
    return last, _mean(column[:third], unit), _mean(last, unit)


def _side_shorter(reps: list[dict], cfg: ExerciseConfig, rules: Coaching):
    limit = next((f.limit for f in cfg.faults if f.measure == "side_gap"), None)
    if limit is None:
        return []
    evaluated = _column(reps, "side_gap_deg")
    sides = []
    for side in ARM:
        hits = [
            (r["rep_id"], r["side_gap_deg"])
            for r in reps
            if r["short_side"] == side and r["side_gap_deg"] > limit
        ]
        if (
            len(hits) >= rules.min_side_reps
            and len(hits) / len(evaluated) >= rules.min_side_share
        ):
            sides.append((side, hits))
    if len(sides) != 1:  # alternating sides are not one short side
        return []
    side, hits = sides[0]
    return [
        _pattern("side_shorter", hits, unit="deg", side=side, after=_mean(hits, "deg"))
    ]


def find_patterns(reps: list[dict], cfg: ExerciseConfig, rules: Coaching) -> list[dict]:
    """Patterns over the rep measurements, in the contract's order."""
    columns = {
        f.id: [
            (r["rep_id"], r["faults"][f.id])
            for r in reps
            if r["faults"][f.id] is not None
        ]
        for f in cfg.faults
    }

    growth = {}  # fault id -> its growth pattern
    first = cfg.faults[0]
    sign = 1 if first.flag == "above" else -1
    trend = _trend(_column(reps, "deviation_deg"), "deg", rules)
    if trend:
        last, before, after = trend
        if round(sign * (after - before), 1) >= rules.deviation_change_deg:
            growth[first.id] = _pattern(
                "deviation_grows", last, unit="deg", before=before, after=after
            )
    for fault in cfg.faults[1:]:
        trend = _trend(columns[fault.id], fault.unit, rules)
        if not trend:
            continue
        last, before, after = trend
        if fault.flag == "outside":
            worse = excess(after, fault) - excess(before, fault)
        else:
            worse = after - before if fault.flag == "above" else before - after
        if rounded(worse, fault.unit) >= fault.grows:
            growth[fault.id] = _pattern(
                f"fault_grows.{fault.id}",
                last,
                unit=fault.unit,
                before=before,
                after=after,
            )

    side_shorter = _side_shorter(reps, cfg, rules)

    ranges = []
    trend = _trend(_column(reps, "range_deg"), "deg", rules)
    if trend:
        last, before, after = trend
        if round(before - after, 1) >= rules.range_change_deg:
            ranges.append(
                _pattern("range_shorter", last, unit="deg", before=before, after=after)
            )

    torso = []
    measured = _column(reps, "torso_deg")
    if any(f.twin == "torso_moves" for f in cfg.faults) and len(measured) >= 2:
        mean = _mean(measured, "deg")
        if mean >= rules.torso_change_deg:
            torso.append(_pattern("torso_moves", measured, unit="deg", after=mean))

    tempo = []
    for name, key, limit in (
        ("lowering_brief", "lowering_ms", rules.brief_lowering_ms),
        ("lifting_brief", "lifting_ms", rules.brief_lifting_ms),
    ):
        measured = _column(reps, key)
        if len(measured) >= 2:
            mean = _mean(measured, "ms")
            if mean < limit:
                tempo.append(_pattern(name, measured, unit="ms", after=mean))

    for phase in ("lowering", "lifting"):
        trend = _trend(_column(reps, f"{phase}_ms"), "ms", rules)
        if trend:
            last, before, after = trend
            change = abs(after - before)
            if (
                change >= rules.min_tempo_change_ms
                and change >= rules.tempo_change_ratio * before
            ):
                name = f"{phase}_{'faster' if after < before else 'slower'}"
                tempo.append(
                    _pattern(name, last, unit="ms", before=before, after=after)
                )

    # A fault's twin already tells the same story.
    told = {p["id"] for p in side_shorter + torso + tempo}
    always, some = [], []
    for fault in cfg.faults:
        if fault.twin in told:
            continue
        evaluated = columns[fault.id]
        flagged = [(i, v) for i, v in evaluated if excess(v, fault) > 0]
        if len(evaluated) >= 2 and len(flagged) == len(evaluated):
            name = f"fault_always.{fault.id}"
            always.append(
                _pattern(
                    name, evaluated, unit=fault.unit, after=_mean(evaluated, fault.unit)
                )
            )
        elif (
            rules.min_fault_reps <= len(flagged) < len(evaluated)
            and fault.id not in growth
        ):
            name = f"fault_some.{fault.id}"
            some.append(
                _pattern(
                    name, flagged, unit=fault.unit, after=_mean(flagged, fault.unit)
                )
            )

    out = [
        *side_shorter,
        *always,
        *some,
        # deviation_grows (the first fault), then every fault_grows
        *(growth[f.id] for f in cfg.faults if f.id in growth),
        *ranges,
        *torso,
        *tempo,
    ]

    needed = _MEASURED + (_SIDES if cfg.side == "both_mean" else ())
    if (
        not out
        and len(reps) >= rules.min_reps_for_trend
        and all(r[k] is not None for r in reps for k in needed)
        and all(v is not None for r in reps for v in r["faults"].values())
    ):
        everyone = [(r["rep_id"], None) for r in reps]
        out.append(_pattern("steady", everyone))
    return out


def summarize(kp: Keypoints, match: Match, result: dict, rules: Coaching) -> dict:
    """`result` is movement.feedback's answer for the same match."""
    reps = _measure_reps(kp, match, result, rules)
    return {
        "version": rules.version,
        "reps": reps,
        "patterns": find_patterns(reps, match.config, rules),
    }
