"""Independent synthetic labels. Run this file as a module only to rebuild fixtures."""

import json
import math
from dataclasses import replace
from pathlib import Path

import pytest

import analysis.__main__
from analysis.__main__ import main
from analysis.config import load_exercise
from analysis.movement import recognize
from analysis.pose import Frame, Keypoints, Landmark, load_keypoints, save_keypoints
from tests.analysis.test_simulated_sets import simulate
from tests.bench_cases import bench_cases

GOLDEN = Path("eval/golden")
CASES = json.loads((GOLDEN / "labels.json").read_text())["cases"]
# labels.json describes the four original cards.
LEGACY = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")


@pytest.fixture(autouse=True)
def legacy_cards(monkeypatch):
    monkeypatch.setattr(analysis.__main__, "EXERCISES", LEGACY)


def squat(side=0, width=0.04, travel=0):
    frames = []
    for t in range(41):
        phase = (1 - math.cos(t * math.pi / 10)) / 2
        angle = math.radians((45 if t <= 20 else 27) * phase)
        length = 0.21
        hip = 0.9 - 2 * length * math.cos(angle)
        points = [Landmark(0, 0, 0, 0)] * 33
        points[11] = Landmark(0.5 - width / 2, hip - 0.25, 0, 1)
        points[12] = Landmark(0.5 + width / 2, hip - 0.25, 0, 1)
        points[23 + side] = Landmark(0.5, hip, 0, 1)
        points[25 + side] = Landmark(
            0.5 + length * math.sin(angle), 0.9 - length * math.cos(angle), 0, 1
        )
        points[27 + side] = Landmark(0.5 + phase * travel, 0.9, 0, 1)
        frames.append(Frame(t * 100, points))
    return Keypoints("squat.mp4", 720, 720, 4000, frames)


def bench_press():
    """Original low-high-low-high-low trace, with identical arms.

    At 0, 1000, 2000, 3000, 4000 ms the elbow angles are 85, 175, 85,
    175, 85 degrees. Only the interior 1000-3000 ms cycle has both highs.
    The wrist returns to the same point after dropping 156 px on a 252 px
    torso. Both shoulders coincide and the visibility tie selects the left.
    """
    frames = []
    for tick in range(41):
        phase = (1 - math.cos(tick * math.pi / 10)) / 2
        angle = math.radians(95 - phase * 90)
        elbow = 0.3 + 0.2 * math.sin(angle), 0.6 - 0.2 * math.cos(angle)
        points = [Landmark(0, 0, 0, 0)] * 33
        for side in (0, 1):
            points[11 + side] = Landmark(0.3, 0.6, 0, 1)
            points[13 + side] = Landmark(*elbow, 0, 1)
            points[15 + side] = Landmark(elbow[0], elbow[1] - 0.2, 0, 1)
            points[23 + side] = Landmark(0.65, 0.6, 0, 1)
        frames.append(Frame(tick * 100, points))
    return Keypoints("bench_side.mp4", 720, 720, 4000, frames)


def generate():
    for i, name in enumerate(("curl_side", "shoulder_press_front")):
        for arm in range(2):
            key = name + str(arm)
            kp = simulate(
                name, [0, 30], arm=arm, size=(720, 1280) if arm else (1280, 720)
            )
            save_keypoints(replace(kp, video=key + ".mp4"), GOLDEN / (key + ".json"))
    for name, kp in [
        ("squat_left", squat()),
        ("squat_right", squat(1)),
        ("front", squat(width=0.4)),
        ("travel", squat(travel=0.14)),
        ("bench_side", bench_press()),
        ("empty", replace(squat(), frames=[Frame(0, None)])),
        *bench_cases(),
    ]:
        save_keypoints(replace(kp, video=name + ".mp4"), GOLDEN / (name + ".json"))


def test_bench_is_not_a_shoulder_press():
    profiles = ("curl_side", "shoulder_press_front", "squat_side")
    kp = load_keypoints(GOLDEN / "bench_side.json")
    assert recognize(kp, [load_exercise(n) for n in profiles]) == ([], "unknown")


def test_bench_fixtures_are_reproducible(tmp_path):
    fixtures = {"bench_side": bench_press(), **dict(bench_cases())}
    assert fixtures.keys() == {n for n in CASES if n.startswith("bench_")}
    for name, kp in fixtures.items():
        path = tmp_path / (name + ".json")
        save_keypoints(replace(kp, video=name + ".mp4"), path)
        assert path.read_bytes() == (GOLDEN / path.name).read_bytes(), name


@pytest.mark.parametrize("name", CASES)
def test_golden(name, tmp_path):
    video = name + ".mp4"
    points = GOLDEN / (name + ".json")
    args = [video, "--experimental", "--keypoints", str(points), "--out", str(tmp_path)]
    assert main(args) == 0
    report = json.loads(
        (tmp_path / (name + ".report.json")).read_text(encoding="utf-8")
    )
    expected = CASES[name]
    assert report["schema"] == 2
    assert report["video"] == video
    assert report["status"] == expected["status"]
    assert report["exercise"] == expected.get("exercise")
    assert report["side"] == expected.get("side")
    if expected["status"] != "recognized":
        assert report["reps"] == []
        assert "feedback" not in report
        return
    config = load_exercise(report["exercise"])
    assert config.view == expected["view"]
    intervals = expected["intervals"]
    assert [
        [r["start_ms"], r["turn_ms"], r["end_ms"]] for r in report["reps"]
    ] == intervals
    result = report["feedback"]
    assert result["experimental"] is True
    assert result["total"] == len(intervals) == len(result["reps"])
    assert result["assessed"] == expected["assessed"]
    assert result["score"] == expected["mean"]
    reps = result["reps"]
    assert [r["value_deg"] for r in reps] == expected["value_deg"]
    if "elbow_rom_deg" in expected:
        assert [r["elbow_rom_deg"] for r in reps] == expected["elbow_rom_deg"]
    assert [[f["error_id"] for f in r["flags"]] for r in reps] == expected["flags"]
    assert [r["score"] for r in reps] == expected["scores"]
    for i, rep in enumerate(reps):
        assert rep["rep_id"] == report["reps"][i]["n"] == i + 1
        assert rep["t_ms"] == intervals[i][1]
        assert rep["metric"] == expected["metric"]
        assert rep["threshold_deg"] == expected["threshold_deg"]
        excess = expected["excess_deg"][i]
        if excess is not None:
            (flag,) = rep["flags"]
            assert flag["excess_deg"] == excess
            assert flag["cue"] == config.faults[0].cue
        else:
            assert rep["flags"] == []


if __name__ == "__main__":
    generate()
