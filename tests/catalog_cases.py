"""Synthetic sets for all 16 cards, labelled from the generator's parameters only.

Run as a module to rebuild eval/golden/cat_*.json, the twelve coach_*.json demos
of the newer exercises and catalog_labels.json. The engine is never used.

A figure is a chain of joint angles in pixels (y grows downwards, directions are
degrees from the upward vertical towards +x). Every parameter has a value at each
rest (one more than the reps: neighbours share it) and one at each turn, and is
linear in the rep's progress p, sampled with the timing of coaching_cases.
`check` measures the drawn points again with its own formulas, so a figure that
does not show its parameters cannot produce a label.

Names: cat_<exercise>_<fault> is the fault in the whole set (saved to disk),
_grows_, _some_ (two of five reps) and _limit_ vary it.
"""

import json
import math
from functools import cache

from analysis.config import EXERCISES, UNITS
from analysis.pose import Frame, Keypoints, Landmark, save_keypoints
from tests.coaching_cases import (
    GOLDEN,
    HIDDEN,
    card,
    contract_patterns,
    flags,
    ms,
    past,
    profile,
    rounded,
)

LABELS = GOLDEN / "catalog_labels.json"
LANDSCAPE = (1280, 720)
VERTICAL = (720, 1280)
UNIT_PX = 360
TORSO, UPPER, FORE, THIGH, SHANK = (UNIT_PX * k for k in (0.50, 0.30, 0.27, 0.45, 0.45))
ORIGINAL = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")
NEW = tuple(e for e in EXERCISES if e not in ORIGINAL)
FRONT = ("shoulder_press_front", "pull_up", "pulldown", "lateral_raise")
PRESSES = ("bench_side", "incline_press")

# (value at rest, value at the turn) of the correct movement.
DEFAULTS = {
    "curl_side": {"elbow": (150, 45), "armpit": (0, 4), "trunk": (0, 0)},
    "shoulder_press_front": {"elbow": (45, 170), "lateral": (0, 0)},
    "squat_side": {"knee": (170, 90), "trunk": (5, 30)},
    "bench_side": {"elbow": (168, 85), "dir": (0, 0)},
    "incline_press": {"elbow": (168, 85), "dir": (0, 0)},
    "push_up": {"elbow": (172, 80), "bend": (0, 0)},
    "pull_up": {"elbow": (168, 60)},
    "row": {"elbow": (170, 70), "trunk": (60, 60), "knee": (150, 150)},
    "pulldown": {"elbow": (165, 65), "lateral": (0, 0)},
    "deadlift": {"hip": (70, 176), "trunk": (65, 2), "bar": (0.15, 0.15)},
    "lunge": {"knee": (170, 85), "back": (170, 85), "trunk": (5, 8)},
    "hip_thrust": {"hip": (121, 175), "knee": (75, 90)},
    "lateral_raise": {"armpit": (15, 90), "elbow": (160, 160)},
    "triceps_pushdown": {"elbow": (80, 170), "armpit": (8, 8), "trunk": (10, 10)},
    "crunch": {"hip": (130, 102), "hip_height": (0, 0)},
    "leg_raise": {"hip": (175, 90), "knee": (172, 172)},
}

# Where a rest differs from the next one, the good and faulty amplitudes stay
# within a quarter of each other, so both readings of the 10% band agree.
# fault -> (how the generator sets it, faulty value, value on the way there)
FAULTS = {
    "curl_side": {
        "upper_arm_drift": (("change", "armpit", 1), 30, 18),
        "torso_swing": (("change", "trunk", 1), 24, 12),
        "short_range": (("range_rest", "elbow", 1), 85, 100),
    },
    "shoulder_press_front": {
        "uneven_extension": (("gap",), 24, 12),
        "incomplete_extension": (("turn", "elbow"), 135, 155),
        "lateral_lean": (("turn", "lateral"), 18, 9),
    },
    "squat_side": {
        "short_squat": (("turn", "knee"), 124, 105),
        "torso_lean": (("turn", "trunk"), 62, 48),
        "incomplete_rise": (("rest", "knee"), 155, 162),
    },
    "bench_side": {
        "bench_return_drift": (("drift",), 20, 11),
        "short_range": (("turn", "elbow"), 105, 96),
        "incomplete_extension": (("rest", "elbow"), 153, 161),
    },
    "incline_press": {
        "wrist_return_drift": (("drift",), 20, 11),
        "short_range": (("turn", "elbow"), 105, 96),
        "incomplete_extension": (("rest", "elbow"), 153, 161),
    },
    "push_up": {
        "hip_sag": (("bend", 1), 28, 17),
        "hip_pike": (("bend", -1), 32, 22),
        "shallow_depth": (("turn", "elbow"), 115, 96),
    },
    "pull_up": {
        "short_pull": (("turn", "elbow"), 95, 72),
        "incomplete_hang": (("rest", "elbow"), 147, 156),
        "uneven_pull": (("gap",), 26, 12),
    },
    "row": {
        "torso_rise": (("change", "trunk", -1), 26, 14),
        "short_pull": (("turn", "elbow"), 118, 96),
        "knee_drive": (("change", "knee", 1), 26, 12),
    },
    "pulldown": {
        "uneven_pull": (("gap",), 26, 12),
        "short_pull": (("turn", "elbow"), 106, 82),
        "lateral_lean": (("turn", "lateral"), 18, 9),
    },
    "deadlift": {
        "hips_rise_first": (("extra", "rise", 0), 20, 12),
        "incomplete_lockout": (("turn", "hip"), 150, 167),
        "bar_away": (("extra", "reach", 0.15), 0.55, 0.40),
    },
    "lunge": {
        "shallow_lunge": (("knees",), 122, 105),
        "torso_lean": (("turn", "trunk"), 40, 22),
        "incomplete_rise": (("rests", "knee", "back"), 154, 159),
    },
    "hip_thrust": {
        "incomplete_extension": (("turn", "hip"), 150, 162),
        "short_range": (("range_rest", "hip", -1), 44, 50),
        "foot_position": (("turn", "knee"), 126, 112),
    },
    "lateral_raise": {
        "uneven_raise": (("gap",), 26, 12),
        "raise_height": (("turn", "armpit"), 126, 112),
        "bent_elbows": (("turn", "elbow"), 112, 135),
    },
    "triceps_pushdown": {
        "elbow_drift": (("change", "armpit", 1), 26, 14),
        "incomplete_extension": (("turn", "elbow"), 138, 158),
        "torso_swing": (("change", "trunk", 1), 22, 9),
    },
    "crunch": {
        "short_range": (("range_turn", "hip"), 15, 22),
        "hip_lift": (("turn", "hip_height"), 0.24, 0.13),
        "rushed": (("lift",), 533, 667),
    },
    "leg_raise": {
        "short_raise": (("turn", "hip"), 126, 112),
        "bent_knees": (("turn", "knee"), 128, 153),
        "rushed": (("lift",), 533, 667),
    },
}

