"""Coaching labels against the engine, and the reference that Dart must equal.

`python -m tests.test_coaching_golden --reference` rewrites coach_reference.json
from the Python engine. The reference pins parity; it is never a source of labels.
"""

import json
import sys
import tempfile
from pathlib import Path

import pytest

from analysis.config import EXERCISES, load_coaching, load_exercise
from analysis.pose import load_keypoints
from tests.coaching_cases import GOLDEN, LABELS, write

REFERENCE = GOLDEN / "coach_reference.json"
DEMOS = (
    "coach_curl_side",
    "coach_shoulder_press_front",
    "coach_squat_side",
    "coach_bench_side",
)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


CASES = read(LABELS)["cases"]
PLAIN = {
    name: case["exercise"]
    for name, case in read(GOLDEN / "labels.json")["cases"].items()
    if case["status"] == "recognized"
}
CATALOG = GOLDEN / "catalog_labels.json"
# Units by fault id are the same in every card.
UNIT = {f.id: f.unit for name in EXERCISES for f in load_exercise(name).faults}
TOLERANCE = {"ms": 67, "deg": 0.1, "ratio": 0.01}


def run(name, exercise, out):
    """The CLI report for one fixture."""
    from analysis.__main__ import main  # lazy: it pulls in the coaching engine

    args = [name + ".mp4", "--exercise", exercise, "--experimental", "--keypoints"]
    args += [str(GOLDEN / (name + ".json")), "--out", str(out)]
    assert main(args) == 0
    return read(Path(out) / (name + ".report.json"))


def reference(out):
    result = {}
    cases = {n: c["exercise"] for n, c in {**CASES, **read(CATALOG)["cases"]}.items()}
    for name, exercise in {**cases, **PLAIN}.items():
        coaching = run(name, exercise, out)["coaching"]
        result[name] = {key: coaching[key] for key in ("reps", "patterns")}
    return result


def close(actual, expected):
    """One frame on times, 0.1 degrees on angles, everything else exact."""
    assert actual.keys() == expected.keys()
    unit = expected.get("unit")
    for key, value in expected.items():
        found = actual[key]
        if key == "faults":
            assert list(found) == list(value)
            for id_, item in value.items():
                near(found[id_], item, TOLERANCE[UNIT[id_]], id_)
            continue
        if key in ("from", "to"):
            tolerance = TOLERANCE.get(unit)
        elif key.endswith(("_ms", "_deg")):
            tolerance = 67 if key.endswith("_ms") else 0.1
        else:
            tolerance = None
        near(found, value, tolerance, key)


def near(found, value, tolerance, key):
    if tolerance is None or value is None:
        assert found == value, key
    else:
        assert found == pytest.approx(value, abs=tolerance + 1e-9), key


def test_fixtures_are_reproducible(tmp_path):
    write(tmp_path)
    names = {path.stem for path in GOLDEN.glob("coach_*.json")} - {REFERENCE.stem}
    names -= set(read(CATALOG)["cases"])  # the catalog demos have their own test
    assert names == set(CASES)
    for name in CASES:
        path = tmp_path / (name + ".json")
        assert path.read_bytes() == (GOLDEN / path.name).read_bytes(), name
    # Parsed, because Git may rewrite the line endings of the indented file.
    assert read(tmp_path / LABELS.name) == read(LABELS)


@pytest.mark.parametrize("name", CASES)
def test_labels(name, tmp_path):
    expected = CASES[name]
    report = run(name, expected["exercise"], tmp_path)
    assert report["status"] == "recognized"
    assert report["exercise"] == expected["exercise"]
    coaching = report["coaching"]
    assert coaching.keys() == {"version", "reps", "patterns"}
    assert coaching["version"] == load_coaching().version
    for key in ("reps", "patterns"):
        assert len(coaching[key]) == len(expected[key]), coaching[key]
        for actual, label in zip(coaching[key], expected[key], strict=True):
            close(actual, label)


def test_coaching_is_opt_in(tmp_path):
    from analysis.__main__ import main

    name = DEMOS[0]
    points = str(GOLDEN / (name + ".json"))
    args = [name + ".mp4", "--exercise", CASES[name]["exercise"], "--keypoints"]
    assert main([*args, points, "--out", str(tmp_path)]) == 0
    report = read(tmp_path / (name + ".report.json"))
    assert report["reps"] and "coaching" not in report and "feedback" not in report


def test_engine_matches_reference(tmp_path):
    assert reference(tmp_path) == read(REFERENCE)


@pytest.mark.parametrize("name", DEMOS)
def test_demos_keep_plain_feedback(name, tmp_path):
    from analysis.movement import feedback, recognize

    exercise = CASES[name]["exercise"]
    kp = load_keypoints(GOLDEN / (name + ".json"))
    (match,), _ = recognize(kp, [load_exercise(exercise)], exercise=exercise)
    report = run(name, exercise, tmp_path)
    assert report["feedback"] == feedback(kp, match)


if __name__ == "__main__":
    if sys.argv[1:] != ["--reference"]:
        sys.exit("usage: python -m tests.test_coaching_golden --reference")
    with tempfile.TemporaryDirectory() as out:
        data = reference(out)
    REFERENCE.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")
