"""Coaching descriptions on hand-built signals and hand-built rep measurements."""

import math
from dataclasses import replace

import pytest

from analysis.coaching import find_patterns, summarize
from analysis.config import load_coaching, load_exercise
from analysis.movement import Match, feedback
from analysis.pose import Frame, Keypoints, Landmark
from analysis.reps import Rep

RULES = load_coaching()
KEYS = [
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
    "faults",
    "flags",
]
# Per card: a value inside every limit.
CLEAN = {
    "curl_side": {"upper_arm_drift": 5.0, "torso_swing": 3.0, "short_range": 100.0},
    "shoulder_press_front": {
        "uneven_extension": 2.0,
        "incomplete_extension": 170.0,
        "lateral_lean": 2.0,
    },
    "squat_side": {"short_squat": 90.0, "torso_lean": 30.0, "incomplete_rise": 170.0},
    "bench_side": {
        "bench_return_drift": 3.0,
        "short_range": 85.0,
        "incomplete_extension": 170.0,
    },
}
# One sample per 100 ms. Band is 12 deg: lifting 300->500, lowering 900->1200.
CURL = [160, 160, 160, 150, 100, 50, 40, 40, 40, 50, 80, 110, 150, 160]


def _config(name):
    # No smoothing, so the expected crossing samples can be read off the lists.
    return replace(load_exercise(name), smooth_window_ms=1)


def _end(angle, x, y, sign=1):
    """A point 0.2 from (x, y) at `angle` from the direction pointing up."""
    th = math.radians(angle)
    return Landmark(x + sign * 0.2 * math.sin(th), y - 0.2 * math.cos(th), 0, 0.99)


def _frames(angles, *, right=None, lean=None, legs=False):
    frames = []
    for i, angle in enumerate(angles):
        points = [Landmark(0.5, 0.5, 0, 0.1)] * 33
        if legs:  # vertex at the knee, first ray towards the hip
            points[23] = Landmark(0.5, 0.3, 0, 0.99)
            points[25] = Landmark(0.5, 0.5, 0, 0.99)
            points[27] = _end(angle, 0.5, 0.5)
        for side, values in enumerate((angles, right)):
            if values is None or legs:
                continue
            points[11 + side] = Landmark(0.5, 0.3, 0, 0.99)
            points[13 + side] = Landmark(0.5, 0.5, 0, 0.99)
            points[15 + side] = _end(values[i], 0.5, 0.5)
        if lean is not None:  # hip 0.3 below the shoulder, positive leans towards +x
            tilt = math.tan(math.radians(lean[i]))
            if legs:
                points[11] = Landmark(0.5 + 0.2 * tilt, 0.1, 0, 0.99)
            else:
                points[23] = Landmark(0.5 - 0.2 * tilt, 0.5, 0, 0.99)
        frames.append(Frame(i * 100, points))
    return Keypoints("v.mp4", 100, 100, 100 * len(angles), frames)


def _hide(kp, t, index):
    frames = []
    for f in kp.frames:
        points = list(f.landmarks)
        if f.t_ms == t:
            points[index] = replace(points[index], visibility=0)
        frames.append(replace(f, landmarks=points))
    return replace(kp, frames=frames)


def _run(kp, exercise="curl_side", side="left", turn=700):
    cfg = _config(exercise)
    end = kp.frames[-1].t_ms
    match = Match(cfg, side, [Rep(1, 0, turn, end, 40, 160)])
    out = summarize(kp, match, feedback(kp, match), RULES)
    assert out["version"] == RULES.version
    (rep,) = out["reps"]
    assert list(rep) == KEYS
    return rep, out["patterns"]


def test_phases_and_range():
    rep, patterns = _run(_frames(CURL))
    assert (rep["lifting_ms"], rep["lowering_ms"], rep["hold_ms"]) == (200, 300, 400)
    assert rep["range_deg"] == 120
    assert rep["left_deg"] is rep["side_gap_deg"] is rep["short_side"] is None
    assert patterns == []


def test_first_phase_names_the_movement():
    # A squat starts by going down, so the same shape swaps the two names.
    rep, _ = _run(_frames(CURL, legs=True), "squat_side")
    assert (rep["lowering_ms"], rep["lifting_ms"], rep["hold_ms"]) == (200, 300, 400)