# One landmark lost for one frame: (moment, rep, points, faults that become
# null). "turn" and "end" are that rep's frame, "start" the recording's first,
# "crossing" the sample that starts the first phase. Every rep still counts.
HIDE = {
    "curl_side": ("crossing", 2, (15,), []),
    "shoulder_press_front": ("crossing", 2, (15,), []),
    "squat_side": ("crossing", 2, (27,), []),
    "bench_side": ("start", 1, (15,), ["bench_return_drift"]),
    "incline_press": ("start", 1, (15,), ["wrist_return_drift"]),
    "push_up": ("turn", 2, (27,), ["hip_sag", "hip_pike"]),
    "pull_up": ("end", 5, (13,), ["incomplete_hang"]),
    "row": ("turn", 2, (27,), ["knee_drive"]),
    "pulldown": ("turn", 2, (15,), ["uneven_pull", "short_pull"]),
    "deadlift": ("turn", 2, (15,), ["bar_away"]),
    "lunge": ("turn", 2, (28,), ["shallow_lunge"]),
    "hip_thrust": ("turn", 2, (27,), ["foot_position"]),
    "lateral_raise": ("turn", 2, (15,), ["bent_elbows"]),
    "triceps_pushdown": ("turn", 2, (15,), ["incomplete_extension"]),
    "crunch": ("crossing", 2, (25,), ["rushed"]),
    "leg_raise": ("turn", 2, (27,), ["bent_knees"]),
}
# Where one lost frame cannot take a single fault and keep the rep: these
# families need the shoulders, hips and analysed limb at start, turn and end,
# and all three faults are read there. The case loses a tempo crossing instead.
NO_FAULT_TO_LOSE = ("curl_side", "shoulder_press_front", "squat_side")

# The fault across the whole demo, and the one that grows.
DEMOS = {
    "incline_press": ("incomplete_extension", "wrist_return_drift"),
    "push_up": ("hip_sag", "shallow_depth"),
    "pull_up": ("short_pull", "uneven_pull"),
    "row": ("torso_rise", "short_pull"),
    "pulldown": ("short_pull", "lateral_lean"),
    "deadlift": ("incomplete_lockout", "hips_rise_first"),
    "lunge": ("torso_lean", "shallow_lunge"),
    "hip_thrust": ("foot_position", "short_range"),
    "lateral_raise": ("bent_elbows", "raise_height"),
    "triceps_pushdown": ("incomplete_extension", "elbow_drift"),
    "crunch": ("hip_lift", "short_range"),
    "leg_raise": ("short_raise", "bent_knees"),
}


# --- Figures ---------------------------------------------------------------


def to(degrees, length=1.0):
    """A vector `degrees` from the upward vertical, clockwise on screen."""
    a = math.radians(degrees)
    return length * complex(math.sin(a), -math.cos(a))


def arm(shoulder, aim, elbow_angle, turn, upper=UPPER, fore=FORE):
    """Elbow and wrist, the wrist seen from the shoulder in direction `aim`."""
    reach = math.sqrt(
        upper**2 + fore**2 - 2 * upper * fore * math.cos(math.radians(elbow_angle))
    )
    at_shoulder = math.degrees(
        math.acos(min(1, (upper**2 + reach**2 - fore**2) / (2 * upper * reach)))
    )
    return shoulder + to(aim + turn * at_shoulder, upper), shoulder + to(aim, reach)


def feet(points, ankle, side=0):
    points[29 + side] = ankle + complex(-12, 10)
    points[31 + side] = ankle + complex(45, 12)


def torso(points, shoulder, hip, width):
    """A side view: both shoulders and hips, the far one `width` torsos away."""
    far = complex(width * TORSO, 0)
    points.update({11: shoulder, 12: shoulder + far, 23: hip, 24: hip + far})


def curl(v, width):
    hip, points = complex(0, 40), {}
    shoulder = hip + to(v["trunk"], TORSO)
    torso(points, shoulder, hip, width)
    # Arms as long as in the older curl figure. The elbow drifts backwards.
    upper = 180 + v["trunk"] + v["armpit"]
    elbow = shoulder + to(upper, TORSO / 2)
    points[13] = elbow
    points[15] = elbow + to(upper - (180 - v["elbow"]), TORSO / 2)
    points[25] = hip + to(180, THIGH)
    points[27] = points[25] + to(180, SHANK)
    feet(points, points[27])
    return points


def triceps(v, width):
    hip, points = complex(0, 40), {}
    shoulder = hip + to(v["trunk"], TORSO)
    torso(points, shoulder, hip, width)
    upper = 180 + v["trunk"] - v["armpit"]
    points[13] = shoulder + to(upper, UPPER)
    points[15] = points[13] + to(upper - (180 - v["elbow"]), FORE)
    points[25] = hip + to(180, THIGH)
    points[27] = points[25] + to(180, SHANK)
    feet(points, points[27])
    return points


def squat(v, width):
    ankle, points = complex(0, 250), {}
    phi = (180 - v["knee"]) / 2
    points[27] = ankle
    points[25] = ankle + to(phi, SHANK)
    hip = points[25] + to(-phi, THIGH)
    torso(points, hip + to(v["trunk"], TORSO), hip, width)
    feet(points, ankle)
    return points


def row(v, width):
    ankle, points = complex(0, 250), {}
    bent = 180 - v["knee"]
    points[27] = ankle
    points[25] = ankle + to(bent / 3, SHANK)
    hip = points[25] + to(-bent * 2 / 3, THIGH)
    shoulder = hip + to(v["trunk"], TORSO)
    torso(points, shoulder, hip, width)
    points[13], points[15] = arm(shoulder, 180, v["elbow"], 1)
    feet(points, ankle)
    return points


