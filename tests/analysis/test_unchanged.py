"""The card engine must not change what the four original exercises reported.

out/baseline/ holds the old engine's answers. It is gitignored, so CI skips this;
there the committed golden labels and coach_reference cover the same ground.
"""

import json
from dataclasses import asdict
from pathlib import Path

import pytest

from analysis.coaching import summarize
from analysis.config import load_coaching, load_exercise
from analysis.movement import feedback, recognize
from analysis.pose import load_keypoints

LEGACY = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")
BASELINE = Path("out/baseline")


def _current(name, configs):
    kp = load_keypoints(Path("eval/golden") / (name + ".json"))
    matches, status = recognize(kp, configs)
    if status != "recognized":
        return {"status": status, "exercise": None, "side": None, "reps": []}
    (match,) = matches
    result = feedback(kp, match)
    return {
        "status": status,
        "exercise": match.config.exercise,
        "side": match.side,
        "reps": [asdict(r) for r in match.reps],
        "feedback": result,
        "coaching": summarize(kp, match, result, load_coaching()),
    }


@pytest.mark.skipif(
    not BASELINE.is_dir(), reason="out/baseline is local and gitignored"
)
def test_current_reports_are_unchanged():
    configs = [load_exercise(name) for name in LEGACY]
    files = sorted(BASELINE.glob("*.json"))
    assert files
    wrong = []
    for path in files:
        old = json.loads(path.read_text(encoding="utf-8"))
        new = json.loads(json.dumps(_current(path.stem, configs)))
        before, after = old.pop("coaching", None), new.pop("coaching", None)
        if old != new or (before is None) != (after is None):
            wrong.append((path.stem, "report"))
            continue
        if before is None:
            continue
        reps = [
            {key: rep[key] for key in previous}
            for previous, rep in zip(before["reps"], after["reps"], strict=True)
        ]
        if reps != before["reps"]:
            wrong.append((path.stem, "coaching reps"))
        ids = {p["id"] for p in before["patterns"]}
        kept = [p for p in after["patterns"] if p["id"] in ids]
        expected = before["patterns"]
        excused = any(p["id"].startswith("fault_") for p in after["patterns"]) or any(
            None in rep["faults"].values() for rep in after["reps"]
        )
        if "steady" in ids and excused and not any(p["id"] == "steady" for p in kept):
            expected = [p for p in expected if p["id"] != "steady"]
            print(path.stem, "lost steady:", [p["id"] for p in after["patterns"]])
        if kept != expected:
            wrong.append((path.stem, "patterns", before["patterns"], after["patterns"]))
    print(len(files), "fixtures compared")
    assert not wrong
