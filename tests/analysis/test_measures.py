"""Measured values on hand-placed points, in a tall frame so x and y differ."""

import math
from dataclasses import replace

import pytest

from analysis.config import load_exercise
from analysis.measures import excess, rounded, value_at
from analysis.movement import Match
from analysis.pose import Frame, Keypoints, Landmark
from analysis.reps import Rep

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


def _kp(*bodies, mirror=False, hidden=()):
    """One frame per body at 0, 100, 200 ms. `hidden` is (frame, landmark)."""
    frames = []
    for n, body in enumerate(bodies):
        points = [Landmark(0, 0, 0, 0)] * 33
        for i, (x, y) in body.items():
            seen = 0 if (n, i) in hidden else 1
            points[i] = Landmark((W - x if mirror else x) / W, y / H, 0, seen)
        frames.append(Frame(n * 100, points))
    return Keypoints("v.mp4", W, H, 100 * len(bodies), frames)


def _value(kp, name, at="turn", side="left", exercise="curl_side"):
    match = Match(load_exercise(exercise), side, [REP])
    return value_at(kp, match, name, at, REP)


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
    kp = _kp(_body(fore=20), _body(fore=90), _body(fore=50))  # 20, 90, 50 deg
    assert _value(kp, "elbow", "turn") == pytest.approx(90)
    assert _value(kp, "elbow", "rest_min") == pytest.approx(20)
    assert _value(kp, "elbow", "rest_max") == pytest.approx(50)
    assert _value(kp, "elbow", "change") == pytest.approx(70)
    assert _value(kp, "elbow", "range") == pytest.approx(70)
    hidden = _kp(_body(fore=20), _body(fore=90), _body(), hidden={(2, 15)})
    assert _value(hidden, "elbow", "rest_min") is None
    assert _value(hidden, "elbow", "rest_max") is None
    assert _value(hidden, "elbow", "range") == pytest.approx(70)
    hidden = _kp(_body(), _body(), _body(), hidden={(1, 15), (2, 15)})
    assert _value(hidden, "elbow", "range") is None
    assert _value(hidden, "elbow", "change") is None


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
