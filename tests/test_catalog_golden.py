"""The engine against the catalog's synthetic labels (tests/catalog_cases.py).

The engine is imported inside the tests, so collecting never depends on it.
"""

import json
from pathlib import Path

import pytest

from analysis.config import EXERCISES, load_coaching
from tests.catalog_cases import (
    LABELS,
    build,
    card,
    saved,
    specs,
    write,
)
from tests.coaching_cases import GOLDEN
from tests.test_coaching_golden import close

# The demo is a file check: the four original ones live in coaching_cases.
KINDS = {"correct", "hidden", "view", "mirrored", "vertical"}
FAULT_KINDS = {"always", "grows", "some", "limit"}
# No open clip of a real person: these still wait for a real recording.
NO_CLIP = {
    "bench_side",
    "incline_press",
    "hip_thrust",
    "curl_side",
    "lateral_raise",
    "leg_raise",
}


@pytest.mark.parametrize("name", specs())
def test_engine(name):
    from analysis.coaching import summarize
    from analysis.movement import feedback, recognize

    kp, label = build(name)
    config = card(label["exercise"])
    matches, status = recognize(kp, [config], exercise=config.exercise)
    assert status == label["status"]
    if status != "recognized":
        assert matches == []
        return
    (match,) = matches
    assert match.side == label["side"]
    result = feedback(kp, match)
    found = summarize(kp, match, result, load_coaching())
    assert len(found["reps"]) == len(label["reps"]), found["reps"]
    first = config.faults[0].id
    for rep, scored, expected in zip(
        found["reps"], result["reps"], label["reps"], strict=True
    ):
        close(rep, {k: v for k, v in expected.items() if k != "score"})
        assert scored["score"] == expected["score"]
        flagged = [f["error_id"] for f in scored["flags"]]
        assert flagged == [i for i in expected["flags"] if i == first]
    ids = [p["id"] for p in found["patterns"]]
    assert ids == [p["id"] for p in label["patterns"]]
    for pattern, expected in zip(found["patterns"], label["patterns"], strict=True):
        close(pattern, expected)


@pytest.mark.parametrize("exercise", EXERCISES)
def test_the_example_movement_has_no_fault(exercise):
    # prepare_app copies this set to the app as the exercise's figure.
    _, label = build(f"cat_{exercise}_correct")
    assert len(label["reps"]) == 5
    assert not any(r["flags"] for r in label["reps"])


def test_every_exercise_is_equally_covered():
    clips = Path("eval/clips.json").read_text(encoding="utf-8")
    for exercise in EXERCISES:
        own = [s for s in specs().values() if s["exercise"] == exercise]
        assert {s["kind"] for s in own} >= KINDS | FAULT_KINDS, exercise
        for fault in card(exercise).faults:
            found = {s["kind"] for s in own if s.get("fault") == fault.id}
            assert found == FAULT_KINDS, (exercise, fault.id)
        assert (GOLDEN / f"coach_{exercise}.json").exists(), exercise
        assert (f'"{exercise}"' in clips) != (exercise in NO_CLIP), exercise


def test_saved_fixtures_are_reproducible(tmp_path):
    write(tmp_path)
    for name in saved():
        path = GOLDEN / (name + ".json")
        assert (tmp_path / path.name).read_bytes() == path.read_bytes(), name
    # Parsed, because Git may rewrite line endings.
    expected = json.loads(LABELS.read_text(encoding="utf-8"))
    assert json.loads((tmp_path / LABELS.name).read_text("utf-8")) == expected
    files = {p.stem for p in GOLDEN.glob("cat_*.json")} - {LABELS.stem}
    assert files == {n for n in expected["cases"] if n.startswith("cat_")}