def to_segment(p, a, b):
    t = ((p - a) * (b - a).conjugate()).real / abs(b - a) ** 2
    return abs(p - a - min(1, max(0, t)) * (b - a))


def ahead_of(segments, y, distance):
    """The frontmost point at height y that far from the nearer segment."""

    def gap(x):
        return min(to_segment(complex(x, y), a, b) for a, b in segments)

    high = max(p.real for segment in segments for p in segment) + distance + 1
    low = high
    while gap(low) > distance and low > high - 600:  # step below 2 * distance
        low -= 0.5
    if gap(low) > distance:
        raise AssertionError("the hands are off the leg's height")
    for _ in range(50):
        middle = (low + high) / 2
        low, high = (low, middle) if gap(middle) > distance else (middle, high)
    return complex(high, y)


def deadlift(v, width):
    ankle, points = complex(0, 250), {}
    points[27] = ankle
    points[25] = ankle + to(15 * (1 - v["progress"]), SHANK)
    hip = points[25] - to(v["trunk"] + v["hip"], THIGH)
    shoulder = hip + to(v["trunk"], TORSO)
    torso(points, shoulder, hip, width)
    # The hands hang at arm's length, `bar` torsos in front of the leg.
    y = shoulder.imag + UPPER + FORE
    leg = (hip, points[25]), (points[25], ankle)
    points[15] = ahead_of(leg, y, max(0.3, v["bar"] * TORSO))  # 0.3 px: touching
    points[13] = (shoulder + points[15]) / 2
    feet(points, ankle)
    return points


def lunge(v, width):
    points = {}
    front = int(v["front"] == "right")
    front_knee, back_knee = v["knee"], v["back"]

    def leg(thigh, knee_angle):
        shank = thigh - (180 - knee_angle)
        knee = to(180 - thigh, THIGH)
        return knee, knee + to(180 - shank, SHANK)

    thigh = (front_knee - 90) * 0.15 + 180 - front_knee
    knee, ankle = leg(thigh, front_knee)
    hip = complex(100, 250) - ankle
    torso(points, hip + to(v["trunk"], TORSO), hip, width)
    back = leg(-18 * (back_knee - 90) / 80, back_knee)
    for side, chain in ((front, (knee, ankle)), (1 - front, back)):
        points[25 + side], points[27 + side] = (points[23 + side] + p for p in chain)
        feet(points, points[27 + side], side)
    return points


def hip_thrust(v, width):
    ankle, points = complex(100, 250), {}
    knee = ankle + to(0, SHANK)
    hip = knee + to(180 + v["knee"], THIGH)
    shoulder = hip + to(v["knee"] - v["hip"], TORSO)
    torso(points, shoulder, hip, width)
    points[25], points[27] = knee, ankle
    points[13] = shoulder + to(100, UPPER)
    points[15] = points[13] + to(100, FORE)
    feet(points, ankle)
    return points


def crunch(v, width):
    floor, points = complex(0, 100), {}
    knee = floor + to(40, THIGH)
    ankle = complex(knee.real + math.sqrt(SHANK**2 - (THIGH * 0.766) ** 2), 100)
    hip = floor + complex(0, -v["hip_height"] * TORSO)
    toward = (knee - hip) / abs(knee - hip)
    a = math.radians(v["hip"])
    shoulder = hip + TORSO * toward * complex(math.cos(a), -math.sin(a))
    torso(points, shoulder, hip, width)
    points[25], points[27] = knee, ankle
    points[13] = shoulder + to(60, UPPER / 2)
    points[15] = shoulder + to(-60, FORE / 2)
    feet(points, ankle)
    return points


def leg_raise(v, width):
    hip, points = complex(0, 100), {}
    torso(points, hip + to(-90, TORSO), hip, width)
    thigh = -90 + v["hip"]
    points[25] = hip + to(thigh, THIGH)
    points[27] = points[25] + to(thigh + 180 - v["knee"], SHANK)
    points[13] = points[11] + to(90, UPPER)
    points[15] = points[13] + to(90, FORE)
    feet(points, points[27])
    return points


def push_up(v, width):
    wrist, points = complex(-220, 150), {}
    reach = math.sqrt(
        UPPER**2 + FORE**2 - 2 * UPPER * FORE * math.cos(math.radians(v["elbow"]))
    )
    shoulder = wrist - complex(0, reach)
    points[13], points[15] = arm(shoulder, 180, v["elbow"], -1)
    legs = THIGH + SHANK
    inner = math.radians(180 - abs(v["bend"]))
    length = math.sqrt(TORSO**2 + legs**2 - 2 * TORSO * legs * math.cos(inner))
    drop = wrist.imag - shoulder.imag - 10
    ankle = shoulder + complex(math.sqrt(length**2 - drop**2), drop)
    at_shoulder = math.acos(
        min(1, (TORSO**2 + length**2 - legs**2) / (2 * TORSO * length))
    )
    # Rotating clockwise on screen puts the hip below the line: sag.
    at_shoulder *= 1 if v["bend"] >= 0 else -1
    turn = complex(math.cos(at_shoulder), math.sin(at_shoulder))
    hip = shoulder + TORSO * (ankle - shoulder) / length * turn
    torso(points, shoulder, hip, width)
    points[25], points[27] = (hip + ankle) / 2, ankle
    feet(points, ankle)
    return points


def lying_press(v, width):
    shoulder, points = complex(-130, 100), {}
    hip = shoulder + to(90 + v["tilt"], TORSO)
    torso(points, shoulder, hip, width)
    points[13], points[15] = arm(shoulder, v["dir"], v["elbow"], 1)
    points[25] = hip + to(110, THIGH)
    points[27] = points[25] + to(180, SHANK)
    feet(points, points[27])
    return points


