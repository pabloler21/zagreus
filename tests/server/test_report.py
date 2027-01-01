"""The report's texts against the app's own. No database needed.

app_texts.json holds what the Dart app shows (localFeedback and the flag cards of
result.dart) for the golden fixtures and for hand-made patterns.
"""

import json
from pathlib import Path

import pytest

from analysis.config import load_exercise
from analysis.keypoints import load_keypoints
from server.report import _where, analyze, exercises, findings, format_amount
from tests.server.conftest import GOLDEN

APP = json.loads((Path(__file__).parent / "app_texts.json").read_text(encoding="utf-8"))


@pytest.mark.parametrize("name", APP["golden"])
def test_golden_report_reads_like_the_app(name):
    expected = APP["golden"][name]
    result = analyze(load_keypoints(GOLDEN / f"{name}.json"), expected["exercise"])
    assert result["status"] == "recognized"
    report = result["report"]
    for key in ("score", "flags", "findings"):
        assert report[key] == expected[key], key


def test_hand_made_patterns_read_like_the_app():
    assert len(APP["synthetic"]) > 250
    for case in APP["synthetic"]:
        cfg = load_exercise(case["exercise"])
        coaching = {"reps": case["reps"], "patterns": case["patterns"]}
        found = findings(cfg, coaching, case["flagged"])
        assert found == case["findings"], (case["exercise"], case["patterns"])


@pytest.mark.parametrize(
    ("value", "unit", "text"),
    [
        (250, "ms", "0,3 s"),  # Dart rounds ties up, Python's format does not
        (1250, "ms", "1,3 s"),
        (18.25, "deg", "18,3°"),
        (18.0, "deg", "18°"),
        (0.125, "ratio", "13 % del largo del torso"),
    ],
)
def test_format_amount(value, unit, text):
    assert format_amount(value, unit) == text


def test_exercises_come_from_the_catalog():
    found = exercises()
    assert len(found) == 16
    assert [e["id"] for e in found[:2]] == ["bench_side", "incline_press"]
    assert set(found[0]) == {"id", "name", "group", "view", "guide", "measures"}
    assert found[0]["group"] == "Pecho"
    assert found[0]["measures"] == "el cambio de la muñeca al volver arriba"
    assert found[0]["guide"].startswith("Dejá la cámara fija, de costado")
    text = json.dumps(found, ensure_ascii=False)
    for wrong in ("celular", "el cámara", "El cámara", "cámara fijo"):
        assert wrong not in text


def test_report_shape():
    result = analyze(load_keypoints(GOLDEN / "coach_curl_three.json"), "curl_side")
    report = result["report"]
    assert set(report) == {
        "id", "exercise", "exercise_name", "noun", "score", "assessed", "total",
        "joint", "side", "phases", "reps", "flags", "findings", "note", "full_reps",
        "main",
    }  # fmt: skip
    assert report["id"] is None and report["note"] is None
    assert set(report["reps"][0]) == {
        "n", "start_ms", "turn_ms", "end_ms", "score", "flagged",
        "lifting_ms", "lowering_ms", "range_deg",
    }  # fmt: skip


def test_flagged_reps_stay_flagged_when_their_card_is_covered():
    report = analyze(
        load_keypoints(GOLDEN / "cat_curl_side_upper_arm_drift.json"), "curl_side"
    )["report"]
    assert report["flags"] == []  # the finding about the fault already says it
    assert all(rep["flagged"] for rep in report["reps"])


def test_lying_press_says_what_its_score_measures():
    report = analyze(load_keypoints(GOLDEN / "coach_bench_side.json"), "bench_side")[
        "report"
    ]
    assert report["note"].startswith("Compara la dirección del hombro a la muñeca")


@pytest.mark.parametrize(
    ("name", "exercise", "status"),
    [
        ("coach_curl_side", None, "confirm"),
        ("coach_curl_side", "squat_side", "mismatch"),
        ("empty", None, "no_pose"),
        ("empty", "curl_side", "no_pose"),
    ],
)
def test_without_a_matching_choice_there_is_no_score(name, exercise, status):
    result = analyze(load_keypoints(GOLDEN / f"{name}.json"), exercise)
    assert result["status"] == status
    assert result["report"] is None and result["message"]
    ids = [c["id"] for c in result["candidates"]]
    assert ("curl_side" in ids) == (status in ("confirm", "mismatch"))


@pytest.mark.parametrize(
    ("found", "total", "text"),
    [
        ([1], 1, ""),
        ([1, 2, 3], 3, "en toda la serie"),
        ([4], 6, "en la rep 04"),
        ([6], 6, "en la rep 06"),
        ([7, 8], 8, "en las últimas dos"),
        ([6, 7, 8], 8, "en las últimas tres"),
        ([5, 6, 7, 8], 8, "en las últimas cuatro"),
        ([4, 5, 6, 7, 8], 8, "en las últimas cinco"),
        ([3, 4, 5, 6, 7, 8], 8, "en 6 de 8 reps"),
        ([1, 7, 8], 8, "en 3 de 8 reps"),
        ([5, 6, 7], 8, "en 3 de 8 reps"),
    ],
)
def test_where(found, total, text):
    assert _where(found, total) == text


def _report_of(name, exercise):
    return analyze(load_keypoints(GOLDEN / f"{name}.json"), exercise)["report"]


def test_main_fault_of_a_short_squat():
    main = _report_of("cat_squat_side_short_squat", "squat_side")["main"]
    assert main == {
        "title": "La sentadilla quedó corta",
        "where": "en toda la serie",
        "detail": "En la rep 01, la rodilla llegó abajo a 124°. El límite es 115°.",
        "cue": "Probá bajar más en cada rep.",
        "reps": [1, 2, 3],
        "worst": 1,
        "pause_at_turn": True,
        "joint": "knee",
        "angle": {"limit_deg": 115, "values": {"1": 124, "2": 124, "3": 124}},
    }
    assert json.loads(json.dumps(main)) == main


def test_main_fault_prefers_the_scored_one_and_opens_on_its_worst_rep():
    main = _report_of("coach_incline_press", "incline_press")["main"]
    # incomplete_extension marks every rep, but the scored fault comes first.
    assert main["where"] == "en las últimas cuatro"
    assert main["reps"] == [3, 4, 5, 6]
    assert main["worst"] == 5
    assert main["detail"].startswith("En la rep 05, ")


def test_a_change_pauses_at_the_turn_without_an_angle():
    main = _report_of("cat_curl_side_upper_arm_drift", "curl_side")["main"]
    assert main["pause_at_turn"] is True
    assert main["joint"] == "armpit"
    assert main["angle"] is None


def test_a_whole_rep_measure_does_not_pause():
    main = _report_of("coach_bench_side", "bench_side")["main"]
    assert main["pause_at_turn"] is False
    assert main["joint"] is None and main["angle"] is None


def test_main_limit_of_a_range_names_both_ends():
    main = _report_of("cat_lateral_raise_raise_height", "lateral_raise")["main"]
    assert " El límite va de " in main["detail"]
    assert main["angle"] is None


def test_a_clean_set_has_no_main_fault():
    assert _report_of("coach_squat_side", "squat_side")["main"] is None
