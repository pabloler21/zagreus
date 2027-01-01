"""Analytical two-link arms, independent of the evaluation fixtures."""

import json
import math
from dataclasses import replace

import pytest

import analysis.__main__
from analysis.__main__ import main
from analysis.config import load_exercise
from analysis.movement import feedback, recognize
from analysis.pose import Frame, Keypoints, Landmark, save_keypoints
from analysis.report import analyze
from tests.analysis.helpers import keypoints_from_angles, wave

LEGACY = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")


@pytest.fixture(scope="module")
def profiles():
    return [load_exercise(name) for name in LEGACY]


def bench_set(*headings, right=False, mirror=False, size=(800, 480), top=174):
    """Each pair of successive headings defines one full top-to-top cycle."""
    width, height = size
    frames = []
    for step in range((len(headings) - 1) * 20 + 1):
        cycle = min(step // 20, len(headings) - 2)
        fraction = step / 20 - cycle
        heading = headings[cycle] * (1 - fraction) + headings[cycle + 1] * fraction
        bend = (180 - top) / 2 + 50 * math.sin(math.pi * fraction) ** 2

        def point(x, y):
            return Landmark(0.5 + (-x if mirror else x) / width, 0.6 + y / height, 0, 1)

        def link(deg):
            theta = math.radians(deg)
            return 80 * math.sin(theta), -80 * math.cos(theta)

        x, y = link(heading - bend)
        dx, dy = link(heading + bend)
        points = [Landmark(0, 0, 0, 0)] * 33
        offset = int(right)
        points[11 + offset] = point(0, 0)
        points[12 - offset] = point(12, 0)
        points[13 + offset] = point(x, y)
        points[15 + offset] = point(x + dx, y + dy)
        points[23 + offset] = point(120, 0)
        frames.append(Frame(step * 80, points))
    return Keypoints("unit.mp4", width, height, frames[-1].t_ms, frames)


@pytest.mark.parametrize("right", [True, False])
@pytest.mark.parametrize("mirror", [True, False])
@pytest.mark.parametrize("size", [(800, 480), (480, 800)])
def test_pixel_measurement_and_timing(profiles, right, mirror, size):
    kp = bench_set(-5, -5, 15, right=right, mirror=mirror, size=size)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized" and match.config.exercise == "bench_side"
    assert match.side == ("right" if right else "left")
    assert [(r.start_ms, r.turn_ms, r.end_ms) for r in match.reps] == [
        (0, 800, 1600),
        (1600, 2400, 3200),
    ]
    result = feedback(kp, match)
    assert result["assessed"] == result["total"] == 2
    assert result["score"] == 9
    first, second = result["reps"]
    assert first["metric"] == second["metric"] == "bench_return_drift"
    assert first["value_deg"] == 0 and not first["flags"]
    assert second["value_deg"] == 20 and second["score"] == 8
    assert second["rep_id"] == 2 and second["t_ms"] == 2400
    assert second["flags"][0]["excess_deg"] == 10
    # The smoothed extrema are narrower than the raw 174 - 74 degree range.
    assert first["elbow_rom_deg"] == second["elbow_rom_deg"] == 100


@pytest.mark.parametrize(
    "heading,expected,flag,score",
    [
        (9.9, 9.9, False, 10),
        (10.04, 10, False, 10),
        (10.06, 10.1, True, 10),
        (36, 36, True, 6),
    ],
)
def test_round_before_strict_comparison_and_cap(
    profiles, heading, expected, flag, score
):
    kp = bench_set(-heading / 2, heading / 2)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized"
    (rep,) = feedback(kp, match)["reps"]
    assert rep["value_deg"] == expected and rep["score"] == score
    assert bool(rep["flags"]) == flag


def test_tie_keeps_left_arm(profiles):
    kp = bench_set(0, 18)
    for frame in kp.frames:
        for i in (14, 16):
            frame.landmarks[i] = frame.landmarks[12]
    (match,), status = recognize(kp, profiles)
    assert status == "recognized" and match.side == "left"
    assert feedback(kp, match)["score"] == 8.4


@pytest.mark.parametrize("missing", [0, 20, 40])
def test_unobserved_high_never_scores_even_at_a_trimmed_edge(profiles, missing):
    kp = bench_set(0, 20, 20)
    kp.frames[missing] = Frame(missing * 80, None)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized"
    result = feedback(kp, match)
    assert result["total"] == 2
    assert result["assessed"] == (0 if missing == 20 else 1)
    assert result["score"] == {0: 10, 20: None, 40: 8}[missing]
    for i, rep in enumerate(result["reps"]):
        if missing in (20 * i, 20 * i + 20):
            assert rep["value_deg"] is rep["score"] is None
            assert not rep["flags"] and rep["elbow_rom_deg"] is not None


def test_brief_gap_inside_descent_does_not_hide_the_return(profiles):
    kp = bench_set(0, 20)
    kp.frames[6] = Frame(480, None)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized"
    assert feedback(kp, match)["score"] == 8


@pytest.mark.parametrize("index", [0, -1])
def test_measurement_requires_the_exact_endpoint_timestamp(profiles, index):
    kp = bench_set(0, 20)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized"
    kp.frames.pop(index)
    result = feedback(kp, match)
    assert result["score"] is None and result["assessed"] == 0
    assert result["reps"][0]["elbow_rom_deg"] is not None


@pytest.mark.parametrize("index", [0, -1])
def test_both_phases_need_wrist_travel_even_with_a_full_elbow_cycle(profiles, index):
    kp = bench_set(0, 0)
    points = kp.frames[index].landmarks
    s = points[11]
    for i in (13, 15):
        p = points[i]
        points[i] = replace(p, x=s.x + 0.7 * (p.x - s.x), y=s.y + 0.7 * (p.y - s.y))
    assert recognize(kp, profiles) == ([], "unknown")


def test_moving_torso_with_planted_wrist_is_not_bench(profiles):
    kp = bench_set(0, 0)
    target = kp.frames[0].landmarks[15]
    for frame in kp.frames:
        w = frame.landmarks[15]
        for i in (11, 12, 13, 15, 23):
            p = frame.landmarks[i]
            frame.landmarks[i] = replace(
                p, x=p.x + target.x - w.x, y=p.y + target.y - w.y
            )
    assert recognize(kp, profiles) == ([], "unknown")


@pytest.mark.parametrize("index", [11, 13, 15])
def test_hidden_shared_top_cannot_borrow_the_other_arm(profiles, index):
    kp = bench_set(0, 20, 0)
    for frame in kp.frames:
        for i in (13, 15, 23):
            frame.landmarks[i + 1] = replace(frame.landmarks[i], visibility=0.7)
    points = kp.frames[20].landmarks
    points[index] = replace(points[index], visibility=0.1)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized" and match.side == "left"
    result = feedback(kp, match)
    assert result["total"] == 2 and result["assessed"] == 0


@pytest.mark.parametrize(
    "case",
    [
        "incline",
        "travel",
        "scale",
        "flip",
        "inverted",
        "short",
        "degenerate",
        "hidden_turn",
        "gap",
        "partial",
    ],
)
def test_insufficient_or_contradictory_motion(profiles, case):
    kp = bench_set(0, 0, top=140 if case == "short" else 174)
    if case == "partial":
        kp = replace(kp, frames=kp.frames[:15])
    if case == "gap":
        for i in range(4, 7):
            kp.frames[i] = Frame(i * 80, None)
    if case == "hidden_turn":
        kp.frames[10] = Frame(800, None)
    points = kp.frames[3].landmarks
    if case == "incline":
        points[23] = replace(points[23], y=0.7)
    if case == "flip":
        points[23] = replace(points[23], x=0.35)
    if case == "scale":
        points[23] = replace(points[23], x=0.75)
    if case == "travel":
        for i in (11, 12, 13, 15, 23):
            points[i] = replace(points[i], x=points[i].x + 0.04)
    if case == "degenerate":
        points[23] = points[11]
    if case == "inverted":
        for frame in kp.frames:
            for i in (13, 15):
                p = frame.landmarks[i]
                frame.landmarks[i] = replace(p, y=1.2 - p.y)
    assert recognize(kp, profiles) == ([], "unknown")


def test_wrong_view_and_explicit_profile(profiles):
    kp = bench_set(0, 0)
    cfg = load_exercise("bench_side")
    assert len(analyze(kp, cfg)[1]) == 1
    for frame in kp.frames:
        frame.landmarks[12] = replace(frame.landmarks[12], x=0.6)
    assert recognize(kp, profiles) == ([], "unsupported_view")
    assert analyze(kp, cfg) == ("left", [])
    assert recognize(replace(kp, frames=[Frame(0, None)]), profiles) == ([], "no_pose")


def test_a_complete_press_without_view_evidence_is_not_scored(profiles):
    kp = bench_set(0, 0)
    for frame in kp.frames:
        frame.landmarks[12] = replace(frame.landmarks[12], visibility=0)
    assert recognize(kp, profiles) == ([], "unsupported_view")
    assert analyze(kp, load_exercise("bench_side")) == ("left", [])


def test_bench_and_curl_are_ambiguous_together(profiles):
    kp = bench_set(0, 0, size=(100, 100))
    curl = keypoints_from_angles(wave(1))
    for frame in curl.frames:
        frame.landmarks[12] = Landmark(0.4, 0.3, 0, 1)
        frame.landmarks[23] = frame.landmarks[24] = Landmark(0.5, 0.7, 0, 1)
        kp.frames.append(replace(frame, t_ms=frame.t_ms + 2400))
    matches, status = recognize(replace(kp, duration_ms=4400), profiles)
    assert status == "ambiguous"
    assert {m.config.exercise for m in matches} == {"bench_side", "curl_side"}


def test_automatic_report(tmp_path, monkeypatch):
    monkeypatch.setattr(analysis.__main__, "EXERCISES", LEGACY)
    path = tmp_path / "points.json"
    save_keypoints(bench_set(0, 20), path)
    assert (
        main(
            [
                "unit.mp4",
                "--keypoints",
                str(path),
                "--experimental",
                "--out",
                str(tmp_path),
            ]
        )
        == 0
    )
    report = json.loads((tmp_path / "unit.report.json").read_text(encoding="utf-8"))
    assert report["schema"] == 2 and report["status"] == "recognized"
    assert report["exercise"] == "bench_side" and report["side"] == "left"
    assert report["feedback"]["reps"][0]["value_deg"] == 20