def test_long_pauses_are_not_movement():
    angles = CURL[:1] * 20 + CURL[:7] + [40] * 30 + CURL[7:] + [160] * 20
    rep, _ = _run(_frames(angles), turn=(20 + 6 + 10) * 100)
    assert (rep["lifting_ms"], rep["lowering_ms"]) == (200, 300)
    assert rep["hold_ms"] == 3400


@pytest.mark.parametrize("missing", ["joint", "frame"])
def test_hidden_crossing_only_drops_its_phase(missing):
    # Interpolated at 200 ms: 150, the last sample inside the starting band.
    angles = [160, 160, 150, 140, 100, 50, 40, 40, 40, 50, 80, 110, 150, 160]
    kp = _frames(angles)
    if missing == "joint":
        kp = _hide(kp, 200, 15)
    else:
        kp = replace(
            kp,
            frames=[Frame(f.t_ms, None) if f.t_ms == 200 else f for f in kp.frames],
        )
    rep, _ = _run(kp)
    assert rep["lifting_ms"] is None and rep["hold_ms"] is None
    assert rep["lowering_ms"] == 300 and rep["range_deg"] == 120


def test_range_needs_two_observations():
    kp = _frames(CURL)
    for f in kp.frames[1:]:
        kp = _hide(kp, f.t_ms, 15)
    rep, _ = _run(kp)
    assert rep["range_deg"] is None


@pytest.mark.parametrize(
    ("start", "turn", "expected"), [(-10, 10, 20.0), (10, -10, 20.0), (5, 5, 0.0)]
)
def test_curl_torso_is_signed_sway(start, turn, expected):
    lean = [start] * 6 + [turn] * 8
    rep, _ = _run(_frames(CURL, lean=lean))
    assert rep["torso_deg"] == expected


@pytest.mark.parametrize("lean", [30, -30])
def test_squat_torso_is_the_lean_at_the_turn(lean):
    kp = _frames(CURL, legs=True, lean=[0] * 7 + [lean] + [0] * 6)
    rep, _ = _run(kp, "squat_side")
    assert rep["torso_deg"] == 30


def test_torso_needs_hip_and_shoulder():
    kp = _frames(CURL, lean=[0] * 14)
    assert _run(_hide(kp, 0, 23))[0]["torso_deg"] is None
    assert _run(_hide(kp, 700, 11))[0]["torso_deg"] is None
    coincide = [
        replace(f, landmarks=[*f.landmarks[:23], f.landmarks[11], *f.landmarks[24:]])
        for f in kp.frames
    ]
    assert _run(replace(kp, frames=coincide))[0]["torso_deg"] is None


@pytest.mark.parametrize(
    ("left", "right", "short"), [(150, 170, "left"), (170, 150, "right")]
)
def test_press_short_side(left, right, short):
    angles = [180 - a for a in CURL]  # starts low
    a = [*angles[:7], left, *angles[8:]]
    b = [*angles[:7], right, *angles[8:]]
    kp = _frames(a, right=b)
    rep, _ = _run(kp, "shoulder_press_front", "both")
    assert (rep["left_deg"], rep["right_deg"]) == (left, right)
    assert rep["side_gap_deg"] == rep["deviation_deg"] == 20
    assert rep["short_side"] == short and rep["torso_deg"] is None
    assert rep["faults"] == {
        "uneven_extension": 20,
        "incomplete_extension": 160,
        "lateral_lean": None,  # no hips in this hand-built signal
    }
    assert rep["flags"] == ["uneven_extension"]


def test_press_level_or_hidden_elbows():
    angles = [180 - a for a in CURL]
    kp = _frames(angles, right=angles)
    rep, _ = _run(kp, "shoulder_press_front", "both")
    assert rep["side_gap_deg"] == 0 and rep["short_side"] is None
    rep, _ = _run(_hide(kp, 700, 16), "shoulder_press_front", "both")
    assert rep["left_deg"] == 140 and rep["right_deg"] is None
    assert rep["side_gap_deg"] is rep["short_side"] is None


def reps(n=None, exercise="curl_side", faults=None, **columns):
    """Complete, unremarkable reps; each keyword overrides a measurement per rep."""
    faults = faults or {}
    n = n or len(next(iter([*columns.values(), *faults.values()]), [None] * 4))
    base = dict.fromkeys(KEYS)
    base.update(
        lowering_ms=1500,
        lifting_ms=1000,
        hold_ms=200,
        range_deg=100.0,
        deviation_deg=5.0,
        torso_deg=3.0,
    )
    return [
        {
            **base,
            "rep_id": i + 1,
            **{k: v[i] for k, v in columns.items()},
            "faults": {
                **CLEAN[exercise],
                **{k: v[i] for k, v in faults.items()},
            },
        }
        for i in range(n)
    ]


