"""The cases the Dart scale is tested against are what server/strength.py says.

strength_cases.json is shared with app/test/strength_test.dart. Regenerate it with
uv run python -c "from tests.server.test_strength_cases import write; write()"
"""

import json
from itertools import pairwise, product
from pathlib import Path

from server.strength import SEXES, estimate_max, place, reference, strength

SHARED = Path(__file__).parent / "strength_cases.json"


def mark(exercise: str, sex: str, weight_kg: float, age: int, reps: int) -> dict:
    # Lifts from Bronce to the top, so the placements are not all the same.
    load_kg = {"female": 60, "male": 110}[sex] + (age % 7) * 2.5
    top, ref = estimate_max(load_kg, reps), reference(exercise, sex, weight_kg, age)
    return {
        "exercise": exercise,
        "sex": sex,
        "weight_kg": weight_kg,
        "age": age,
        "kg": load_kg,
        "reps": reps,
        "max": top,
        "reference": ref,
        "placement": place(100 * top / ref, top, ref),
    }


def percentages() -> list[float]:
    """Every rank and division cut, just under and over it, and the ends."""
    ranks = strength().ranks
    cuts = [r["from_pct"] for r in ranks]
    for rank, above in pairwise(ranks):
        if rank["divisions"]:
            width = (above["from_pct"] - rank["from_pct"]) / 4
            cuts += [rank["from_pct"] + width * k for k in range(1, 4)]
    near = {cut + d for cut in cuts for d in (-1e-3, -1e-7, 0, 1e-3)}
    return sorted(pct for pct in near | {0, 110, 140} if pct >= 0)


def cases() -> dict:
    marks = product(
        strength().reference,
        SEXES,
        (30, 70, 72.5, 200),  # under, on a point, between two, over the table
        (18, 35, 40, 75, 90),
        (1, 3, 5, 8),
    )
    places = []
    for pct in percentages():
        # 173 kg of reference: the missing kilos rarely land on a half.
        for ref in (200, 173):
            kg = pct * ref / 100
            places.append(
                {"pct": pct, "strength_kg": kg, "reference_kg": ref}
                | {"placement": place(pct, kg, ref)}
            )
        places.append(
            {"pct": pct, "strength_kg": None, "reference_kg": None}
            | {"placement": place(pct, None, None)}
        )
    return {"marks": [mark(*m) for m in marks], "places": places}


def write() -> None:
    lines = ",\n".join(
        f'"{key}":[\n'
        + ",\n".join(
            json.dumps(c, ensure_ascii=False, separators=(",", ":")) for c in found
        )
        + "\n]"
        for key, found in cases().items()
    )
    SHARED.write_text(f"{{{lines}}}\n", encoding="utf-8", newline="\n")


def test_the_file_is_what_python_says():
    assert json.loads(SHARED.read_text(encoding="utf-8")) == cases()
