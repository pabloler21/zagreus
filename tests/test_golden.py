"""Independent synthetic labels. Run this file as a module only to rebuild fixtures."""

import json
import math
from dataclasses import replace
from pathlib import Path

import pytest

from analysis.config import EXERCISES, load_exercise
from analysis.movement import feedback, recognize
from analysis.pose import Frame, Keypoints, Landmark, load_keypoints, save_keypoints
from tests.analysis.test_simulated_sets import simulate

GOLDEN = Path("eval/golden")
CASES = json.loads((GOLDEN / "labels.json").read_text())["cases"]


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
    """Side view, shoulders and hips level, wrists over elbows."""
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
    ]:
        save_keypoints(replace(kp, video=name + ".mp4"), GOLDEN / (name + ".json"))


@pytest.mark.parametrize("name", CASES)
def test_golden(name):
    kp = load_keypoints(GOLDEN / (name + ".json"))
    match, status = recognize(kp, [load_exercise(n) for n in EXERCISES])
    expected = CASES[name]
    assert status == expected["status"]
    if not match:
        assert "exercise" not in expected
        return
    assert (
        match.config.exercise == expected["exercise"] and match.side == expected["side"]
    )
    result = feedback(kp, match)
    assert result["score"] == expected["mean"]
    reps = result["reps"]
    assert [r["t_ms"] for r in reps] == expected["turns"]
    assert [[f["error_id"] for f in r["flags"]] for r in reps] == expected["flags"]
    assert [r["score"] for r in reps] == expected["scores"]


if __name__ == "__main__":
    generate()
