"""Measured values on hand-placed points, in a tall frame so x and y differ."""

import math
from dataclasses import replace

import pytest

from analysis.coaching import summarize
from analysis.config import EXERCISES, load_coaching, load_exercise
from analysis.measures import excess, rounded, value_at
from analysis.movement import Match, feedback, recognize
from analysis.pose import Frame, Keypoints, Landmark
from analysis.report import detect_cycles
from analysis.reps import Rep
from tests.analysis.helpers import wave

W, H = 400, 800
REP = Rep(1, 0, 100, 200, 0, 0)


def _step(origin, deg, length=80):
    """`length` px from origin, `deg` clockwise from straight up."""
    a = math.radians(deg)
    return origin[0] + length * math.sin(a), origin[1] - length * math.cos(a)


def _body(*, torso=0, upper=180, fore=180, thigh=180, shin=180):
    """One side's headings in degrees. The other side is the same, 40 px right."""
    points = {}
    for side, dx in enumerate((0, 40)):
        hip = 150 + dx, 500
        shoulder = _step(hip, torso, 160)
        elbow = _step(shoulder, upper)
        knee = _step(hip, thigh)
        points[23 + side], points[11 + side] = hip, shoulder
        points[13 + side], points[15 + side] = elbow, _step(elbow, fore)
        points[25 + side], points[27 + side] = knee, _step(knee, shin)
    return points


def _kp(*bodies, mirror=False, hidden=(), times=None):
    """One frame per body, 100 ms apart. `hidden` is (frame, landmark)."""
    frames = []
    for n, body in enumerate(bodies):
        points = [Landmark(0, 0, 0, 0)] * 33
        for i, (x, y) in body.items():
            seen = 0 if (n, i) in hidden else 1
            points[i] = Landmark((W - x if mirror else x) / W, y / H, 0, seen)
        frames.append(Frame(times[n] if times else n * 100, points))
    return Keypoints("v.mp4", W, H, frames[-1].t_ms, frames)


def _value(kp, name, at="turn", side="left", exercise="curl_side", rep=REP):
    match = Match(load_exercise(exercise), side, [rep])
    return value_at(kp, match, name, at, rep)


@pytest.mark.parametrize("mirror", [False, True])
@pytest.mark.parametrize(
    ("name", "body", "expected"),
    [
        ("elbow", {"upper": 180, "fore": 90}, 90),
        ("armpit", {"upper": 150}, 30),
        ("knee", {"thigh": 180, "shin": 210}, 150),
        ("hip", {"torso": 20, "thigh": 180}, 160),
        ("trunk", {"torso": -25}, 25),
        ("lateral", {"torso": 12}, 12),
    ],
)
def test_angles(name, body, expected, mirror):
    kp = _kp(_body(), _body(**body), _body(), mirror=mirror)
    assert _value(kp, name) == pytest.approx(expected)


@pytest.mark.parametrize(
    ("name", "hidden"),
    [
        ("elbow", 15),
        ("armpit", 23),
        ("knee", 27),
        ("hip", 25),
        ("trunk", 11),
        ("lateral", 24),
        ("side_gap", 16),
    ],
)
def test_a_hidden_point_is_null_not_zero(name, hidden):
    kp = _kp(_body(), _body(), _body(), hidden={(1, hidden)})
    assert _value(kp, name, side="left") is None


def test_both_sides_average_and_gap():
    body = _body(fore=90)
    body[16] = _step(body[14], 120)  # right elbow at 120 degrees, left at 90
    kp = _kp(body, body, body)
    press = {"exercise": "shoulder_press_front", "side": "both"}
    assert _value(kp, "elbow", **press) == pytest.approx(105)
    assert _value(kp, "side_gap", **press) == pytest.approx(30)
    kp = _kp(body, body, body, hidden={(1, 16)})
    assert _value(kp, "elbow", **press) is None


def test_trunk_of_both_sides_uses_the_centres():
    body = _body()
    body[11] = body[11][0] - 60, body[11][1]
    body[12] = body[12][0] + 60, body[12][1]  # leans cancel at the centres
    kp = _kp(body, body, body)
    assert _value(kp, "trunk", side="both") == pytest.approx(0)
    assert _value(kp, "trunk", side="left") > 0