def front_view(v, width):
    """Front views. Side 0 is the person's left, on the right of the image."""
    name = v["exercise"]
    lean = v.get("lateral", 0)
    hip_centre = complex(0, 40)
    shoulder_y, points = -TORSO, {}
    if name == "pull_up":
        # The bar stays put and the body hangs under it.
        mean = math.radians((v["left"] + v["right"]) / 2)
        reach = math.sqrt(UPPER**2 + FORE**2 - 2 * UPPER * FORE * math.cos(mean))
        hip_centre = complex(0, -280 + reach * math.cos(math.radians(15)) + TORSO)
    a = math.radians(lean)
    rotate = complex(math.cos(a), math.sin(a))

    for side, (joint, sign) in enumerate((("left", 1), ("right", -1))):
        x = sign * width * TORSO / 2
        shoulder = complex(x, shoulder_y)
        hip = complex(x, 0)
        angle = v[joint]
        if name == "shoulder_press_front":
            upper = 45 + 135 * (v["elbow"] - 45) / 125
            elbow = shoulder + to(sign * (180 - upper), UPPER)
            wrist = elbow + to(sign * (180 - (upper + 180 - angle)), FORE)
        elif name == "lateral_raise":
            elbow = shoulder + to(sign * (180 - angle), UPPER)
            bend = 180 - v["elbow"]
            wrist = elbow + to(sign * (180 - (angle - bend)), FORE)
        else:
            elbow, wrist = arm(shoulder, sign * 15, angle, sign)
        points[23 + side] = hip_centre + hip
        for i, p in ((11, shoulder), (13, elbow), (15, wrist)):
            points[i + side] = hip_centre + p * rotate
        knee = points[23 + side] + to(180, THIGH)
        points[25 + side], points[27 + side] = knee, knee + to(180, SHANK)
        feet(points, points[27 + side], side)
    return points


FIGURES = {
    "curl_side": curl,
    "squat_side": squat,
    "bench_side": lying_press,
    "incline_press": lying_press,
    "push_up": push_up,
    "row": row,
    "deadlift": deadlift,
    "lunge": lunge,
    "hip_thrust": hip_thrust,
    "triceps_pushdown": triceps,
    "crunch": crunch,
    "leg_raise": leg_raise,
    **dict.fromkeys(FRONT, front_view),
}


# --- Parameters ------------------------------------------------------------


def parameters(exercise, count, faults):
    """name -> (rest values, turn values), with the faults' values applied.

    `faults` maps a fault id to one value, or to one value per rep (None keeps
    the correct movement). Rest faults take one value per rest, count + 1.
    """
    values = {
        name: ([float(a)] * (count + 1), [float(b)] * count)
        for name, (a, b) in DEFAULTS[exercise].items()
    }
    for name in ("gap", "rise", "reach"):
        values[name] = ([0.0] * (count + 1), [0.0] * count)
    tempo = [{"lift": 867, "lower": 1267} for _ in range(count)]
    for id_, value in faults.items():
        how, *_ = FAULTS[exercise][id_]
        kind = how[0]
        length = count + 1 if kind in ("rest", "rests") else count
        items = value if isinstance(value, list) else [value] * length
        assert len(items) == length, (exercise, id_, items)
        for i, x in enumerate(items):
            if kind == "drift":
                rest = values["dir"][0]
                # Alternating sides of the vertical, so it never wanders far.
                x = x or 0
                rest[i + 1] = rest[i] + (x if rest[i] <= 0 else -x)
            elif x is None:
                continue
            if kind == "turn":
                values[how[1]][1][i] = x
            elif kind == "rest":
                values[how[1]][0][i] = x
            elif kind == "rests":
                for name in how[1:]:
                    values[name][0][i] = x
            elif kind == "knees":
                values["knee"][1][i] = values["back"][1][i] = x
            elif kind == "change":
                rest, turn = values[how[1]]
                turn[i] = rest[i] + how[2] * x
            elif kind == "range_rest":
                rest, turn = values[how[1]]
                rest[i] = turn[i] + how[2] * x
                if i == count - 1:
                    rest[count] = rest[i]
            elif kind == "range_turn":
                rest, turn = values[how[1]]
                turn[i] = rest[i] - x
            elif kind == "bend":
                values["bend"][1][i] = how[1] * x
            elif kind == "gap":
                values["gap"][1][i] = x
            elif kind == "extra":
                values[how[1]][1][i] = x - how[2]
            elif kind == "lift":
                tempo[i]["lift"] = x
    if "dir" in values:
        # The wrist keeps its direction at the turn.
        values["dir"] = (values["dir"][0], [0.0] * count)
    return values, tempo


def sample(exercise, values, i, p, returning, short, front):
    """Every parameter at one sample, plus each side's signal angle."""
    v = {"exercise": exercise, "progress": p, "front": front[i]}
    for name, (rest, turn) in values.items():
        v[name] = rest[i + returning] + (turn[i] - rest[i + returning]) * p
    # These two act between the ends: the turn keeps the base value.
    extra = values["rise"][1][i], values["reach"][1][i]
    if exercise == "deadlift":
        rest, turn = values["trunk"]
        start = rest[i + returning]
        high = start + extra[0]
        v["trunk"] = (
            start + extra[0] * min(1, p / 0.2)
            if p <= 0.5
            else high + (turn[i] - high) * (p - 0.5) / 0.5
        )
        if p <= 0.6:
            v["bar"] += extra[1] * min(1, p / 0.2)
    joint = card(exercise).joint
    if card(exercise).side == "both_mean":
        # The short side stops early: higher when the rep starts extended.
        sign = 1 if card(exercise).rep_starts_at == "max" else -1
        for name in ("left", "right"):
            v[name] = v[joint] + (sign * v["gap"] if short[i] == name else 0)
        v["signal"] = (v["left"] + v["right"]) / 2
    else:
        # The analysed leg of a lunge is the left one, which may be at the back.
        back = exercise == "lunge" and front[i] == "right"
        v["signal"] = v["back" if back else joint]
    return v


# --- Labels ----------------------------------------------------------------


def fault_value(fault, exercise, values, i, signal, lifting_ms):
    """One fault's value in rep i, from the parameters alone."""
    measure, at = fault.measure, fault.at
    if measure == "lifting_ms":
        return lifting_ms
    if at == "range":
        return max(signal) - min(signal)
    if measure == "wrist_return":
        return abs(values["dir"][0][i + 1] - values["dir"][0][i])
    if at == "first_rise":
        return values["rise"][1][i]
    if measure in ("hip_sag", "hip_pike"):
        sign = 1 if measure == "hip_sag" else -1
        return max(0, sign * values["bend"][1][i])
    if measure == "side_gap":
        return values["gap"][1][i]
    name = {"front_knee": "knee", "wrist_leg": "bar"}.get(measure, measure)
    rest, turn = values[name]
    if at == "first_max":
        return max(rest[i], rest[i] + values["reach"][1][i])
    if at == "rest_min":
        return min(rest[i], rest[i + 1])
    if at == "change":
        return abs(turn[i] - rest[i])
    value = turn[i]
    config = card(exercise)
    if config.side == "both_mean" and measure == config.joint:
        sign = 1 if config.rep_starts_at == "max" else -1
        value += sign * values["gap"][1][i] / 2
    return value


