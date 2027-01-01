"""Build the reference table of rules/strength.yaml from OpenPowerlifting's public data.

uv run python -m eval.strength_reference openpowerlifting-latest.zip
Data: https://openpowerlifting.gitlab.io/opl-csv/files/openpowerlifting-latest.zip
"""

import csv
import io
import statistics
import sys
import zipfile
from collections import defaultdict

LIFTS = {
    "squat_side": "Best3SquatKg",
    "bench_side": "Best3BenchKg",
    "deadlift": "Best3DeadliftKg",
}
SEXES = {"M": "male", "F": "female"}
BODYWEIGHTS = {"male": range(55, 141, 5), "female": range(45, 111, 5)}
# Age of each factor, and the ages it is measured on.
AGES = {45: (40, 50), 55: (50, 60), 65: (60, 70), 75: (70, 80)}
ADULT = (18, 36)
MIN_LIFTERS = 100


def read(path):
    """{(lift, sex, group): {bodyweight: [best of each lifter]}}"""
    best = defaultdict(dict)
    with zipfile.ZipFile(path) as z:
        name = next(n for n in z.namelist() if n.endswith(".csv"))
        for row in csv.DictReader(io.TextIOWrapper(z.open(name), encoding="utf-8")):
            if (
                row["Equipment"] != "Raw"
                or row["Tested"] != "Yes"
                or row["Event"] != "SBD"
                or row["Sex"] not in SEXES
                or not row["BodyweightKg"]
                or not row["Age"]
            ):
                continue
            age = float(row["Age"])
            groups = [a for a, (low, high) in AGES.items() if low <= age < high]
            if ADULT[0] <= age < ADULT[1]:
                groups.append("adult")
            band = round(float(row["BodyweightKg"]) / 5) * 5
            for lift, column in LIFTS.items():
                kg = float(row[column] or 0)
                for group in groups if kg > 0 else ():
                    lifters = best[lift, SEXES[row["Sex"]], group]
                    key = (band, row["Name"])
                    lifters[key] = max(kg, lifters.get(key, 0))
    out = {}
    for key, lifters in best.items():
        out[key] = defaultdict(list)
        for (band, _), kg in lifters.items():
            out[key][band].append(kg)
    return out


def main(path):
    data = read(path)
    print("reference:")
    for lift in LIFTS:
        print(f"  {lift}:")
        for sex, bands in BODYWEIGHTS.items():
            adult, top, medians = data[lift, sex, "adult"], 0.0, {}
            for band in bands:
                if len(adult[band]) < MIN_LIFTERS:
                    raise SystemExit(f"too few lifters: {lift} {sex} {band}")
                # A heavier person is never given a lower reference.
                top = medians[band] = max(top, statistics.median(adult[band]))
            factors, last = {}, 1.0
            for age in AGES:
                # The same bodyweights on both sides, weighted by lifters.
                old = {b: v for b, v in data[lift, sex, age].items() if b in medians}
                used = {b: v for b, v in old.items() if len(v) >= 20}
                count = sum(map(len, used.values()))
                ratio = sum(
                    len(v) * statistics.median(v) / medians[b] for b, v in used.items()
                )
                # Never rises with age.
                last = factors[age] = round(min(last, ratio / count), 2)
                print(f"# {lift} {sex} {age}: {count} lifters", file=sys.stderr)
            print(f"    {sex}:")
            kg = ", ".join(f"{b}: {v:.1f}" for b, v in medians.items())
            print(f"      bodyweight_kg: {{{kg}}}")
            print(
                "      age: {35: 1.0, "
                + ", ".join(f"{a}: {f}" for a, f in factors.items())
                + "}"
            )
            low = min(len(adult[b]) for b in bands)
            print(f"# {lift} {sex} adults: at least {low} per band", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1])