def test_moments():
    # 20, 90, 50 deg, and one more frame so the rep is not cut by the recording.
    bodies = _body(fore=20), _body(fore=90), _body(fore=50), _body()
    kp = _kp(*bodies)
    assert _value(kp, "elbow", "turn") == pytest.approx(90)
    assert _value(kp, "elbow", "rest_min") == pytest.approx(20)
    assert _value(kp, "elbow", "rest_max") == pytest.approx(50)
    assert _value(kp, "elbow", "change") == pytest.approx(70)
    assert _value(kp, "elbow", "range") == pytest.approx(70)
    hidden = _kp(*bodies, hidden={(2, 15)})
    assert _value(hidden, "elbow", "rest_min") is None
    assert _value(hidden, "elbow", "rest_max") is None
    assert _value(hidden, "elbow", "range") == pytest.approx(70)
    hidden = _kp(_body(), _body(), _body(), hidden={(1, 15), (2, 15)})
    assert _value(hidden, "elbow", "range") is None
    assert _value(hidden, "elbow", "change") is None


@pytest.mark.parametrize("at", ["rest_min", "rest_max"])
def test_rest_needs_the_recording_to_go_on(at):
    body = _body(fore=20)
    assert _value(_kp(body, body, body), "elbow", at) is None
    limit = load_exercise("curl_side").max_gap_ms
    for after, known in ((limit, True), (limit + 1, False)):
        kp = _kp(body, body, body, body, times=[0, 100, 200, 200 + after])
        assert (_value(kp, "elbow", at) is not None) == known
    # The later observation must be of the rep signal joint, on all its sides.
    kp = _kp(body, body, body, body, hidden={(3, 15)})
    assert _value(kp, "elbow", at) is None
    press = {"exercise": "shoulder_press_front", "side": "both"}
    kp = _kp(body, body, body, body, hidden={(3, 16)})
    assert _value(kp, "elbow", at, **press) is None


def _squats(points):
    """Coaching of a knee signal given as (t_ms, degrees)."""
    frames = []
    for t, angle in points:
        marks = [Landmark(0, 0, 0, 0)] * 33
        knee = 200, 500
        for i, xy in ((11, (200, 240)), (23, (200, 400)), (25, knee)):
            marks[i] = Landmark(xy[0] / W, xy[1] / H, 0, 1)
        x, y = _step(knee, angle, 100)  # the hip is straight above the knee
        marks[27] = Landmark(x / W, y / H, 0, 1)
        frames.append(Frame(t, marks))
    kp = Keypoints("v.mp4", W, H, points[-1][0], frames)
    cfg = load_exercise("squat_side")
    side, reps = detect_cycles(kp, cfg)
    match = Match(cfg, side, reps)
    return summarize(kp, match, feedback(kp, match), load_coaching())


def test_a_set_cut_before_full_extension_is_not_a_trend():
    full = wave(4, low=70, high=175)
    out = _squats([p for p in full if p[0] <= 7700])
    values = [r["faults"]["incomplete_rise"] for r in out["reps"]]
    assert values[:3] == [175, 175, 175] and values[3] is None
    assert "fault_grows.incomplete_rise" not in [p["id"] for p in out["patterns"]]
    # With a normal tail every rep is measured.
    tail = [(full[-1][0] + 67 * n, full[-1][1]) for n in range(1, 8)]
    out = _squats(full + tail)
    assert [r["faults"]["incomplete_rise"] for r in out["reps"]] == [175] * 4


def test_trunk_change_is_signed():
    kp = _kp(_body(torso=-10), _body(torso=10), _body())
    assert _value(kp, "trunk", "change") == pytest.approx(20)
    assert _value(kp, "trunk", "turn") == pytest.approx(10)


def test_a_missing_frame_is_null():
    kp = _kp(_body(), _body(), _body())
    kp = replace(kp, frames=[kp.frames[0], kp.frames[2]])
    assert _value(kp, "elbow") is None


@pytest.mark.parametrize("mirror", [False, True])
def test_wrist_return(mirror):
    start, end = _body(upper=90, fore=0), _body(upper=90, fore=20)
    kp = _kp(start, _body(upper=150, fore=0), end, mirror=mirror)
    cfg = load_exercise("bench_side")
    cfg = replace(cfg, recognition={**cfg.recognition, "min_top_angle_deg": 1})
    match = Match(cfg, "left", [REP])
    moved = value_at(kp, match, "wrist_return", "rep", REP)
    u, v = (
        (body[15][0] - body[11][0], body[15][1] - body[11][1]) for body in (start, end)
    )
    expected = abs(math.degrees(math.atan2(v[1], v[0]) - math.atan2(u[1], u[0])))
    assert moved == pytest.approx(expected) and moved > 1
    hidden = _kp(start, _body(upper=150, fore=0), end, hidden={(2, 15)})
    assert value_at(hidden, match, "wrist_return", "rep", REP) is None