def patterns(rows, exercise="curl_side"):
    return find_patterns(rows, load_exercise(exercise), RULES)


def ids(rows, exercise="curl_side"):
    return [p["id"] for p in patterns(rows, exercise)]


def press(gaps, sides, **kwargs):
    n = len(gaps)
    return reps(
        exercise="shoulder_press_front",
        left_deg=[160.0] * n,
        right_deg=[160.0] * n,
        side_gap_deg=gaps,
        short_side=sides,
        torso_deg=[None] * n,
        **kwargs,
    )


def test_steady():
    assert patterns(reps()) == [
        {
            "id": "steady",
            "reps": [1, 2, 3, 4],
            "side": None,
            "from": None,
            "to": None,
            "unit": "",
        }
    ]
    assert ids(reps(3)) == []
    for key in ("lowering_ms", "lifting_ms", "hold_ms", "range_deg"):
        assert ids(reps(**{key: [None, *[reps()[0][key]] * 3]})) == []
    assert ids(press([0.0] * 4, [None] * 4), "shoulder_press_front") == ["steady"]
    assert ids(press([0.0, 0.0, 0.0, None], [None] * 4), "shoulder_press_front") == []
    assert ids(reps(exercise="bench_side", torso_deg=[None] * 4), "bench_side") == [
        "steady"
    ]
    for fault in CLEAN["squat_side"]:
        rows = reps(exercise="squat_side", faults={fault: [None, 100.0, 100.0, 100.0]})
        assert "steady" not in ids(rows, "squat_side")


@pytest.mark.parametrize("n", [1, 2, 3])
def test_short_sets_have_no_trend(n):
    rows = reps(
        lowering_ms=[3000, 2000, 1100][-n:],
        lifting_ms=[600, 1500, 3000][-n:],
        range_deg=[150.0, 100.0, 50.0][-n:],
        deviation_deg=[0.0, 20.0, 40.0][-n:],
    )
    assert ids(rows) == []


@pytest.mark.parametrize(("last", "fires"), [(12.9, False), (13.0, True), (13.1, True)])
def test_deviation_grows(last, fires):
    found = patterns(reps(deviation_deg=[5.0, 90.0, 0.0, last]))
    if not fires:
        assert [p["id"] for p in found] == ["steady"]
    else:
        assert found == [
            {
                "id": "deviation_grows",
                "reps": [4],
                "side": None,
                "from": 5.0,
                "to": last,
                "unit": "deg",
            }
        ]


@pytest.mark.parametrize(("last", "fires"), [(88.1, False), (88.0, True), (87.9, True)])
def test_range_shorter(last, fires):
    rows = reps(range_deg=[100.0, 100.0, 100.0, last])
    assert ids(rows) == (["range_shorter"] if fires else ["steady"])


def test_trend_uses_thirds_of_the_measured_reps():
    # Seven reps, six measured: two against two.
    rows = reps(range_deg=[100.0, 110.0, None, 50.0, 60.0, 88.0, 92.0])
    (found,) = patterns(rows)
    assert (found["reps"], found["from"], found["to"]) == ([6, 7], 105.0, 90.0)


@pytest.mark.parametrize(
    ("value", "fires"), [(14.9, False), (15.0, True), (15.1, True)]
)
def test_torso_moves(value, fires):
    rows = reps(torso_deg=[value] * 4)
    assert ids(rows) == (["torso_moves"] if fires else ["steady"])
    squat = reps(exercise="squat_side", torso_deg=[value] * 4)
    assert ids(squat, "squat_side") == ["steady"]


def test_torso_moves_needs_two_measured_reps():
    assert ids(reps(torso_deg=[40.0, None, None])) == []
    (found,) = patterns(reps(torso_deg=[40.0, None, 20.0]))
    assert (found["reps"], found["from"], found["to"]) == ([1, 3], None, 30.0)


@pytest.mark.parametrize(
    ("key", "name", "limit"),
    [("lowering_ms", "lowering_brief", 1000), ("lifting_ms", "lifting_brief", 500)],
)
def test_brief(key, name, limit):
    assert ids(reps(**{key: [limit - 1] * 2})) == [name]
    assert ids(reps(**{key: [limit] * 2})) == []
    assert ids(reps(**{key: [limit + 1] * 2})) == []
    assert ids(reps(**{key: [100, None, None]})) == []
    (found,) = patterns(reps(**{key: [100, None, 200]}))
    assert (found["reps"], found["to"], found["unit"]) == ([1, 3], 150, "ms")


