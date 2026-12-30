"""Measure automatic recognition, counts and per-rule flags on one labelled batch."""

import csv
import itertools
import json
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path

from analysis.config import EXERCISES


@dataclass(frozen=True)
class Label:
    start_ms: int
    end_ms: int
    errors: frozenset[str] | None


@dataclass(frozen=True)
class Series:
    video: str
    exercise: str
    labels: list[Label]


def read_labels(path: Path, rules: dict[str, str]) -> list[Series]:
    """A zero-length row represents a negative control, '?' means unlabelled technique."""
    groups = {}
    with path.open(encoding="utf-8-sig", newline="") as src:
        rows = csv.DictReader(src)
        if rows.fieldnames != ["video", "exercise", "start_ms", "end_ms", "errors"]:
            raise ValueError("invalid label columns")
        for row in rows:
            name, exercise = row["video"], row["exercise"]
            if not name or Path(name).name != name or not Path(name).suffix:
                raise ValueError(f"invalid video name: {name}")
            if exercise not in rules and exercise != "unknown":
                raise ValueError(f"unknown label: {exercise}")
            if row["errors"] is None or None in row:
                raise ValueError(f"malformed label for {name}")
            start, end = int(row["start_ms"]), int(row["end_ms"])
            series = groups.setdefault(Path(name).stem, Series(name, exercise, []))
            if series.video != name or series.exercise != exercise:
                raise ValueError(f"conflicting labels for {name}")
            if exercise == "unknown":
                if start or end or series.labels or row["errors"] != "?":
                    raise ValueError(f"invalid negative control: {name}")
                series.labels.append(Label(0, 0, None))
                continue
            if (
                start < 0
                or end <= start
                or (series.labels and start < series.labels[-1].end_ms)
            ):
                raise ValueError(f"overlapping or invalid intervals: {name}")
            ids = None if row["errors"] == "?" else frozenset(row["errors"].split())
            if ids and ids != {rules[exercise]}:
                raise ValueError(f"unknown rule: {name}")
            series.labels.append(Label(start, end, ids))
    if not groups:
        raise ValueError("empty batch")
    return list(groups.values())


def evaluate(
    batch: list[Series], reports: Path, rules: dict[str, str]
) -> tuple[dict, dict]:
    """Match each predicted turn to at most one half-open human interval."""
    counts = defaultdict(Counter)
    metrics = {rule: Counter() for rule in rules.values()}
    for series in batch:
        report = json.loads(
            (reports / (Path(series.video).stem + ".report.json")).read_text(
                encoding="utf-8"
            )
        )
        if report["schema"] != 2 or report["video"] != series.video:
            raise ValueError(f"wrong report: {series.video}")
        actual = report["exercise"]
        reps = report["reps"]
        if (
            (actual is not None and actual not in rules)
            or not isinstance(reps, list)
            or bool(reps) != (actual is not None)
            or (report["status"] == "recognized") != bool(reps)
            or [r["n"] for r in reps] != list(range(1, len(reps) + 1))
        ):
            raise ValueError(f"inconsistent report: {series.video}")
        for first, second in itertools.pairwise(reps):
            if first["turn_ms"] >= second["turn_ms"]:
                raise ValueError(f"unordered turns: {series.video}")
        expected = series.exercise
        c = counts[expected]
        c["sets"] += 1
        c[actual or "abstain"] += 1
        c["correct"] += int((actual or "unknown") == expected)
        if expected == "unknown":
            c["accepted"] += int(actual is not None)
            c["extra"] += len(reps)
            if actual and "feedback" in report:
                for item in report["feedback"]["reps"]:
                    metrics[rules[actual]]["fp"] += len(item["flags"])
            continue
        labels = series.labels
        c["exact"] += int(actual == expected and len(reps) == len(labels))
        rule = rules[expected]
        m = metrics[rule]
        labelled = all(label.errors is not None for label in labels)
        if not labelled and any(label.errors is not None for label in labels):
            raise ValueError("use consistent technique labelling within each set")
        evidence = {}
        if labelled and reps:
            evidence = {item["rep_id"]: item for item in report["feedback"]["reps"]}
            if len(report["feedback"]["reps"]) != len(reps) or set(evidence) != {
                r["n"] for r in reps
            }:
                raise ValueError(f"incomplete feedback: {series.video}")
        matched = set()
        for rep in reps:
            i = next(
                (
                    i
                    for i, label in enumerate(labels)
                    if label.start_ms <= rep["turn_ms"] < label.end_ms
                ),
                None,
            )
            hit = actual == expected and i is not None and i not in matched
            if hit:
                matched.add(i)
            else:
                c["extra"] += 1
            if not labelled:
                continue
            item = evidence[rep["n"]]
            if (
                item["t_ms"] != rep["turn_ms"]
                or item["metric"] != rules[actual]
                or len(item["flags"]) > 1
                or (item["flags"] and item["value_deg"] is None)
            ):
                raise ValueError(f"inconsistent evidence: {series.video}")
            if hit and item["value_deg"] is not None:
                m["assessed"] += 1
            for flag in item["flags"]:
                key = flag["error_id"]
                if key != rules[actual]:
                    raise ValueError(f"unexpected error: {key}")
                metrics[key]["tp" if hit and key in labels[i].errors else "fp"] += 1
        c["missed"] += len(labels) - len(matched)
        c["aligned"] += int(len(labels) == len(reps) == len(matched))
        if labelled:
            m["labels"] += len(labels)
            m["support"] += sum(rule in label.errors for label in labels)
    return dict(counts), metrics


def summary(counts: dict, metrics: dict) -> str:
    def ratio(n, d):
        return f"{n / d:.3f}" if d else "n/a"

    lines = ["exercise sets correct exact aligned missed extra abstain predictions"]
    for name, c in sorted(counts.items()):
        exact = ratio(c["exact"], c["sets"]) if name != "unknown" else "n/a"
        aligned = ratio(c["aligned"], c["sets"]) if name != "unknown" else "n/a"
        predictions = " ".join(
            f"{key}={c[key]}"
            for key in sorted(counts.keys() | set(EXERCISES))
            if key != "unknown"
        )
        lines.append(
            f"{name} {c['sets']} {ratio(c['correct'], c['sets'])} {exact} {aligned} {c['missed']} {c['extra']} {c['abstain']} {predictions}"
        )
    lines.append("rule precision recall support tp fp fn assessed/labels")
    for rule, m in sorted(metrics.items()):
        tp, fp, n = m["tp"], m["fp"], m["support"]
        lines.append(
            f"{rule} {ratio(tp, tp + fp)} {ratio(tp, n)} {n} {tp} {fp} {n - tp} {m['assessed']}/{m['labels']}"
        )
    return "\n".join(lines)
