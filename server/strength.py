"""The strength scale of rules/strength.yaml and the ranks worked out from it."""

import math
from dataclasses import dataclass, fields
from datetime import datetime
from functools import cache
from itertools import pairwise
from pathlib import Path

import yaml

from analysis.config import EXERCISES, load_exercise
from server.quota import ARGENTINA

ROOT = Path(__file__).resolve().parents[1]
SEXES = ("female", "male")


@dataclass(frozen=True)
class Strength:
    ranks: list[dict]  # lowest first
    max_estimate_reps: int
    season_months: int
    incomplete_faults: dict[str, list[str]]
    reference: dict  # exercise -> sex -> {"bodyweight_kg": {}, "age": {}}


def load(path: Path = ROOT / "rules" / "strength.yaml") -> Strength:
    def check(ok: bool, what: str) -> None:
        if not ok:
            raise ValueError(f"{path.name}: {what}")

    def keys(node, expected, where: str) -> None:
        ok = isinstance(node, dict) and set(node) == set(expected)
        check(ok, f"{where} needs exactly the keys {sorted(expected)}")

    def number(value) -> bool:
        return type(value) in (int, float) and 0 <= value < math.inf

    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    keys(data, [f.name for f in fields(Strength)], "the file")

    ranks = data["ranks"]
    check(isinstance(ranks, list) and bool(ranks), "ranks must be a list")
    for rank in ranks:
        keys(rank, ("id", "name", "from_pct", "divisions"), "a rank")
        check(number(rank["from_pct"]), "from_pct must be a number")
        check(isinstance(rank["divisions"], bool), "divisions must be true or false")
        texts = (rank["id"], rank["name"])
        check(all(isinstance(t, str) and t for t in texts), "id and name are texts")
    check(len({r["id"] for r in ranks}) == len(ranks), "repeated rank id")
    cuts = [r["from_pct"] for r in ranks]
    check(cuts[0] == 0, "the first cut must be 0")
    check(all(a < b for a, b in pairwise(cuts)), "cuts must increase")
    check(not ranks[-1]["divisions"], "the last rank has no end to divide")

    for key in ("max_estimate_reps", "season_months"):
        check(type(data[key]) is int and data[key] > 0, f"{key} must be an integer")
    check(data["max_estimate_reps"] < 37, "max_estimate_reps must be under 37")
    check(12 % data["season_months"] == 0, "season_months must divide the year")

    faults, tables = data["incomplete_faults"], data["reference"]
    check(isinstance(tables, dict) and bool(tables), "reference must have exercises")
    keys(faults, tables, "incomplete_faults (one list per reference table)")
    for exercise, sexes in tables.items():
        check(exercise in EXERCISES, f"unknown exercise {exercise}")
        known = {f.id for f in load_exercise(exercise, ROOT / "rules").faults}
        listed = faults[exercise]
        ok = isinstance(listed, list) and listed and all(f in known for f in listed)
        check(ok, f"{exercise}: faults must be among its rule's")
        keys(sexes, SEXES, exercise)
        for sex, table in sexes.items():
            keys(table, ("bodyweight_kg", "age"), f"{exercise}.{sex}")
            for column, points in table.items():
                ok = (
                    isinstance(points, dict)
                    and bool(points)
                    and all(number(x) and x and number(y) and y
                            for x, y in points.items())
                    and all(a < b for a, b in pairwise(points))
                )  # fmt: skip
                check(ok, f"{exercise}.{sex}.{column}: positive, keys increasing")
    return Strength(**data)


@cache
def strength() -> Strength:
    return load()


def estimate_max(load_kg: float, reps: int) -> float:
    """Brzycki. Reps over the cap count as the cap."""
    return load_kg * 36 / (37 - min(reps, strength().max_estimate_reps))


def _interpolate(points: dict, x: float) -> float:
    """Straight lines between the points, the end value outside them."""
    first, last = min(points), max(points)
    x = min(max(x, first), last)
    for a, b in pairwise(points):
        if x <= b:
            return points[a] + (points[b] - points[a]) * (x - a) / (b - a)
    return points[last]


def reference(exercise: str, sex: str, weight_kg: float, age: int) -> float:
    table = strength().reference[exercise][sex]
    return _interpolate(table["bodyweight_kg"], weight_kg) * _interpolate(
        table["age"], age
    )


def place(pct: float, strength_kg: float | None, reference_kg: float | None) -> dict:
    """The Placement of the API: the rank, its division and what comes next."""
    ranks = strength().ranks
    pct = round(pct, 6)
    at = max(i for i, r in enumerate(ranks) if pct >= r["from_pct"])
    rank = ranks[at]
    above = ranks[at + 1] if at + 1 < len(ranks) else None
    division, cut, after = None, None, None
    if rank["divisions"]:
        width = (above["from_pct"] - rank["from_pct"]) / 4
        starts = [round(rank["from_pct"] + width * k, 6) for k in range(4)]
        division = 5 - sum(pct >= start for start in starts)
        if division > 1:
            cut, after = starts[5 - division], (rank["name"], division - 1)
    if after is None and above:
        cut = above["from_pct"]
        after = (above["name"], 4 if above["divisions"] else None)

    def missing_kg(target: float) -> float | None:
        if reference_kg is None:
            return None
        short = target * reference_kg / 100 - strength_kg
        # Up to the next half kilo; the rounding keeps 21.0 from being 21.5.
        return max(math.ceil(round(short * 2, 6)), 1) / 2

    if after:
        after = {"name": after[0], "division": after[1], "missing_kg": missing_kg(cut)}
    progress, next_rank = 1, None
    if above:
        progress = (pct - rank["from_pct"]) / (above["from_pct"] - rank["from_pct"])
        next_rank = {
            "name": above["name"],
            "missing_kg": missing_kg(above["from_pct"]),
        }
    return {
        "id": rank["id"],
        "name": rank["name"],
        "position": at + 1,
        "division": division,
        "strength_kg": strength_kg,
        "reference_kg": reference_kg,
        "progress": progress,
        "next": after,
        "next_rank": next_rank,
    }


def full_reps(exercise: str, coaching_reps: list[dict]) -> int | None:
    """The reps that count for the rank; None for an exercise without one."""
    faults = strength().incomplete_faults.get(exercise)
    if faults is None:
        return None
    return sum(not set(rep["flags"]) & set(faults) for rep in coaching_reps)


def season(moment: datetime) -> tuple[str, datetime, datetime]:
    """(name, start, end) of the season of a moment, in Argentina. End excluded."""
    months = strength().season_months
    local = moment.astimezone(ARGENTINA)
    n = (local.month - 1) // months
    start = datetime(local.year, n * months + 1, 1, tzinfo=ARGENTINA)
    years, month = divmod((n + 1) * months, 12)
    end = start.replace(year=local.year + years, month=month + 1)
    return f"Temporada {n + 1} de {local.year}", start, end