def band(samples, rest, turn, end, start_value, peak, end_value, lost=False):
    """The 10% crossings of the smoothed signal, read three ways that must give
    the same samples: each phase's own amplitude, the rep's whole range, and the
    smoothed extremes (below the raw ones when a turn or rest lasts one sample).
    When a sample of the counted joint is `lost`, its raw value was never seen
    and only the last reading exists.
    """

    def read(values, bands):
        """`values` are (start, peak, end); `bands` the two phases' amplitudes."""
        sides = (values[0], turn + 1), (values[2], len(samples) - turn - 1)
        u = [
            abs(s - value) / amplitude
            for (value, count), amplitude, part in zip(
                sides, bands, (samples[: turn + 1], samples[turn + 1 :]), strict=True
            )
            for s in part[:count]
        ]
        far = [abs(s - values[1]) / bands[n > turn] for n, s in enumerate(samples)]
        assert all(
            abs(x - 0.1) > 0.002 for n in range(rest, end) for x in (u[n], far[n])
        )
        a = max(n for n in range(rest, turn + 1) if u[n] <= 0.1)
        b = next(n for n in range(a + 1, len(u)) if far[n] <= 0.1)
        c = max(n for n in range(turn, end + 1) if far[n] <= 0.1)
        d = next(n for n in range(c + 1, len(u)) if u[n] <= 0.1)
        return (a, b), (c, d)

    def phases_of(values):
        return read(values, (abs(values[1] - values[0]), abs(values[1] - values[2])))

    top, bottom = (max, min) if peak > start_value else (min, max)
    seen = (
        bottom(samples[rest : turn + 1]),
        top(samples[rest : end + 1]),
        bottom(samples[turn : end + 1]),
    )
    smooth = phases_of(seen)
    if lost:
        return smooth
    own = phases_of((start_value, peak, end_value))
    values = start_value, peak, end_value
    amplitude = max(values) - min(values)
    assert own == read(values, (amplitude, amplitude)) == smooth, (values, own, smooth)
    return own


def smoothed(signal):
    return [
        sum(w) / len(w)
        for i in range(len(signal))
        if (w := signal[max(0, i - 1) : i + 2])
    ]


def rep_label(exercise, values, short, i, signal, times, cut=False):
    """`times` is (lowering_ms, lifting_ms, hold_ms); `signal` the rep's observed
    samples. A `cut` rep has no full rest after it."""
    config = card(exercise)
    lowering, lifting, hold = times
    label = {
        "rep_id": i + 1,
        "lowering_ms": lowering,
        "lifting_ms": lifting,
        "hold_ms": hold,
        "range_deg": round(max(signal) - min(signal), 1),
        "deviation_deg": None,
        "left_deg": None,
        "right_deg": None,
        "side_gap_deg": None,
        "short_side": None,
        "torso_deg": None,
    }
    faults = {}
    for fault in config.faults:
        value = fault_value(fault, exercise, values, i, signal, lifting)
        if cut and fault.at == "rest_min":
            value = None
        faults[fault.id] = None if value is None else rounded(value, fault.unit)
    if config.side == "both_mean":
        sign = 1 if config.rep_starts_at == "max" else -1
        turn = values[config.joint][1][i]
        gap = values["gap"][1][i]
        for name in ("left", "right"):
            label[name + "_deg"] = round(turn + (sign * gap if short == name else 0), 1)
        label["side_gap_deg"] = round(gap, 1)
        label["short_side"] = short if round(gap, 1) else None
    finish(config, label, faults)
    return label


def finish(config, label, faults):
    """Everything that follows from the fault values."""
    first = config.faults[0]
    label["deviation_deg"] = faults[first.id]
    label["torso_deg"] = next(
        (
            faults[f.id]
            for f in config.faults
            if f.measure == "trunk" and f.at in ("turn", "change")
        ),
        None,
    )
    label["faults"] = faults
    label["flags"] = flags(config, faults)
    value = faults[first.id]
    label["score"] = None
    if value is not None:
        penalty = max(0, past(first, value)) * first.score.penalty_per_deg
        label["score"] = round(10 - min(first.score.max_penalty, penalty), 1)


# --- The drawing, measured again -------------------------------------------


def angle(a, b, c):
    u, v = a - b, c - b
    return abs(math.degrees(math.atan2((v / u).imag, (v / u).real)))


def lean(points):
    """Signed hip -> shoulder lean of the near side (hip and shoulder centres)."""
    d = points[11] - points[23]
    return math.degrees(math.atan2(d.real, -d.imag))


def measured(exercise, measure, points, front):
    """One value from drawn points, or None for a measure of the whole rep."""
    config = card(exercise)
    joints = {
        "elbow": (11, 13, 15),
        "knee": (23, 25, 27),
        "hip": (11, 23, 25),
        "armpit": (23, 11, 13),
    }
    sides = (0, 1) if config.side == "both_mean" else (0,)
    if measure == "front_knee":
        side = int(front == "right")
        assert points[27 + side].real > points[28 - side].real
        return angle(*(points[j + side] for j in joints["knee"]))
    if measure in joints:
        found = [angle(*(points[j + s] for j in joints[measure])) for s in sides]
        return sum(found) / len(found)
    if measure == "side_gap":
        found = [angle(*(points[j + s] for j in joints[config.joint])) for s in sides]
        return abs(found[0] - found[1])
    if measure == "trunk":
        return lean(points)
    if measure == "lateral":
        d = (points[11] + points[12] - points[23] - points[24]) / 2
        return abs(math.degrees(math.atan2(d.real, -d.imag)))
    if measure in ("hip_sag", "hip_pike"):
        s, h, a = points[11], points[23], points[27]
        line = s.imag + (h.real - s.real) / (a.real - s.real) * (a.imag - s.imag)
        below = h.imag > line
        return 180 - angle(s, h, a) if below == (measure == "hip_sag") else 0
    if measure == "wrist_leg":
        h, k, a, w = (points[i] for i in (23, 25, 27, 15))
        near = min(to_segment(w, h, k), to_segment(w, k, a))
        return near / abs(points[11] - h)
    raise AssertionError(measure)


