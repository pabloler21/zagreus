"""The posture family on hand-placed points, and the CLI over all the cards."""

import json
import math
from dataclasses import replace

import pytest

from analysis.__main__ import main
from analysis.config import EXERCISES, load_exercise
from analysis.measures import value_at
from analysis.movement import recognize
from analysis.pose import Frame, Keypoints, Landmark, save_keypoints
from tests.analysis.helpers import wave

SIZE = 800


def _step(origin, deg, length):
    """`length` px from origin, `deg` clockwise from straight up."""
    a = math.radians(deg)
    return origin[0] + length * math.sin(a), origin[1] - length * math.cos(a)


def _frame(t, points):
    lms = [Landmark(0, 0, 0, 0)] * 33
    for i, (x, y) in points.items():
        lms[i] = Landmark(x / SIZE, y / SIZE, 0, 1)
    return Frame(t, lms)


def _clip(bodies):
    return Keypoints("set.mp4", SIZE, SIZE, bodies[-1][0], [_frame(*b) for b in bodies])


def push_up(*, torso=80, legs=260, wrists_up=False, width=10, ankle_slide=0):
    """`width` in px, or a function of t_ms."""
    """A side plank where only the near elbow bends, twice."""
    bodies = []
    for t, angle in wave(2, low=70, high=170):
        points = {}
        for side in (0, 1):
            hip = 300 + side * (width(t) if callable(width) else width), 400
            shoulder = _step(hip, torso, 160)
            elbow = _step(shoulder, 0 if wrists_up else 180, 80)
            wrist = _step(elbow, (0 if wrists_up else 180) + 180 - angle, 60)
            slide = ankle_slide if angle < 120 else 0
            ankle = _step(hip, legs, 200)
            points[25 + side] = _step(hip, legs, 100)
            points |= {11 + side: shoulder, 23 + side: hip, 13 + side: elbow}
            points |= {15 + side: wrist, 27 + side: (ankle[0] + slide, ankle[1])}
        bodies.append((t, points))
    return _clip(bodies)


def pull(width=100, cycles=2):
    """A front pull with both hands above the shoulders, twice."""
    bodies = []
    for t, angle in wave(cycles, low=60, high=170):
        points = {}
        for side, sign in enumerate((-1, 1)):
            shoulder = 400 + sign * width / 2, 400
            elbow = _step(shoulder, sign * 30, 80)
            wrist = _step(elbow, sign * (30 - (180 - angle)), 80)
            points |= {11 + side: shoulder, 13 + side: elbow, 15 + side: wrist}
            points[23 + side] = shoulder[0], 560
        bodies.append((t, points))
    return _clip(bodies)


def _status(kp, cfg=None, **limits):
    cfg = cfg or load_exercise("push_up")
    cfg = replace(cfg, recognition={**cfg.recognition, **limits})
    return recognize(kp, [cfg], exercise=cfg.exercise)


def _hide(kp, index, when=lambda t: True):
    frames = []
    for f in kp.frames:
        points = list(f.landmarks)
        if when(f.t_ms):
            points[index] = replace(points[index], visibility=0)
        frames.append(replace(f, landmarks=points))
    return replace(kp, frames=frames)


def test_a_plank_with_every_check_is_recognized():
    (match,), status = _status(push_up())
    assert status == "recognized" and len(match.reps) == 2
    assert [r.n for r in match.reps] == [1, 2]


@pytest.mark.parametrize(
    "change",
    [
        {"torso": 20, "legs": 200},  # trunk outside the interval
        {"wrists_up": True},
        {"legs": 190},  # bent hips
    ],
)
def test_a_wrong_posture_is_not_a_candidate(change):
    assert _status(push_up(**change)) == ([], "unknown")
    assert _status(push_up(**change, width=120)) == ([], "unknown")


def test_only_the_view_wrong_is_unsupported():
    assert _status(push_up(width=120)) == ([], "unsupported_view")
    # The far shoulder never seen: the view is not proven.
    assert _status(_hide(push_up(), 12)) == ([], "unsupported_view")


