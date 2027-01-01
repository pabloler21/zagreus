import json
from dataclasses import replace

import pytest

import analysis.__main__
from analysis.__main__ import main
from analysis.config import load_exercise
from analysis.movement import feedback, recognize
from analysis.pose import Frame, Keypoints, Landmark, save_keypoints
from tests.analysis.helpers import keypoints_from_angles, wave


@pytest.fixture
def configs():
    return [load_exercise(name) for name in ("curl_side", "shoulder_press_front")]


def curl(width=0.1):
    kp = keypoints_from_angles(wave(2))
    for f in kp.frames:
        f.landmarks[12] = Landmark(0.5 - width, 0.3, 0, 1)
        for i in (23, 24):
            f.landmarks[i] = Landmark(0.5, 0.7, 0, 1)
    return kp


def press(asymmetric=False):
    frames = []
    for t in range(0, 2100, 100):
        phase = 1 - abs(1000 - t) / 1000
        points = [Landmark(0, 0, 0, 0)] * 33
        for i, sign in enumerate((-1, 1)):
            x = 0.5 + sign * 0.14
            points[11 + i] = Landmark(x, 0.5, 0, 1)
            points[23 + i] = Landmark(x, 0.9, 0, 1)
            elbow = x + sign * 0.15 * (1 - phase)
            points[13 + i] = Landmark(elbow, 0.65 - 0.32 * phase, 0, 1)
            offset = -0.10 * phase if asymmetric and i else 0
            points[15 + i] = Landmark(elbow + offset, 0.45 - 0.3 * phase, 0, 1)
        frames.append(Frame(t, points))
    return Keypoints("press.mp4", 100, 100, 2100, frames)


def test_detect_curl_and_reject_front(configs):
    (match,), status = recognize(curl(), configs)
    assert status == "recognized" and match.side == "left" and len(match.reps) == 2
    assert match.config.exercise == "curl_side"
    assert recognize(curl(width=0.4), configs) == ([], "unsupported_view")


def test_unseen_hips_or_person(configs):
    kp = curl()
    for frame in kp.frames:
        frame.landmarks[23] = Landmark(0, 0, 0, 0)
    assert recognize(kp, configs) == ([], "unknown")
    empty = replace(kp, frames=[Frame(0, None)])
    assert recognize(empty, configs) == ([], "no_pose")


def test_mixed_set_abstains(configs):
    kp = curl()
    frames = kp.frames + [replace(f, t_ms=f.t_ms + 5000) for f in press().frames]
    mixed = replace(kp, frames=frames, duration_ms=7100)
    matches, status = recognize(mixed, configs)
    assert status == "ambiguous"
    # Most reps first.
    assert [m.config.exercise for m in matches] == ["curl_side", "shoulder_press_front"]
    # Naming the exercise settles it.
    (match,), status = recognize(mixed, configs, exercise="shoulder_press_front")
    assert status == "recognized" and match.config.exercise == "shoulder_press_front"


@pytest.mark.parametrize("asymmetric", [True, False])
def test_press_extends_both_arms(configs, asymmetric):
    kp = press(asymmetric)
    (match,), status = recognize(kp, configs)
    assert status == "recognized" and match.config.exercise == "shoulder_press_front"
    result = feedback(kp, match)
    assert result["assessed"] == result["total"] == 1
    rep = result["reps"][0]
    assert rep["rep_id"] == 1 and rep["t_ms"] == match.reps[0].turn_ms
    assert bool(rep["flags"]) == asymmetric
    if asymmetric:
        assert rep["flags"][0]["error_id"] == "uneven_extension"
        assert rep["flags"][0]["cue"]
        assert rep["score"] < 10
    else:
        assert result["score"] == 10


def test_drift_penalty_and_missing_measurement(configs):
    kp = curl()
    (match,), _ = recognize(kp, configs)
    by_t = {f.t_ms: f.landmarks for f in kp.frames}
    by_t[match.reps[0].turn_ms][13] = Landmark(0.8, 0.3, 0, 1)
    by_t[match.reps[1].turn_ms][13] = by_t[match.reps[1].turn_ms][11]
    result = feedback(kp, match)
    assert result["assessed"] == 1 and result["score"] == 6
    assert result["reps"][0]["flags"][0]["error_id"] == "upper_arm_drift"
    assert result["reps"][1]["score"] is None
    assert not result["reps"][1]["flags"]


def test_cli_feedback_is_opt_in_and_never_on_abstentions(tmp_path, monkeypatch):
    monkeypatch.setattr(
        analysis.__main__, "EXERCISES", ("curl_side", "shoulder_press_front")
    )
    path = tmp_path / "k.json"
    args = ["v.mp4", "--keypoints", str(path), "--out", str(tmp_path)]
    output = tmp_path / "v.report.json"
    save_keypoints(curl(), path)
    assert main(args) == 0
    assert "feedback" not in json.loads(output.read_text())
    assert main([*args, "--experimental"]) == 0
    assert json.loads(output.read_text())["feedback"]["experimental"]
    save_keypoints(curl(0.4), path)
    assert main([*args, "--experimental"]) == 0
    report = json.loads(output.read_text(encoding="utf-8"))
    assert report["exercise"] is None and not report["reps"]
    assert "feedback" not in report