def check(exercise, drawn, front, rest, turn, end, label):
    """The points show what the label says."""
    for fault in card(exercise).faults:
        value = label["faults"][fault.id]
        if fault.measure == "lifting_ms" or value is None:
            continue

        def at(n, measure=fault.measure):
            return measured(exercise, measure, drawn[n], front)

        if fault.measure == "wrist_return":
            a, b = (drawn[n][15] - drawn[n][11] for n in (rest, end))
            found = abs(math.degrees(math.atan2((b / a).imag, (b / a).real)))
        elif fault.measure == "hip_height":
            start = abs(drawn[rest][11] - drawn[rest][23])
            found = abs(drawn[turn][23].imag - drawn[rest][23].imag) / start
        elif fault.at == "range":
            seen = [at(n) for n in range(rest, end + 1)]
            found = max(seen) - min(seen)
        elif fault.at == "rest_min":
            found = min(at(rest), at(end))
        elif fault.at == "change":
            found = abs(at(turn) - at(rest))
        elif fault.at in ("first_max", "first_rise"):
            seen = [at(n) for n in range(rest, turn + 1)]
            found = max(seen) - (seen[0] if fault.at == "first_rise" else 0)
        else:
            found = abs(at(turn))
        near = 0.005 if fault.unit == "ratio" else 0.05
        assert abs(found - value) <= near, (exercise, fault.id, found, value)


# --- One case --------------------------------------------------------------


def generate(
    exercise,
    count=5,
    faults=None,
    *,
    short="left",
    front="left",
    width=None,
    size=LANDSCAPE,
    mirror=False,
    back_view=False,
    hide=None,
    standing=False,
    stop_at_top=False,
    cut=False,
    one_frame=None,
    lower=None,
    lift=None,
    back_knee=None,
    card_name=None,
    **_,
):
    """(keypoints, label) of one set drawn as `exercise`, read as `card_name`."""
    config = card(exercise)
    values, tempo = parameters(exercise, count, faults or {})
    for spec in tempo:
        spec.update({k: v for k, v in (("lower", lower), ("lift", lift)) if v})
    for i, knee in (back_knee or {}).items():
        values["back"][1][i] = knee
    short = short if isinstance(short, list) else [short] * count
    front = front if isinstance(front, list) else [front] * count
    default_width = 0.7 if exercise in FRONT else 0.15
    width = default_width if width is None else width
    first = config.first_phase
    track, bounds = profile(
        "curl_side" if first == "lifting" else "squat_side",
        tempo,
    )
    if standing:
        # Start at the top and lower once: half a rep that must not count.
        lead = [(0, 1.0, True)] * 4
        lead += [(0, 1 - k / 16, True) for k in range(1, 17)]
        lead += lead[-1:] * (-len(lead) % 3)
        track = lead + track
        bounds = [tuple(n + len(lead) for n in b) for b in bounds]

    # One sample at a turn or a rest makes that frame the rep's by construction:
    # with linear ramps whose slopes differ less than 2 to 1, the centred 200 ms
    # mean peaks there, also when the sample is lost and interpolated linearly.
    singles = list(one_frame or [])
    if hide and hide[0] in ("turn", "end"):
        singles.append((hide[0], hide[1]))
    drop = set()
    for moment, rep in singles:
        p_at = 1.0 if moment == "turn" else 0.0
        plateau = [
            n
            for n, (i, p, back) in enumerate(track)
            if i == rep - 1 and p == p_at and (moment == "turn" or back)
        ]
        drop.update(plateau[1:])
    kept = [n for n in range(len(track)) if n not in drop]
    track = [track[n] for n in kept]
    bounds = [tuple(sum(k < n for k in kept) for n in b) for b in bounds]
    if cut:
        # The recording stops with the last rep a fifth short of its rest.
        _, turn, _ = bounds[-1]
        stop = next(n for n in range(turn, len(track)) if track[n][1] < 0.2001)
        track = track[: stop + 1]
        bounds[-1] = (*bounds[-1][:2], stop)
    if stop_at_top:
        # The recording ends standing: the last rep never comes down.
        _, turn, _ = bounds.pop()
        track = track[: turn + 4]

    samples = [
        sample(exercise, values, i, p, returning, short, front)
        for i, p, returning in track
    ]
    figure = FIGURES[exercise]
    extra = {"tilt": 35 if exercise == "incline_press" else 5}
    drawn = [figure({**v, **extra}, width) for v in samples]
    signal = [v["signal"] for v in samples]

    # frame index -> landmarks lost there
    lost, null_phase, null_faults = {}, {}, {}
    if hide:
        moment, rep, points, nulls = hide
        rest, turn, end = bounds[rep - 1]
        frame = {"turn": turn, "end": end, "start": 0, "crossing": None}[moment]
        null_faults[rep] = nulls
        if frame is not None:
            lost[frame] = points
    joint = {
        "elbow": (11, 13, 15),
        "knee": (23, 25, 27),
        "hip": (11, 23, 25),
        "armpit": (23, 11, 13),
    }[config.joint]
    sides = (0, 1) if config.side == "both_mean" else (0,)
    # (side, frame) where the counted joint is not seen.
    unseen = {
        (side, n)
        for n, points in lost.items()
        for side in sides
        if {j + side for j in joint} & set(points)
    }
    observed = [
        None if any((side, n) in unseen for side in sides) else s
        for n, s in enumerate(signal)
    ]
    filled = list(signal)
    for n, s in enumerate(observed):
        if s is None and 0 < n < len(signal) - 1:
            filled[n] = (signal[n - 1] + signal[n + 1]) / 2
    # A recording never opens or closes on an interpolated value.
    first_seen = next(n for n, s in enumerate(observed) if s is not None)
    last_seen = max(n for n, s in enumerate(observed) if s is not None)
    q = [0] * first_seen + smoothed(filled[first_seen : last_seen + 1])
    q += [q[-1]] * (len(signal) - len(q))

    crossings = []
    for rest, turn, end in bounds:
        rest, end = max(rest, first_seen), min(end, last_seen)
        ends = signal[rest], signal[turn], signal[end]
        crossings.append(
            band(q[: last_seen + 1], rest, turn, end, *ends, lost=bool(unseen))
        )
    if hide and hide[0] == "crossing":
        lost[crossings[hide[1] - 1][0][0]] = hide[2]
        null_phase[hide[1]] = first

    labels = []
    for i, ((rest, turn, end), ((a, b), (c, d))) in enumerate(
        zip(bounds, crossings, strict=True)
    ):

        def t(n):
            return round(n * 1000 / 15)

        duration = {first: t(b) - t(a)}
        duration["lowering" if first == "lifting" else "lifting"] = t(d) - t(c)
        hold = t(c) - t(b)
        if i + 1 in null_phase:
            duration[null_phase[i + 1]] = hold = None
        times = duration["lowering"], duration["lifting"], hold
        seen = [s for s in observed[rest : end + 1] if s is not None]
        cut_here = cut and i == len(bounds) - 1
        label = rep_label(exercise, values, short[i], i, seen, times, cut_here)
        check(exercise, drawn, front[i], rest, turn, end, label)
        if null_faults.get(i + 1):
            faults_now = dict(label["faults"])
            faults_now.update(dict.fromkeys(null_faults[i + 1]))
            finish(config, label, faults_now)
        for side, name in enumerate(("left", "right")):
            if (side, turn) in unseen and config.side == "both_mean":
                label[name + "_deg"] = None
                label["side_gap_deg"] = label["short_side"] = None
        labels.append(label)

    frames = []
    for n, points in enumerate(drawn):
        marks = [HIDDEN] * 33
        for j, z in points.items():
            x = (z.real + size[0] / 2) / size[0]
            y = (z.imag + size[1] / 2) / size[1]
            far_leg = exercise == "lunge" and j % 2 == 0 and j > 24
            marks[j] = Landmark(x, y, 0, 0.8 if far_leg else 1)
        for j in lost.get(n, ()):
            marks[j] = HIDDEN
        if back_view:
            marks = [
                Landmark(1 - m.x, m.y, 0, m.visibility) if m.visibility else m
                for m in marks
            ]
        if mirror:
            # Facing the other way: x flips and the person's sides swap names.
            marks = [
                Landmark(1 - m.x, m.y, 0, m.visibility) if m.visibility else m
                for m in marks
            ]
            marks = [marks[other(j)] if j else marks[0] for j in range(len(marks))]
        frames.append(Frame(round(n * 1000 / 15), marks))
    kp = Keypoints("catalog.mp4", *size, frames[-1].t_ms, frames)

    side = "both" if config.side == "both_mean" else "left"
    if mirror:
        swap = {"left": "right", "right": "left", "both": "both", None: None}
        side = swap[side]
        for r in labels:
            r["left_deg"], r["right_deg"] = r["right_deg"], r["left_deg"]
            r["short_side"] = swap[r["short_side"]]

    status = "recognized"
    if width != default_width:
        status = "unsupported_view"
    if card_name:
        status = "unknown"
    if status != "recognized":
        labels, side = [], None
    return kp, {
        "exercise": card_name or exercise,
        "status": status,
        "side": side,
        "reps": labels,
        "patterns": contract_patterns(config, labels) if labels else [],
    }