@pytest.mark.parametrize(
    ("key", "before", "after", "name"),
    [
        ("lowering_ms", 2000, 1400, "lowering_faster"),
        ("lowering_ms", 2000, 2600, "lowering_slower"),
        ("lifting_ms", 2000, 1400, "lifting_faster"),
        ("lifting_ms", 2000, 2600, "lifting_slower"),
        # Below 667 ms the absolute floor decides.
        ("lowering_ms", 1400, 1600, None),
        ("lifting_ms", 600, 800, "lifting_slower"),
        ("lifting_ms", 600, 799, None),
        ("lifting_ms", 2000, 1401, None),
    ],
)
def test_tempo(key, before, after, name):
    rows = reps(**{key: [before, before, before, after]})
    assert ids(rows) == ([name] if name else ["steady"])


@pytest.mark.parametrize(
    ("gaps", "sides", "expected"),
    [
        ([15.1, 15.1, 0.0, 0.0], ["left", "left", None, None], [1, 2]),
        ([15.0, 15.0, 15.0, 15.0], ["left"] * 4, None),
        ([20.0, 0.0, 0.0, 0.0], ["left", None, None, None], None),
        ([20.0, 20.0, 0.0, 0.0, 0.0], ["left", "left", None, None, None], None),
        ([20.0, 20.0, None, None, 0.0], ["left", "left", None, None, None], [1, 2]),
        ([20.0] * 4, ["left", "right", "left", "right"], None),
        ([20.0] * 5, ["left", "right", "right", "left", "right"], [2, 3, 5]),
    ],
)
def test_side_shorter(gaps, sides, expected):
    found = patterns(press(gaps, sides), "shoulder_press_front")
    side = [p for p in found if p["id"] == "side_shorter"]
    assert [p["reps"] for p in side] == ([expected] if expected else [])


def test_side_shorter_shape():
    (found,) = patterns(
        press([17.0, 17.5, 2.0], ["right", "right", "left"]), "shoulder_press_front"
    )
    assert found == {
        "id": "side_shorter",
        "reps": [1, 2],
        "side": "right",
        "from": None,
        "to": 17.2,  # 17.25, half to even
        "unit": "deg",
    }


def test_all_patterns_keep_their_order():
    # Every group at once on a card with a growing second and third fault.
    rows = reps(
        exercise="shoulder_press_front",
        faults={
            "uneven_extension": [0.0, 0.0, 0.0, 30.0],
            "incomplete_extension": [140.0, 140.0, 140.0, 120.0],
            "lateral_lean": [12.0, 12.0, 12.0, 30.0],
        },
        deviation_deg=[0.0, 0.0, 0.0, 30.0],
        range_deg=[100.0, 100.0, 100.0, 50.0],
        side_gap_deg=[20.0] * 4,
        short_side=["left"] * 4,
        lowering_ms=[900, 900, 900, 200],
        lifting_ms=[400, 400, 400, 100],
    )
    head = [
        "side_shorter",
        "fault_always.incomplete_extension",
        "fault_always.lateral_lean",
        "deviation_grows",
        "fault_grows.incomplete_extension",
        "fault_grows.lateral_lean",
        "range_shorter",
        "lowering_brief",
        "lifting_brief",
    ]
    found = ids(rows, "shoulder_press_front")
    assert found == [*head, "lowering_faster", "lifting_faster"]
    for row, lowering, lifting in zip(
        rows, [100, 100, 100, 800], [100, 100, 100, 400], strict=True
    ):
        row.update(lowering_ms=lowering, lifting_ms=lifting)
    found = ids(rows, "shoulder_press_front")
    assert found == [*head, "lowering_slower", "lifting_slower"]


def test_fault_always():
    rows = reps(faults={"torso_swing": [16.0, None, 17.0]})
    assert patterns(rows) == [
        {
            "id": "fault_always.torso_swing",
            "reps": [1, 3],
            "side": None,
            "from": None,
            "to": 16.5,
            "unit": "deg",
        }
    ]
    # One evaluated rep is not "always"; the limit itself is not flagged.
    assert ids(reps(faults={"torso_swing": [16.0, None, None]})) == []
    assert ids(reps(3, faults={"torso_swing": [15.0, 15.0, 15.0]})) == []


