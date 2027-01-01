"""The cases the Dart mainFault is tested against are what the web says.

main_fault_cases.json is shared with app/test/main_fault_test.dart.
"""

import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from analysis.config import load_exercise
from analysis.measures import excess
from server.report import _main, _where

SHARED = json.loads(
    (Path(__file__).parent / "main_fault_cases.json").read_text(encoding="utf-8")
)


@pytest.mark.parametrize("case", SHARED["cases"], ids=lambda c: c["name"])
def test_main_fault_is_the_shared_one(case):
    cfg = load_exercise(case["exercise"])
    for rep in case["reps"]:
        assert rep["flags"] == [
            f.id
            for f in cfg.faults
            if rep["faults"][f.id] is not None and excess(rep["faults"][f.id], f) > 0
        ]
    match = SimpleNamespace(config=cfg, side=case["side"])
    # Through JSON: the turn values are keyed by text, as the web gets them.
    assert json.loads(json.dumps(_main(match, case))) == case["main"]


def test_where_is_the_shared_one():
    assert len(SHARED["where"]) == 11
    for found, total, text in SHARED["where"]:
        assert _where(found, total) == text, (found, total)