def other(j):
    """The landmark of the opposite side (MediaPipe's 33 points)."""
    if j < 7:
        return j + 3 if j < 4 else j - 3
    return j + 1 if j % 2 else j - 1


# --- The catalog -----------------------------------------------------------


def only(ids, expected):
    """The fault patterns that the case was built to show (hand-written)."""
    return {"include": ids, "exclude": expected}


def twin_or_always(exercise, id_):
    fault = next(f for f in card(exercise).faults if f.id == id_)
    # With lifting at 533 ms the faster phase is not yet "brief".
    twin = fault.twin if fault.twin != "lifting_brief" else None
    return twin or f"fault_always.{id_}"


def limit_values(fault):
    step = {"deg": 0.2, "ratio": 0.01, "ms": 67}[UNITS[fault.measure]]
    ends = fault.limit if fault.flag == "outside" else (fault.limit,)
    for end, limit in zip(("low", "high"), ends, strict=False):
        for where, value in (
            ("below", limit - step),
            ("at", limit),
            ("above", limit + step),
        ):
            name = f"{end}_{where}" if fault.flag == "outside" else where
            yield name, ms(round(value * 15 / 1000))[0] if step == 67 else value


def grown(exercise, id_, count=6):
    """Correct, halfway and faulty thirds."""
    how, bad, mid = FAULTS[exercise][id_]
    values = [None, None, mid, mid, bad, bad]
    return [None, *values] if how[0] in ("rest", "rests") else values[:count]


def sometimes(exercise, id_):
    """Two of five reps, not a trend: they are reps 2 and 4 where it can be."""
    how, bad, _ = FAULTS[exercise][id_]
    if how[0] in ("rest", "rests"):
        return [None, None, bad, None, None, None], [2, 3]
    reps = [2, 4]
    return [bad if i + 1 in reps else None for i in range(5)], reps


def exercise_specs(exercise):
    """name -> spec for one exercise."""
    specs = {}
    name = f"cat_{exercise}_"

    def add(suffix, kind, **spec):
        specs[name + suffix] = {"exercise": exercise, "kind": kind, **spec}

    add("correct", "correct", steady=True)
    for fault in card(exercise).faults:
        id_ = fault.id
        _, bad, _ = FAULTS[exercise][id_]
        pattern_id = twin_or_always(exercise, id_)
        count = 3
        add(id_, "always", fault=id_, count=count, faults={id_: bad}, has=[pattern_id])
        grows = (
            "deviation_grows"
            if fault == card(exercise).faults[0]
            else f"fault_grows.{id_}"
        )
        add(
            "grows_" + id_,
            "grows",
            fault=id_,
            count=6,
            faults={id_: grown(exercise, id_)},
            has=[grows],
        )
        values, reps = sometimes(exercise, id_)
        add(
            "some_" + id_,
            "some",
            fault=id_,
            faults={id_: values},
            has=[f"fault_some.{id_}"],
            flagged=reps,
        )
        for where, value in limit_values(fault):
            add(
                f"limit_{id_}_{where}",
                "limit",
                fault=id_,
                count=2,
                faults={id_: value},
                limit=value,
            )
    # A one-sample turn needs other ramps to keep the samples off the 10% band.
    one_sample = HIDE[exercise][0] == "turn"
    lift = 867 if exercise in ("push_up", "lunge") else 800
    timing = {"lower": 1200, "lift": lift} if one_sample else {}
    add("hidden", "hidden", hide=HIDE[exercise], **timing)
    front = exercise in FRONT
    add("view", "view", width=0.3 if front else 0.8)
    first = card(exercise).faults[0].id
    one_side = {first: sometimes(exercise, first)[0]}
    add("mirrored", "mirrored", mirror=True, faults=one_side)
    add("vertical", "vertical", size=VERTICAL, faults=one_side)
    return specs


