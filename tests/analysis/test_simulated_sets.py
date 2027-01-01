"""Exercise the automatic pipeline on projections with known joint angles."""

import math
from dataclasses import replace
from random import Random

import pytest

from analysis.config import load_exercise
from analysis.movement import feedback, recognize
from analysis.pose import Frame, Keypoints, Landmark

EXERCISES = ("curl_side", "shoulder_press_front")


@pytest.fixture(scope="module")
def profiles():
    return [load_exercise(name) for name in EXERCISES]


def simulate(exercise, deviations, *, arm=0, size=(1280, 720), half_ms=1000):
    """One deviation in degrees per cycle. All segment lengths are fixed in pixels."""
    width, height = size
    scale = min(width, height) / 100

    def point(x, y):
        return Landmark(0.5 + x * scale / width, 0.5 + y * scale / height, 0, 1)

    def extend(x, y, angle, sign):
        radians = math.radians(angle)
        return x + sign * 16 * math.sin(radians), y + 16 * math.cos(radians)

    frames = []
    curl = exercise == "curl_side"
    for n, deviation in enumerate(deviations):
        for step in range(21):
            if n and not step:
                continue
            phase = (1 - math.cos(math.pi * step / 10)) / 2
            points = [Landmark(0, 0, 0, 0)] * 33
            for i, sign in enumerate((-1, 1)):
                x = sign * (2 if curl else 12)
                y = -12 if curl else 0
                points[11 + i] = point(x, y)
                points[23 + i] = point(x, y + 32)
                if curl and i != arm:
                    continue
                offset = deviation * phase if i == arm else 0
                if curl:
                    upper = offset
                    forearm = upper + 15 + 125 * phase
                else:
                    upper = 45 + 135 * phase
                    forearm = 180 + offset
                ex, ey = extend(x, y, upper, sign)
                points[13 + i] = point(ex, ey)
                points[15 + i] = point(*extend(ex, ey, forearm, sign))
            frames.append(Frame(round((20 * n + step) * half_ms / 10), points))
    return Keypoints("simulation.mp4", width, height, frames[-1].t_ms, frames)


@pytest.mark.parametrize("exercise", EXERCISES)
@pytest.mark.parametrize("arm", [0, 1], ids=["left", "right"])
@pytest.mark.parametrize(
    "size", [(1280, 720), (720, 1280)], ids=["landscape", "portrait"]
)
@pytest.mark.parametrize("half_ms", [600, 1000, 1600])
def test_known_deviations(profiles, exercise, arm, size, half_ms):
    cfg = next(c for c in profiles if c.exercise == exercise)
    rule = cfg.faults[0]
    limit = rule.limit
    # Include a clean cycle after an error to catch state leaking across reps.
    targets = [0, limit - 0.1, limit, limit + 0.1, limit + 10, 0]
    kp = simulate(exercise, targets, arm=arm, size=size, half_ms=half_ms)
    (match,), status = recognize(kp, profiles)
    assert status == "recognized" and match.config == cfg
    if exercise == "curl_side":
        assert match.side == ("left", "right")[arm]
    result = feedback(kp, match)
    assert result["assessed"] == result["total"] == len(targets)
    for i, (rep, expected) in enumerate(zip(result["reps"], targets, strict=True)):
        assert rep["rep_id"] == i + 1
        assert rep["t_ms"] == (2 * i + 1) * half_ms
        assert rep["value_deg"] == expected
        if i in (3, 4):
            (flag,) = rep["flags"]
            assert flag["error_id"] == rule.id and flag["cue"] == rule.cue
            assert flag["excess_deg"] == pytest.approx(expected - limit)
        else:
            assert rep["flags"] == [] and rep["score"] == 10
    assert result["reps"][4]["score"] < result["reps"][3]["score"]
    assert result["score"] == round(
        sum(r["score"] for r in result["reps"]) / len(targets), 1
    )


@pytest.mark.parametrize("exercise", EXERCISES)
@pytest.mark.parametrize("gap", ["brief", "long", "turn", "cut"])
def test_missing_frames(profiles, exercise, gap):
    kp = simulate(exercise, [30])
    if gap == "cut":
        kp = replace(kp, frames=kp.frames[:11], duration_ms=1000)
    else:
        hidden = {"brief": {500}, "long": {400, 500, 600, 700}, "turn": {1000}}[gap]
        kp = replace(
            kp,
            frames=[Frame(f.t_ms, None) if f.t_ms in hidden else f for f in kp.frames],
        )
    matches, status = recognize(kp, profiles)
    if gap == "brief":
        assert status == "recognized"
        (match,) = matches
        (rep,) = feedback(kp, match)["reps"]
        assert rep["value_deg"] == 30 and rep["flags"]
    else:
        assert matches == []


def test_loop_cut_does_not_add_a_press(profiles):
    kp = simulate("shoulder_press_front", [0, 0])
    # A cut to a descending half-rep at the start of the next clip.
    insert = [replace(kp.frames[i], t_ms=2050 + (i - 14) * 100) for i in range(14, 20)]
    tail = [replace(f, t_ms=f.t_ms + 650) for f in kp.frames[20:]]
    clipped = replace(
        kp, frames=kp.frames[:21] + insert + tail, duration_ms=tail[-1].t_ms
    )
    (match,), _ = recognize(clipped, profiles)
    assert [r.turn_ms for r in match.reps] == [1000, 3650]


def jitter_trials(profiles, exercise, target):
    """Probe sensitivity to independent ±2 px landmark errors, using fixed seeds."""
    kp = simulate(exercise, [target])
    outcomes = []
    for seed in range(100):
        rng = Random(seed)
        frames = []
        for frame in kp.frames:
            points = [
                replace(
                    p,
                    x=p.x + rng.uniform(-2, 2) / kp.width,
                    y=p.y + rng.uniform(-2, 2) / kp.height,
                )
                for p in frame.landmarks
            ]
            frames.append(replace(frame, landmarks=points))
        noisy = replace(kp, frames=frames)
        matches, status = recognize(noisy, profiles)
        match = matches[0] if status == "recognized" else None
        if not match or match.config.exercise != exercise or len(match.reps) != 1:
            outcomes.append(None)
        else:
            outcomes.append(bool(feedback(noisy, match)["reps"][0]["flags"]))
    return outcomes


@pytest.mark.parametrize("exercise", EXERCISES)
def test_noise_sensitivity(profiles, exercise):
    limit = next(c.faults[0].limit for c in profiles if c.exercise == exercise)
    for target in (0, limit - 2, limit + 2, 30):
        trials = jitter_trials(profiles, exercise, target)
        print(
            f"{exercise} {target} deg: flags={trials.count(True)}, clear={trials.count(False)}, unresolved={trials.count(None)}"
        )
        # Record borderline sensitivity without locking the current failure rate in.
        if target in (0, 30):
            assert trials == [target == 30] * len(trials)
        else:
            assert None not in trials