def test_rounding_and_excess():
    assert rounded(12.25, "deg") == 12.2 and rounded(0.125, "ratio") == 0.12
    assert rounded(12.5, "ms") == 12 and isinstance(rounded(12.5, "ms"), int)
    assert rounded(None, "deg") is None
    above, below = (
        load_exercise("curl_side").faults[0],
        load_exercise("curl_side").faults[2],
    )
    assert (excess(25, above), excess(20, above), excess(85, below)) == (5, 0, 5)
    outside = replace(above, flag="outside", limit=(10, 20))
    assert [excess(v, outside) for v in (7, 10, 15, 20, 24)] == [3, 0, 0, 0, 4]


def _legs(front=0, knee=(90, 120)):
    """A lunge facing +x: leg `front` is forward, feet point the way they face."""
    points = _body()
    for side in (0, 1):
        x = 300 if side == front else 120
        ankle = x, 700
        shin_top = ankle[0], ankle[1] - 100
        angle = knee[0] if side == front else knee[1]
        points[27 + side], points[25 + side] = ankle, shin_top
        points[23 + side] = _step(shin_top, 180 + angle, 100)
        points[29 + side] = x - 10, 720
        points[31 + side] = x + 40, 720
    return points


def _front(kp, **kwargs):
    return _value(kp, "front_knee", exercise="lunge", **kwargs)


@pytest.mark.parametrize("mirror", [False, True])
@pytest.mark.parametrize("front", [0, 1])
@pytest.mark.parametrize("side", ["left", "right"])
def test_front_knee_follows_the_front_leg(front, side, mirror):
    kp = _kp(*[_legs(front)] * 3, mirror=mirror)
    assert _front(kp, side=side) == pytest.approx(90)


def test_front_knee_with_alternating_legs():
    kp = _kp(_legs(0), _legs(0, (70, 120)), _legs(1, (100, 120)))
    assert _front(kp) == pytest.approx(70)
    assert _front(kp, rep=Rep(2, 100, 200, 200, 0, 0)) == pytest.approx(100)


@pytest.mark.parametrize("hidden", [23, 25, 27, 28])
def test_front_knee_never_falls_back_to_the_back_leg(hidden):
    assert _front(_kp(*[_legs(0)] * 3, hidden={(1, hidden)})) is None


def test_front_knee_needs_one_whole_foot_and_a_direction():
    body = _legs(1)
    assert _front(_kp(*[body] * 3, hidden={(1, 31)})) == pytest.approx(90)
    assert _front(_kp(*[body] * 3, hidden={(1, 31), (1, 30)})) is None
    # Feet with no direction, and level ankles.
    apart = {**body, 31: body[29], 32: body[30]}
    assert _front(_kp(*[apart] * 3)) is None
    level = {**body, 27: (body[28][0], 700)}
    assert _front(_kp(*[level] * 3)) is None


def _plank(hip_dy, ankle_x=500):
    return {11: (100, 300), 23: (300, 300 + hip_dy), 27: (ankle_x, 300)}


@pytest.mark.parametrize("mirror", [False, True])
def test_hip_sag_and_pike(mirror):
    bend = 2 * math.degrees(math.atan2(40, 200))
    for dy, sag, pike in ((40, bend, 0), (-40, 0, bend), (0, 0, 0)):
        kp = _kp(*[_plank(dy)] * 3, mirror=mirror)
        assert _value(kp, "hip_sag") == pytest.approx(sag, abs=1e-6)
        assert _value(kp, "hip_pike") == pytest.approx(pike, abs=1e-6)


def test_hip_line_needs_a_horizontal_extent():
    kp = _kp(*[_plank(40, ankle_x=100)] * 3)
    assert _value(kp, "hip_sag") is _value(kp, "hip_pike") is None
    kp = _kp(*[_plank(40)] * 3, hidden={(1, 27)})
    assert _value(kp, "hip_sag") is _value(kp, "hip_pike") is None


