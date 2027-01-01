"""Synthetic sets with independent coaching labels, never derived from the engine.

Run as a module only to rebuild eval/golden/coach_*.json and coaching_labels.json.

Every rep follows a known progress p (0 at rest, 1 at the turn): a linear ramp,
a hold, a linear ramp back and a rest, sampled at 15 fps. Joint angles are linear
in p, so the counter's signal is p smoothed over three samples (200 ms window)
and the labels below come from that alone.

`lower` and `lift` are the times between the 10% bands, in ms. A ramp of N
samples spends N - 2 * (N // 10) of them between the bands, and each ramp is
placed so its first crossing falls on a multiple of 3 (a multiple of 200 ms).
"""

import json
import math
from functools import cache
from pathlib import Path

from analysis.config import load_coaching, load_exercise
from analysis.pose import Frame, Keypoints, Landmark, save_keypoints
from tests.bench_cases import LANDSCAPE, pose

GOLDEN = Path("eval/golden")
LABELS = GOLDEN / "coaching_labels.json"
HIDDEN = Landmark(0, 0, 0, 0)

CURL = "curl_side"
PRESS = "shoulder_press_front"
SQUAT = "squat_side"
BENCH = "bench_side"

# Elbow (knee for the squat) angle at rest, then the default range from there.
ANGLES = {CURL: (165, 125), PRESS: (45, 125), SQUAT: (170, 80), BENCH: (175, 90)}
# The wrist (ankle for the squat) whose loss leaves a sample unobserved.
TRACKED = {CURL: 15, PRESS: 15, SQUAT: 27, BENCH: 15}

# Which label each pattern summarises. Trends compare it with the first reps.
FIELD = {
    "side_shorter": "side_gap_deg",
    "deviation_grows": "deviation_deg",
    "range_shorter": "range_deg",
    "torso_moves": "torso_deg",
    "lowering_brief": "lowering_ms",
    "lifting_brief": "lifting_ms",
    "lowering_faster": "lowering_ms",
    "lowering_slower": "lowering_ms",
    "lifting_faster": "lifting_ms",
    "lifting_slower": "lifting_ms",
}
TRENDS = {"deviation_grows", "range_shorter"} | {
    f"{phase}_{way}"
    for phase in ("lowering", "lifting")
    for way in ("faster", "slower")
}


def reps(count=4, **values):
    """One dict per rep. A list value gives one item per rep."""
    return [
        {k: v[i] if isinstance(v, list) else v for k, v in values.items()}
        for i in range(count)
    ]


def ms(*samples):
    return [round(n * 1000 / 15) for n in samples]