def own_specs():
    def case(exercise, name, **spec):
        return name, {"exercise": exercise, "kind": "own", **spec}

    cuts = {
        f"cat_{exercise}_cut": {
            "exercise": exercise,
            "kind": "own",
            "count": 6,
            "cut": True,
            # 22 samples down keeps the last, cut phase clear of the 10% band.
            "lower": 1467 if exercise == "pull_up" else None,
        }
        for exercise in ("squat_side", "push_up", "pull_up", "lunge", "bench_side")
    }
    rests = [
        case(
            exercise,
            f"cat_{exercise}_lost_rest",
            one_frame=[("end", 2)],
            hide=("end", 2, (15,), []),
            steady=True,
        )
        for exercise in ("push_up", "row", "triceps_pushdown")
    ]
    return cuts | dict(
        [
            *rests,
            case("deadlift", "cat_deadlift_standing_start", standing=True),
            # Known limit: standing at both ends, only floor-top-floor counts.
            case(
                "deadlift",
                "cat_deadlift_standing_both",
                standing=True,
                stop_at_top=True,
            ),
            case("deadlift", "cat_deadlift_bar_touching", faults={"bar_away": 0}),
            # The front knee is the shallow one, on reps led by the right leg.
            case(
                "lunge",
                "cat_lunge_alternating",
                front=["left", "right", "left", "right", "left"],
                faults={"shallow_lunge": [None, 116, None, 116, None]},
                back_knee={1: 98, 3: 98},
                has=["fault_some.shallow_lunge"],
                flagged=[2, 4],
            ),
            case(
                "lunge",
                "cat_lunge_alternating_hidden",
                front=["left", "right", "left", "right", "left"],
                hide=("turn", 2, (26, 28), ["shallow_lunge"]),
                lower=1200,
                lift=867,
            ),
            case("bench_side", "cat_incline_press_flat", card_name="incline_press"),
            case("incline_press", "cat_bench_side_inclined", card_name="bench_side"),
            case("pull_up", "cat_pull_up_back", back_view=True),
            case(
                "pull_up",
                "cat_pull_up_back_uneven",
                back_view=True,
                short="right",
                faults={"uneven_pull": 26},
                has=["side_shorter"],
            ),
        ]
    )


def demo_specs():
    specs = {}
    for exercise, (whole, growing) in DEMOS.items():
        how = FAULTS[exercise][whole][0][0]
        bad = FAULTS[exercise][whole][1]
        faults = {
            whole: [bad] * (7 if how in ("rest", "rests") else 6),
            growing: grown(exercise, growing),
        }
        grows = (
            "deviation_grows"
            if growing == card(exercise).faults[0].id
            else f"fault_grows.{growing}"
        )
        specs["coach_" + exercise] = {
            "exercise": exercise,
            "kind": "demo",
            "count": 6,
            "faults": faults,
            "has": [twin_or_always(exercise, whole), grows],
        }
    return specs


@cache
def specs():
    out = {}
    for exercise in EXERCISES:
        out.update(exercise_specs(exercise))
    out.update(own_specs())
    out.update(demo_specs())
    return out


def saved():
    """The cases written to the repo: demos and one per fault."""
    return [n for n, s in specs().items() if s["kind"] in ("demo", "always")]


@cache
def build(name):
    """(keypoints, label), with the case's own hand-written expectations."""
    spec = specs()[name]
    options = {k: v for k, v in spec.items() if k not in ("exercise", "kind")}
    kp, label = generate(spec["exercise"], **options)
    ids = [p["id"] for p in label["patterns"]]
    assert set(spec.get("has", [])) <= set(ids), (name, ids)
    if spec.get("steady"):
        assert ids == ["steady"], (name, ids)
    if "flagged" in spec:
        bad = [r["rep_id"] for r in label["reps"] if r["flags"]]
        assert bad == spec["flagged"], (name, bad)
    if spec["kind"] == "limit":
        config = card(label["exercise"])
        fault = next(f for f in config.faults if f.id == spec["fault"])
        beyond = past(fault, rounded(spec["limit"], fault.unit)) > 0
        for r in label["reps"]:
            assert (fault.id in r["flags"]) is beyond, (name, r)
    if spec["kind"] == "hidden":
        assert "steady" not in ids, (name, ids)
        assert len(label["reps"]) == 5, (name, label["reps"])
        nulls = [list(r["faults"].values()).count(None) for r in label["reps"]]
        if spec["exercise"] in NO_FAULT_TO_LOSE:
            assert not any(nulls), (name, nulls)
        else:
            assert max(nulls) and all(n < 3 for n in nulls), (name, nulls)
    if spec.get("cut"):
        assert len(label["reps"]) == 6, name
        assert not any(i.startswith("fault_grows") for i in ids), (name, ids)
        for fault in card(spec["exercise"]).faults:
            if fault.at == "rest_min":
                assert label["reps"][-1]["faults"][fault.id] is None, name
    if spec.get("stop_at_top"):
        assert len(label["reps"]) == 4, name
    return kp, label


def write(directory=GOLDEN):
    labels = {}
    for name in saved():
        kp, label = build(name)
        save_keypoints(
            Keypoints(name + ".mp4", kp.width, kp.height, kp.duration_ms, kp.frames),
            directory / (name + ".json"),
        )
        labels[name] = label
    (directory / LABELS.name).write_text(
        json.dumps(
            {"source": "synthetic parameters, engine not used", "cases": labels},
            separators=(",", ":"),
        )
        + "\n",
        encoding="utf-8",
        newline="\n",
    )


if __name__ == "__main__":
    write()