@pytest.mark.parametrize("index", [15, 16])
def test_a_frame_without_the_points_reads_its_neighbour(index):
    cfg = load_exercise("pull_up")
    kp = pull(cycles=2.25)
    (match,), _ = _status(kp, cfg)
    shared = match.reps[0].end_ms
    assert shared == match.reps[1].start_ms
    hidden = _hide(kp, index, lambda t: t == shared)
    (match,), status = _status(hidden, cfg)
    assert status == "recognized" and len(match.reps) == 2
    # The fault values stay strict: no neighbour for them.
    for rep in match.reps:
        assert value_at(hidden, match, "elbow", "rest_min", rep) is None


def test_no_visible_frame_within_max_gap_drops_the_rep():
    kp = push_up()
    (match,), _ = _status(kp)
    end = match.reps[-1].end_ms
    gap = load_exercise("push_up").max_gap_ms
    # The knee is not part of the rep signal, so the reps stay where they were.
    (match,), _ = _status(_hide(kp, 25, lambda t: t > end - gap + 50))
    assert len(match.reps) == 2
    (match,), _ = _status(_hide(kp, 25, lambda t: t > end - gap - 50))
    assert len(match.reps) == 1


def test_the_view_is_decided_once_for_the_whole_set():
    # Limit 0.45 of a 160 px torso is 72 px, and the reps jitter around it.
    (match,), status = _status(push_up(width=lambda t: 70 if t <= 2000 else 74))
    assert status == "recognized" and len(match.reps) == 2
    wide = push_up(width=lambda t: 74 if t <= 2000 else 70)
    assert _status(wide) == ([], "unsupported_view")


def test_intervals_are_inclusive():
    kp = push_up()
    (match,), _ = _status(kp)
    trunk = value_at(kp, match, "trunk", "turn", match.reps[0])
    assert _status(kp, trunk_deg=(trunk, trunk))[1] == "recognized"
    assert _status(kp, trunk_deg=(trunk + 0.1, 110))[1] == "unknown"


def test_ankle_travel():
    # 24 px on a 160 px torso is 0.15.
    kp = push_up(ankle_slide=24)
    assert _status(kp, max_ankle_travel_ratio=0.16, joint_deg={})[1] == "recognized"
    assert _status(kp, max_ankle_travel_ratio=0.14, joint_deg={})[1] == "unknown"


def test_wrists_above_both_arms():
    cfg = load_exercise("pull_up")
    (match,), status = _status(pull(), cfg)
    assert status == "recognized" and match.side == "both"
    kp = pull()
    for f in kp.frames:
        f.landmarks[16] = replace(f.landmarks[16], y=0.9)
    assert _status(kp, cfg, wrists="above")[0] == []


def test_lying_press_minimum_torso_tilt():
    flat, incline = load_exercise("bench_side"), load_exercise("incline_press")
    bodies = []
    for t, angle in wave(2, start="max", low=70, high=170):
        points = {11: (300, 400), 12: (310, 400), 23: (500, 400), 24: (510, 400)}
        half = (180 - angle) / 2
        points[13] = _step(points[11], -half, 80)
        points[15] = _step(points[13], half, 80)
        bodies.append((t, points))
    kp = _clip(bodies)
    assert recognize(kp, [flat])[1] == "recognized"
    assert recognize(kp, [incline]) == ([], "unknown")


def _report(tmp_path, kp, *args):
    path = tmp_path / "k.json"
    save_keypoints(kp, path)
    common = ["set.mp4", "--keypoints", str(path), "--out", str(tmp_path)]
    assert main([*common, *args]) == 0
    return json.loads((tmp_path / "set.report.json").read_text(encoding="utf-8"))


def test_an_ambiguous_set_lists_candidates_without_a_score(tmp_path):
    report = _report(tmp_path, pull(), "--experimental")
    assert report["status"] == "ambiguous"
    assert report["candidates"] == ["pull_up", "pulldown"]
    assert report["exercise"] is None and report["reps"] == []
    assert "feedback" not in report and "coaching" not in report


@pytest.mark.parametrize("name", EXERCISES)
def test_cli_runs_every_card(tmp_path, name):
    for kp in (push_up(), pull()):
        report = _report(tmp_path, kp, "--exercise", name, "--experimental")
        assert report["status"] in {"recognized", "unsupported_view", "unknown"}
    assert _report(tmp_path, push_up())["status"]