def ramp(crossing_ms):
    n = round(crossing_ms * 15 / 1000)
    return next(N for N in range(1, 99) if N % 10 and N - 2 * (N // 10) == n)


def profile(exercise, specs):
    """Samples as (rep, p, returning) and each rep's (rest, turn, end) indices."""
    first = "lift" if exercise in (CURL, PRESS) else "lower"
    second = "lower" if first == "lift" else "lift"
    track = [(0, 0.0, False)] * 4
    bounds = []

    def ramp_in(i, key, returning):
        spec = specs[i]
        n = ramp(spec.get(key, 1067 if key == "lower" else 533))
        while (len(track) - 1 + n // 10) % 3:
            track.append(track[-1])
        creep = 0.0 if returning else spec.get("creep", 0.0)
        if creep:
            track.extend([(i, creep, False)] * 6)
        for k in range(1, n + 1):
            p = creep + (1 - creep) * k / n
            track.append((i, 1 - p if returning else p, returning))

    for i, spec in enumerate(specs):
        rest = bounds[-1][2] if bounds else 0
        ramp_in(i, first, False)
        turn = len(track) - 1
        track.extend([(i, 1.0, True)] * round(spec.get("hold", 200) * 15 / 1000))
        ramp_in(i, second, True)
        bounds.append((rest, turn, len(track) - 1))
        track.extend([(i, 0.0, True)] * round(spec.get("rest", 200) * 15 / 1000))
    return track, bounds


def curl_points(spec, p):
    """Side view, left arm. The upper arm leans with the torso, then drifts."""
    width, height = LANDSCAPE
    scale = min(width, height) / 100

    def point(z):
        return Landmark(
            0.5 + z.real * scale / width, 0.5 + z.imag * scale / height, 0, 1
        )

    def segment(length, degrees):
        """From the downward vertical, towards positive x."""
        a = math.radians(degrees)
        return length * complex(math.sin(a), math.cos(a))

    lean0 = spec.get("lean0", 0)
    lean = lean0 + (spec.get("lean", lean0) - lean0) * p
    rest, rom = ANGLES[CURL]
    angle = rest - spec.get("range", rom) * p
    upper = spec.get("dev", 4) * p + lean  # the left arm mirrors x, hence + lean
    points = [HIDDEN] * 33
    for side, x in enumerate((-2, 2)):
        shoulder = complex(x, -12)
        points[11 + side] = point(shoulder)
        points[23 + side] = point(shoulder + segment(32, -lean))
    elbow = complex(-2, -12) + segment(16, -upper)
    points[13] = point(elbow)
    points[15] = point(elbow + segment(16, -(upper + 180 - angle)))
    return points


def press_points(spec, p):
    """Front view. The short side stops `dev` degrees below the other elbow."""
    width, height = LANDSCAPE
    scale = min(width, height) / 100
    rest, rom = ANGLES[PRESS]
    points = [HIDDEN] * 33
    for side, (name, sign) in enumerate((("left", -1), ("right", 1))):

        def point(x, y):
            return Landmark(0.5 + x * scale / width, 0.5 + y * scale / height, 0, 1)

        def extend(x, y, degrees, sign=sign):
            a = math.radians(degrees)
            return x + sign * 16 * math.sin(a), y + 16 * math.cos(a)

        gap = spec.get("dev", 0) if spec.get("short", "left") == name else 0
        angle = rest + (spec.get("range", rom) - gap) * p
        upper = 45 + 135 * p
        elbow = extend(sign * 12, 0, upper)
        points[11 + side] = point(sign * 12, 0)
        points[23 + side] = point(sign * 12, 32)
        points[13 + side] = point(*elbow)
        points[15 + side] = point(*extend(*elbow, upper + 180 - angle))
    return points


def squat_points(spec, p):
    """Side view, left leg, in a square frame. `lean` is the torso at the turn."""
    rest, rom = ANGLES[SQUAT]
    phi = math.radians(180 - rest + spec.get("range", rom) * p) / 2
    lean = math.radians(5 + (spec.get("lean", 30) - 5) * p)
    length, torso = 0.21, 0.25
    hip = 0.9 - 2 * length * math.cos(phi)
    points = [HIDDEN] * 33
    for side, x in enumerate((0, 0.04)):  # the hip is under the left shoulder
        points[11 + side] = Landmark(
            0.5 + x + torso * math.sin(lean), hip - torso * math.cos(lean), 0, 1
        )
    points[23] = Landmark(0.5, hip, 0, 1)
    points[25] = Landmark(
        0.5 + length * math.sin(phi), 0.9 - length * math.cos(phi), 0, 1
    )
    points[27] = Landmark(0.5, 0.9, 0, 1)
    return points


def keypoints(exercise, specs, track, hidden):
    # Bench return drift: the wrist direction at each high point, alternating
    # sides of the vertical so it never wanders far.
    tops = [0]
    for i, spec in enumerate(specs):
        tops.append(tops[-1] + (-1) ** i * spec.get("dev", 0))
    size = (720, 720) if exercise == SQUAT else LANDSCAPE
    frames = []
    for n, (i, p, returning) in enumerate(track):
        spec = specs[i]
        if exercise == BENCH:
            points = pose(
                p,
                tops[i + returning] * (1 - p),
                size=size,
                mirror=False,
                control=None,
                rom=spec.get("range", ANGLES[BENCH][1]),
            )
        else:
            build = {CURL: curl_points, PRESS: press_points, SQUAT: squat_points}
            points = build[exercise](spec, p)
        if n in hidden:
            points[TRACKED[exercise]] = HIDDEN
        frames.append(Frame(round(n * 1000 / 15), points))
    return Keypoints("coach.mp4", *size, frames[-1].t_ms, frames)


def rep_label(exercise, spec, i):
    """Degrees straight from the generator's parameters."""
    rest, rom = ANGLES[exercise]
    rom = spec.get("range", rom)
    label = dict.fromkeys(
        (
            "rep_id",
            "lowering_ms",
            "lifting_ms",
            "hold_ms",
            "range_deg",
            "deviation_deg",
            "left_deg",
            "right_deg",
            "side_gap_deg",
            "short_side",
            "torso_deg",
        )
    )
    label.update(rep_id=i + 1, range_deg=rom)
    if exercise == PRESS:
        gap, short = spec.get("dev", 0), spec.get("short", "left")
        label.update(
            # The recognised signal is the mean of both elbows.
            range_deg=rom - gap / 2,
            deviation_deg=gap,
            left_deg=rest + rom - (gap if short == "left" else 0),
            right_deg=rest + rom - (gap if short == "right" else 0),
            side_gap_deg=gap,
            short_side=short if gap else None,
        )
    elif exercise == CURL:
        lean0 = spec.get("lean0", 0)
        label.update(
            deviation_deg=spec.get("dev", 4),
            torso_deg=abs(spec.get("lean", lean0) - lean0),
        )
    elif exercise == SQUAT:
        label.update(deviation_deg=rest - rom, torso_deg=spec.get("lean", 30))
    else:
        label.update(deviation_deg=spec.get("dev", 0))
    label = {
        k: round(float(v), 1) if k.endswith("_deg") and v is not None else v
        for k, v in label.items()
    }
    # In card order.
    if exercise == PRESS:
        turn = rest + rom - spec.get("dev", 0) / 2
        values = (spec.get("dev", 0), turn, 0)  # symmetric torso: no lateral lean
    elif exercise == CURL:
        values = (spec.get("dev", 4), label["torso_deg"], rom)
    elif exercise == SQUAT:
        values = (rest - rom, spec.get("lean", 30), rest)
    else:
        values = (spec.get("dev", 0), rest - rom, rest)
    faults = card(exercise).faults
    label["faults"] = {
        f.id: round(float(v), 1) for f, v in zip(faults, values, strict=True)
    }
    label["flags"] = flags(card(exercise), label["faults"])
    return label


@cache
def card(exercise):
    return load_exercise(exercise)


def past(fault, value):
    """How far a rounded value is beyond its limit, in the flag's direction."""
    if fault.flag == "outside":
        low, high = fault.limit
        return max(low - value, value - high, 0)
    return value - fault.limit if fault.flag == "above" else fault.limit - value


def flags(config, values):
    return [
        f.id
        for f in config.faults
        if values[f.id] is not None and past(f, values[f.id]) > 0
    ]


DIGITS = {"deg": 1, "ratio": 2, "ms": 0, "": 0}


def rounded(value, unit):
    return round(value) if unit == "ms" else round(value, DIGITS[unit])


def contract_patterns(config, labels):
    """The pattern table of the contract, applied to labels. Not the engine."""
    rules = load_coaching()
    everyone = [r["rep_id"] for r in labels]

    def pattern_of(id_, reps, to=None, unit="", frm=None, side=None):
        return {
            "id": id_,
            "reps": reps,
            "side": side,
            "from": frm,
            "to": to,
            "unit": unit,
        }

    def mean(values, unit):
        return rounded(sum(values) / len(values), unit)

    def known(key):
        return {r["rep_id"]: r[key] for r in labels if r[key] is not None}

    def thirds(values, unit):
        """Reps of the last third and the first and last means, or None."""
        if len(values) < rules.min_reps_for_trend:
            return None
        k = max(1, len(values) // 3)
        items = list(values.values())
        return list(values)[-k:], mean(items[:k], unit), mean(items[-k:], unit)

    found = {}  # id -> pattern
    gap = next((f for f in config.faults if f.measure == "side_gap"), None)
    if gap:
        gaps = [r for r in labels if r["side_gap_deg"] is not None]
        sides = {
            side: [
                r
                for r in labels
                if r["short_side"] == side and r["side_gap_deg"] > gap.limit
            ]
            for side in ("left", "right")
        }
        sides = {
            side: reps
            for side, reps in sides.items()
            if len(reps) >= rules.min_side_reps
            and len(reps) >= rules.min_side_share * len(gaps)
        }
        if len(sides) == 1:
            ((side, reps),) = sides.items()
            found["side_shorter"] = pattern_of(
                "side_shorter",
                [r["rep_id"] for r in reps],
                mean([r["side_gap_deg"] for r in reps], "deg"),
                "deg",
                side=side,
            )

    trend = thirds(known("range_deg"), "deg")
    if trend and round(trend[1] - trend[2], 1) >= rules.range_change_deg:
        reps, frm, to = trend
        found["range_shorter"] = pattern_of("range_shorter", reps, to, "deg", frm)
    torso = known("torso_deg")
    if any(f.twin == "torso_moves" for f in config.faults) and len(torso) >= 2:
        to = mean(torso.values(), "deg")
        if to >= rules.torso_change_deg:
            found["torso_moves"] = pattern_of("torso_moves", list(torso), to, "deg")
    for phase, brief in (
        ("lowering", rules.brief_lowering_ms),
        ("lifting", rules.brief_lifting_ms),
    ):
        values = known(phase + "_ms")
        if len(values) >= 2 and mean(values.values(), "ms") < brief:
            found[phase + "_brief"] = pattern_of(
                phase + "_brief", list(values), mean(values.values(), "ms"), "ms"
            )
        trend = thirds(values, "ms")
        if trend:
            reps, frm, to = trend
            least = max(rules.min_tempo_change_ms, rules.tempo_change_ratio * frm)
            if abs(to - frm) >= least:
                id_ = phase + ("_slower" if to > frm else "_faster")
                found[id_] = pattern_of(id_, reps, to, "ms", frm)

    always, some, grows = [], [], {}
    for i, fault in enumerate(config.faults):
        values = {
            r["rep_id"]: r["faults"][fault.id]
            for r in labels
            if r["faults"][fault.id] is not None
        }
        bad = [r["rep_id"] for r in labels if fault.id in r["flags"]]
        trend = thirds(values, fault.unit)
        if trend:
            reps, frm, to = trend
            if fault.flag == "outside":
                low, high = fault.limit
                worse = max(low - to, to - high, 0) - max(low - frm, frm - high, 0)
            else:
                worse = to - frm if fault.flag == "above" else frm - to
            least = rules.deviation_change_deg if i == 0 else fault.grows
            if round(worse, DIGITS[fault.unit]) >= least:
                id_ = "deviation_grows" if i == 0 else f"fault_grows.{fault.id}"
                grows[i] = pattern_of(id_, reps, to, fault.unit, frm)
        if fault.twin in found or len(bad) < 2:
            continue
        if len(bad) == len(values):
            always.append(
                pattern_of(
                    f"fault_always.{fault.id}",
                    bad,
                    mean(values.values(), fault.unit),
                    fault.unit,
                )
            )
        elif len(bad) >= rules.min_fault_reps and i not in grows:
            some.append(
                pattern_of(
                    f"fault_some.{fault.id}",
                    bad,
                    mean([values[r] for r in bad], fault.unit),
                    fault.unit,
                )
            )

    def pick(*ids):
        return [found[i] for i in ids if i in found]

    out = [
        *pick("side_shorter"),
        *always,
        *some,
        *[grows[i] for i in (0,) if i in grows],
        *[grows[i] for i in (1, 2) if i in grows],
        *pick("range_shorter", "torso_moves", "lowering_brief", "lifting_brief"),
        *pick("lowering_faster", "lowering_slower"),
        *pick("lifting_faster", "lifting_slower"),
    ]
    measured = ["lowering_ms", "lifting_ms", "hold_ms", "range_deg"]
    if config.side == "both_mean":
        measured += ["left_deg", "right_deg", "side_gap_deg"]
    if (
        not out
        and len(labels) >= rules.min_reps_for_trend
        and all(r[k] is not None for r in labels for k in measured)
        and all(v is not None for r in labels for v in r["faults"].values())
    ):
        out = [pattern_of("steady", everyone)]
    return out


def phases(q, rest, turn, end):
    """The 10% band crossings (a, b) of both phases, on the smoothed progress."""
    a = max(i for i in range(rest, turn + 1) if q[i] <= 0.1)
    b = next(i for i in range(a + 1, len(q)) if q[i] >= 0.9)
    c = max(i for i in range(turn, end + 1) if q[i] >= 0.9)
    d = next(i for i in range(c + 1, len(q)) if q[i] <= 0.1)
    return (a, b), (c, d)


def build(exercise, specs, expected, hide=()):
    track, bounds = profile(exercise, specs)
    p = [s[1] for s in track]
    q = [sum(w) / len(w) for i in range(len(p)) if (w := p[max(0, i - 1) : i + 2])]
    # A sample on the edge of a band would leave the label to rounding noise.
    assert all(abs(v - 0.1) > 0.002 and abs(v - 0.9) > 0.002 for v in q)
    crossings = [phases(q, *b) for b in bounds]
    # hide: (rep number, "first" or "second" phase, 0 for a or 1 for b)
    hidden = {
        crossings[rep - 1][phase == "second"][end]: (rep, phase)
        for rep, phase, end in hide
    }
    first, second = "lifting", "lowering"
    if exercise in (SQUAT, BENCH):
        first, second = second, first

    def t(i):
        return round(i * 1000 / 15)

    labels = []
    for i, (spec, ((a, b), (c, d))) in enumerate(zip(specs, crossings, strict=True)):
        label = rep_label(exercise, spec, i)
        lost = {phase for rep, phase in hidden.values() if rep == i + 1}
        label[first + "_ms"] = None if "first" in lost else t(b) - t(a)
        label[second + "_ms"] = None if "second" in lost else t(d) - t(c)
        label["hold_ms"] = None if lost else t(c) - t(b)
        labels.append(label)
    kp = keypoints(exercise, specs, track, hidden)
    written = {p["id"]: p for p in (pattern(labels, *e) for e in expected)}
    merged = contract_patterns(card(exercise), labels)
    ids = [p["id"] for p in merged]
    # The contract table must agree with every hand-written pattern. Only
    # `steady` may go, when a new fault contradicts it.
    old = [i for i in ids if not i.startswith("fault_")]
    assert old == [i for i in written if i != "steady" or "steady" in ids], (
        exercise,
        specs,
        ids,
    )
    return kp, {
        "exercise": exercise,
        "reps": labels,
        "patterns": [written.get(p["id"], p) for p in merged],
    }


def pattern(labels, id_, rep_ids=None, side=None):
    """Which patterns fire is written by hand per case; only the means are computed."""
    rep_ids = rep_ids or [r["rep_id"] for r in labels]
    result = {
        "id": id_,
        "reps": rep_ids,
        "side": side,
        "from": None,
        "to": None,
        "unit": "",
    }
    if id_ == "steady":
        return result
    key = FIELD[id_]
    values = {r["rep_id"]: r[key] for r in labels if r[key] is not None}

    def mean(items):
        average = sum(items) / len(items)
        return round(average) if key.endswith("_ms") else round(average, 1)

    result["unit"] = "ms" if key.endswith("_ms") else "deg"
    result["to"] = mean([values[i] for i in rep_ids])
    if id_ in TRENDS:
        result["from"] = mean(list(values.values())[: len(rep_ids)])
    return result


STEADY = [("steady",)]


def demos():
    yield (
        "coach_curl_side",
        CURL,
        reps(
            6,
            lower=1133,
            lift=867,
            dev=[4, 5, 8, 14, 19, 22],
            lean=[8, 9, 12, 20, 24, 26],
        ),
        [("deviation_grows", [5, 6]), ("torso_moves",)],
    )
    yield (
        "coach_shoulder_press_front",
        PRESS,
        reps(
            6,
            lower=ms(27, 25, 22, 18, 17, 15),
            lift=867,
            dev=[2, 3, 3, 18, 20, 22],
        ),
        [
            ("side_shorter", [4, 5, 6], "left"),
            # The press deviation is the side gap, so it grows with it.
            ("deviation_grows", [5, 6]),
            ("lowering_faster", [5, 6]),
        ],
    )
    yield (
        "coach_squat_side",
        SQUAT,
        reps(6, lower=1400, lift=1000, range=[85, 83, 78, 72, 64, 60]),
        # The squat deviation is the knee angle at the bottom.
        [("deviation_grows", [5, 6]), ("range_shorter", [5, 6])],
    )
    yield (
        "coach_bench_side",
        BENCH,
        reps(6, lower=667, lift=400, dev=[2, 3, 5, 9, 12, 14]),
        [("deviation_grows", [5, 6]), ("lowering_brief",), ("lifting_brief",)],
    )


# `steady` is gone from two cases below because a version 2 fault contradicts it:
# - coach_press_alternating: every rep has a 20 degree side gap, above
#   uneven_extension's 15, so fault_always.uneven_extension (neither side reaches
#   the share that would let side_shorter, its twin, replace it).
# - coach_limit_share_below: reps 2 and 4 of 5 are past that limit, so
#   fault_some.uneven_extension.
def per_exercise():
    """Even, fast, tempo trend, three reps, long pauses and a lost crossing."""
    trends = {
        "curl": (CURL, {"lower": ms(24, 24, 16, 16)}, "lowering_faster"),
        "press": (PRESS, {"lift": ms(10, 10, 16, 16)}, "lifting_slower"),
        "squat": (SQUAT, {"lower": ms(16, 16, 24, 24)}, "lowering_slower"),
        "bench": (BENCH, {"lift": ms(16, 16, 10, 10)}, "lifting_faster"),
    }
    # Changes big enough to be trends, were there four reps.
    changing = {
        CURL: {"dev": [3, 10, 20], "range": [125, 110, 100]},
        PRESS: {"dev": [2, 10, 14]},
        SQUAT: {"range": [85, 75, 60]},
        BENCH: {"dev": [2, 10, 20]},
    }
    for short, (exercise, tempo, trend) in trends.items():
        name = f"coach_{short}_"
        yield name + "even", exercise, reps(), STEADY
        yield (
            name + "fast",
            exercise,
            reps(lower=600, lift=400),
            [("lowering_brief",), ("lifting_brief",)],
        )
        yield name + "trend", exercise, reps(**tempo), [(trend, [4])]
        yield (
            name + "three",
            exercise,
            reps(3, lower=ms(24, 20, 16), **changing[exercise]),
            [],
        )
        pauses = [200, 200, 1200, 1200]
        yield name + "pause", exercise, reps(hold=pauses, rest=pauses), STEADY
        # Rep 2 loses the start of its first phase, rep 3 the end of its second.
        # The longer lift keeps every crossing away from the ramp ends.
        lost = [(2, "first", 0), (3, "second", 1)]
        yield name + "hidden", exercise, reps(lift=667), [], lost


def press_sides():
    yield (
        "coach_press_right",
        PRESS,
        reps(dev=20, short="right"),
        [("side_shorter", None, "right")],
    )
    # Both sides reach two of four reps, so neither is reported.
    yield (
        "coach_press_alternating",
        PRESS,
        reps(dev=20, short=["left", "right", "left", "right"]),
        STEADY,
    )


def limits():
    """Just below, at and just above each limit of coaching.yaml."""
    # Range, deviation, torso and both brief phases, independent in one curl.
    # The lean starts behind the vertical: the change is signed.
    for name, drop, rise, torso, lower, lift, expected in (
        (
            "below",
            11.9,
            7.9,
            14.9,
            933,
            467,
            [("lowering_brief",), ("lifting_brief",)],
        ),
        ("at", 12, 8, 15, 1000, ms(7, 8, 8, 7), None),
        ("above", 12.1, 8.1, 15.1, 1067, 533, None),
    ):
        yield (
            "coach_limit_" + name,
            CURL,
            reps(
                range=[125, 125, 125, 125 - drop],
                dev=[4, 4, 4, 4 + rise],
                lean0=-7,
                lean=-7 + torso,
                lower=lower,
                lift=lift,
            ),
            expected
            or [("deviation_grows", [4]), ("range_shorter", [4]), ("torso_moves",)],
        )
    # Lowering tests the ratio (30% of 1000 ms), lifting the 200 ms floor.
    for name, lower, lift, expected in (
        ("below", (19, 19), 7, []),
        ("at", (19, 20), 8, ["lowering_slower", "lifting_slower"]),
        ("above", (20, 20), 9, ["lowering_slower", "lifting_slower"]),
    ):
        yield (
            "coach_limit_tempo_" + name,
            CURL,
            reps(
                6,
                lower=ms(15, 15, 15, 15, *lower),
                lift=ms(5, 5, 13, 13, lift, lift),
            ),
            [(id_, [5, 6]) for id_ in expected] or STEADY,
        )
    # Three reps are below min_reps_for_trend and four are at it.
    yield (
        "coach_limit_trend_five",
        CURL,
        reps(5, lower=ms(16, 16, 16, 24, 24)),
        [("lowering_slower", [5])],
    )
    # One measured rep: too few for a brief phase or a moving torso.
    yield "coach_curl_one", CURL, reps(1, lower=600, lift=400, lean=20), []
    # A step short of the 10% band stays outside the lift; one past it counts.
    yield (
        "coach_limit_band",
        CURL,
        reps(lift=667, creep=[0.06, 0.14, 0.14, 0.06]),
        STEADY,
    )
    # experiment.threshold_deg is strict.
    for name, gap, expected in (
        ("below", 14.8, []),
        ("at", 15, []),
        ("above", 15.2, [("side_shorter", None, "left")]),
    ):
        yield "coach_limit_gap_" + name, PRESS, reps(2, dev=gap), expected
    # min_side_reps, always with at least half of the reps.
    for name, gaps, expected in (
        ("below", [20, 0], []),
        ("at", [20, 20], [("side_shorter", [1, 2], "left")]),
        ("above", [20, 20, 20], [("side_shorter", [1, 2, 3], "left")]),
    ):
        yield "coach_limit_count_" + name, PRESS, reps(len(gaps), dev=gaps), expected
    # min_side_share, always with at least two short reps.
    for name, gaps, expected in (
        ("below", [0, 20, 0, 20, 0], STEADY),
        ("at", [0, 20, 0, 20, 20, 0], [("side_shorter", [2, 4, 5], "left")]),
        ("above", [0, 20, 20, 20, 0], [("side_shorter", [2, 3, 4], "left")]),
    ):
        yield "coach_limit_share_" + name, PRESS, reps(len(gaps), dev=gaps), expected


def coaching_cases():
    """Yield (name, keypoints, label)."""
    for part in (demos, per_exercise, press_sides, limits):
        for name, *case in part():
            yield name, *build(*case)


def write(directory=GOLDEN):
    labels = {}
    for name, kp, label in coaching_cases():
        save_keypoints(
            Keypoints(name + ".mp4", kp.width, kp.height, kp.duration_ms, kp.frames),
            directory / (name + ".json"),
        )
        labels[name] = label
    (directory / LABELS.name).write_text(
        json.dumps(
            {"source": "synthetic profiles, engine not used", "cases": labels},
            indent=1,
        )
        + "\n",
        encoding="utf-8",
        newline="\n",
    )


if __name__ == "__main__":
    write()
