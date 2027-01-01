import json
from pathlib import Path

import pytest

import analysis.__main__
from analysis.__main__ import main
from eval.metrics import evaluate, read_labels, summary

RULES = {
    "curl_side": "upper_arm_drift",
    "shoulder_press_front": "uneven_extension",
    "bench_side": "bench_return_drift",
}
VIDEO = "set.mp4"
HEADER = "video,exercise,start_ms,end_ms,errors\n"


def labels(tmp_path, rows):
    path = tmp_path / "labels.csv"
    path.write_text(HEADER + rows, encoding="utf-8")
    return read_labels(path, RULES)


def write_report(tmp_path, turns, exercise="curl_side", flags=()):
    report = {
        "schema": 2,
        "video": VIDEO,
        "exercise": exercise,
        "status": "recognized" if exercise else "unknown",
        "reps": [{"n": n, "turn_ms": t} for n, t in enumerate(turns, 1)],
    }
    if exercise:
        report["feedback"] = {
            "reps": [
                {
                    "rep_id": r["n"],
                    "metric": RULES[exercise],
                    "t_ms": r["turn_ms"],
                    "value_deg": 25,
                    "flags": [{"error_id": RULES[exercise]}] if r["n"] in flags else [],
                }
                for r in report["reps"]
            ]
        }
    (tmp_path / "set.report.json").write_text(json.dumps(report), encoding="utf-8")


def test_extra_and_miss_can_cancel_out(tmp_path):
    batch = labels(
        tmp_path,
        "set.mp4,curl_side,0,1000,upper_arm_drift\nset.mp4,curl_side,1000,2000,upper_arm_drift\n",
    )
    write_report(tmp_path, [1000, 1100], flags=[1, 2])
    counts, metrics = evaluate(batch, tmp_path, RULES)
    c = counts["curl_side"]
    assert c["correct"] == c["exact"] == 1 and c["aligned"] == 0
    assert c["extra"] == c["missed"] == 1
    rule = metrics["upper_arm_drift"]
    assert rule["support"] == 2 and rule["tp"] == rule["fp"] == 1
    assert "upper_arm_drift 0.500 0.500 2 1 1 1" in summary(counts, metrics)


def test_abstention_is_a_miss_on_valid_set(tmp_path):
    batch = labels(tmp_path, "set.mp4,curl_side,0,1000,upper_arm_drift\n")
    write_report(tmp_path, [], None)
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["curl_side"]["missed"] == 1
    assert counts["curl_side"]["correct"] == 0
    assert "upper_arm_drift n/a 0.000 1" in summary(counts, metrics)


def test_unknown_technique_is_not_clean(tmp_path):
    batch = labels(tmp_path, "set.mp4,curl_side,0,1000,?\n")
    write_report(tmp_path, [500], flags=[1])
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["curl_side"]["aligned"] == 1
    assert not metrics["upper_arm_drift"]
    assert "n/a n/a 0" in summary(counts, metrics)


def test_synthetic_bench_coverage_and_recall(tmp_path, monkeypatch):
    legacy = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")
    monkeypatch.setattr(analysis.__main__, "EXERCISES", legacy)
    # The generator moves the wrist by 20 degrees before masking the high in
    # bench_unscored. The reference knows the drift. The report can count the
    # cycle but cannot assess it, so this positive is missed in end-to-end recall.
    batch = labels(
        tmp_path,
        "bench_side_demo.mp4,bench_side,0,2000,\n"
        "bench_side_demo.mp4,bench_side,2000,4000,bench_return_drift\n"
        "bench_partial_coverage.mp4,bench_side,0,2000,bench_return_drift\n"
        "bench_partial_coverage.mp4,bench_side,2000,4000,\n"
        "bench_unscored.mp4,bench_side,0,2000,bench_return_drift\n"
        "bench_pushup.mp4,unknown,0,0,?\n",
    )
    for series in batch:
        path = Path("eval/golden") / Path(series.video).with_suffix(".json")
        args = [
            series.video,
            "--experimental",
            "--keypoints",
            str(path),
            "--out",
            str(tmp_path),
        ]
        assert main(args) == 0
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["bench_side"]["exact"] == counts["bench_side"]["aligned"] == 3
    assert counts["unknown"]["accepted"] == 0
    assert "bench_return_drift 1.000 0.667 3 2 0 1 3/5" in summary(counts, metrics)


def test_wrong_class_counts_both_miss_and_false_positive(tmp_path):
    batch = labels(tmp_path, "set.mp4,curl_side,0,1000,upper_arm_drift\n")
    write_report(tmp_path, [500], "shoulder_press_front", [1])
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["curl_side"]["exact"] == 0
    assert metrics["upper_arm_drift"]["support"] == 1
    assert metrics["uneven_extension"]["fp"] == 1


def test_false_acceptance_on_negative_control(tmp_path):
    batch = labels(tmp_path, "set.mp4,unknown,0,0,?\n")
    write_report(tmp_path, [500], flags=[1])
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["unknown"]["accepted"] == metrics["upper_arm_drift"]["fp"] == 1
    write_report(tmp_path, [], None)
    counts, metrics = evaluate(batch, tmp_path, RULES)
    assert counts["unknown"]["correct"] == 1
    assert counts["unknown"]["exact"] == 0


@pytest.mark.parametrize(
    "rows",
    [
        "",
        "set.mp4,curl_side,0,100,wrong\n",
        "set.mp4,curl_side,0,100,?\nset.mp4,curl_side,99,200,?\n",
        "set.mp4,curl_side,0,100,?\nset.mov,curl_side,100,200,?\n",
        "set.mp4,unknown,0,0,?\nset.mp4,unknown,0,0,?\n",
    ],
)
def test_invalid_labels(tmp_path, rows):
    with pytest.raises(ValueError):
        labels(tmp_path, rows)