@pytest.mark.parametrize("mirror", [False, True])
def test_wrist_leg_is_the_distance_to_the_nearer_segment(mirror):
    # A bent knee: hip (200, 400), knee (300, 500), ankle (200, 600). Torso 160.
    body = {11: (200, 240), 23: (200, 400), 25: (300, 500), 27: (200, 600)}

    def read(wrist, **kwargs):
        frame = {**body, 15: wrist}
        return _value(_kp(frame, frame, frame, mirror=mirror, **kwargs), "wrist_leg")

    assert read((250, 550)) == pytest.approx(0, abs=1e-9)  # touching the shin
    assert read((250, 450)) == pytest.approx(0, abs=1e-9)  # touching the thigh
    # Past the ankle the segment ends: the straight line would give less.
    assert read((200, 680)) == pytest.approx(0.5)
    for hidden in (11, 23, 25, 27, 15):
        assert read((250, 550), hidden={(1, hidden)}) is None


def test_hip_height_over_the_torso_at_the_start():
    start = {11: (200, 340), 23: (200, 500)}
    turn = {11: (200, 400), 23: (300, 468)}  # a shorter torso at the turn
    kp = _kp(start, turn, start)
    assert _value(kp, "hip_height", "change") == pytest.approx(0.2)
    for hidden in ((0, 11), (0, 23), (1, 23)):
        kp = _kp(start, turn, start, hidden={hidden})
        assert _value(kp, "hip_height", "change") is None


LONG = Rep(1, 0, 300, 400, 0, 0)


def _leans(*degrees, **kwargs):
    return _kp(*[_body(torso=d) for d in degrees], **kwargs)


def _first(kp, at):
    return _value(kp, "trunk", at, rep=LONG)


def test_first_max_and_rise_stop_at_the_turn():
    kp = _leans(10, 20, 50, 30, 80)
    assert _first(kp, "first_max") == pytest.approx(50)
    assert _first(kp, "first_rise") == pytest.approx(40)


@pytest.mark.parametrize("frame", [0, 3])
def test_first_max_needs_start_and_turn(frame):
    kp = _leans(10, 20, 50, 30, 80, hidden={(frame, 11)})
    assert _first(kp, "first_max") is _first(kp, "first_rise") is None


def test_first_max_does_not_cross_a_long_gap():
    limit = load_exercise("curl_side").max_gap_ms
    rep = Rep(1, 0, limit + 100, limit + 200, 0, 0)
    times = [0, 100, limit + 100, limit + 200]
    kp = _leans(10, 20, 30, 10, times=times)
    assert _value(kp, "trunk", "first_max", rep=rep) == pytest.approx(30)
    kp = _leans(10, 20, 30, 10, times=times, hidden={(1, 11)})
    assert _value(kp, "trunk", "first_max", rep=rep) is None
    assert _value(kp, "trunk", "first_rise", rep=rep) is None


def test_lifting_ms_is_the_measured_phase():
    cfg = replace(load_exercise("crunch"), smooth_window_ms=1)
    # Hip angle 90 -> 60 -> 90, sampled every 100 ms.
    angles = [0, 0, 0, 5, 15, 25, 30, 30, 25, 15, 5, 0, 0]
    kp = _leans(*[90 + a * -1 for a in angles])
    rep = Rep(1, 0, 600, 1200, 60, 90)
    match = Match(cfg, "left", [rep])
    out = summarize(kp, match, feedback(kp, match), load_coaching())["reps"][0]
    assert out["lifting_ms"] is not None
    assert out["faults"]["rushed"] == out["lifting_ms"]
    kp = _leans(*[90 - a for a in angles], hidden={(i, 11) for i in range(6)})
    out = summarize(kp, match, feedback(kp, match), load_coaching())["reps"][0]
    assert out["lifting_ms"] is None and out["faults"]["rushed"] is None


@pytest.mark.parametrize("name", EXERCISES)
def test_every_card_measures_and_describes_a_rep(name):
    cfg = load_exercise(name)
    body = _legs()
    kp = _kp(body, body, body)
    side = "both" if cfg.side == "both_mean" else "left"
    match = Match(cfg, side, [REP])
    out = summarize(kp, match, feedback(kp, match), load_coaching())
    assert list(out["reps"][0]["faults"]) == [f.id for f in cfg.faults]
    recognize(kp, [cfg], exercise=name)