def test_fault_some():
    rows = reps(faults={"short_range": [80.0, 100.0, 85.0]})
    (found,) = patterns(rows)
    assert found["id"] == "fault_some.short_range"
    assert (found["reps"], found["to"]) == ([1, 3], 82.5)
    assert ids(reps(faults={"short_range": [80.0, 100.0, 100.0]})) == []


def test_steady_does_not_cover_a_fault():
    rows = reps(faults={"torso_swing": [16.0, 3.0, 3.0, 3.0]})
    assert ids(rows) == ["steady"]  # one flagged rep is not a pattern
    rows = reps(faults={"torso_swing": [16.0, 16.0, 3.0, 3.0]})
    assert ids(rows) == ["fault_some.torso_swing"]


@pytest.mark.parametrize(
    ("fault", "values", "fires"),
    [
        ("torso_swing", [3.0, 3.0, 3.0, 10.9], False),
        ("torso_swing", [3.0, 3.0, 3.0, 11.0], True),
        ("short_range", [110.0, 110.0, 110.0, 102.0], True),  # below: going down
        ("short_range", [100.0, 100.0, 100.0, 110.0], False),
    ],
)
def test_fault_grows(fault, values, fires):
    found = patterns(reps(faults={fault: values}))
    name = f"fault_grows.{fault}"
    assert [p["id"] for p in found] == ([name] if fires else ["steady"])
    if fires:
        assert (found[0]["reps"], found[0]["from"], found[0]["to"]) == (
            [4],
            values[0],
            values[-1],
        )


def test_fault_grows_outside_and_ratio():
    cfg = load_exercise("curl_side")
    first, _, third = cfg.faults
    wrist = replace(
        third,
        id="wrist",
        measure="wrist_leg",
        flag="outside",
        limit=(0.2, 0.5),
        grows=0.1,
    )
    cfg = replace(cfg, faults=(first, cfg.faults[1], wrist))

    def found(values):
        rows = reps(faults={"wrist": values})
        for row in rows:
            del row["faults"]["short_range"]
        return find_patterns(rows, cfg, RULES)

    # Moving further outside on either end, never moving inside the interval.
    assert [p["id"] for p in found([0.5, 0.5, 0.5, 0.6])] == ["fault_grows.wrist"]
    assert [p["id"] for p in found([0.2, 0.2, 0.2, 0.1])] == ["fault_grows.wrist"]
    assert [p["id"] for p in found([0.25, 0.3, 0.3, 0.45])] == ["steady"]
    (always,) = found([0.11, 0.13, 0.13, 0.11])
    assert (always["id"], always["to"], always["unit"]) == (
        "fault_always.wrist",
        0.12,
        "ratio",
    )


def test_growth_replaces_some_but_not_always():
    some = reps(faults={"torso_swing": [3.0, 16.0, 16.0, 30.0]})
    assert ids(some) == ["fault_grows.torso_swing"]
    always = reps(faults={"torso_swing": [16.0, 16.0, 16.0, 30.0]})
    assert ids(always) == [
        "fault_always.torso_swing",
        "fault_grows.torso_swing",
    ]
    drift = reps(
        faults={"upper_arm_drift": [0.0, 25.0, 25.0, 30.0]},
        deviation_deg=[0.0, 25.0, 25.0, 30.0],
    )
    assert ids(drift) == ["deviation_grows"]


def test_twin_replaces_always_and_some():
    sway = reps(faults={"torso_swing": [20.0] * 4}, torso_deg=[20.0] * 4)
    assert ids(sway) == ["torso_moves"]
    # Flagged in only half of the reps, but the mean does not reach torso_moves.
    half = [16.0, 16.0, 3.0, 3.0]
    assert ids(reps(faults={"torso_swing": half}, torso_deg=half)) == [
        "fault_some.torso_swing"
    ]
    gaps = [20.0, 20.0, 20.0, 20.0]
    uneven = press(gaps, ["left"] * 4, faults={"uneven_extension": gaps})
    assert ids(uneven, "shoulder_press_front") == ["side_shorter"]
    # Alternating sides: no side_shorter, so the fault speaks for itself.
    uneven = press(gaps, ["left", "right"] * 2, faults={"uneven_extension": gaps})
    assert ids(uneven, "shoulder_press_front") == ["fault_always.uneven_extension"]
