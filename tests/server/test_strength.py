"""The rank scale and its arithmetic. No database needed."""

import copy
from datetime import UTC, datetime
from pathlib import Path

import pytest
import yaml

from server import strength
from server.strength import (
    estimate_max,
    full_reps,
    load,
    place,
    reference,
    season,
)

YAML = Path(__file__).resolve().parents[2] / "rules" / "strength.yaml"


def test_estimated_max_counts_at_most_five_reps():
    assert estimate_max(100, 1) == 100
    assert round(estimate_max(100, 3), 1) == 105.9
    assert estimate_max(100, 8) == estimate_max(100, 5) == 112.5


def test_reference_is_interpolated_and_clamped():
    assert reference("bench_side", "male", 70, 25) == 110
    assert reference("bench_side", "male", 72.5, 25) == 113.75  # between 70 and 75 kg
    assert round(reference("bench_side", "male", 70, 40), 2) == 108.9  # 1.0 and 0.98
    assert reference("bench_side", "male", 200, 25) == 165  # clamped
    assert reference("bench_side", "female", 30, 19) == 50


def test_ninety_one_percent_is_ceraunia():
    p = place(100 * 100 / 110, 100, 110)
    assert (p["id"], p["position"], p["division"]) == ("ceraunia", 8, None)
    assert (p["strength_kg"], p["reference_kg"]) == (100, 110)
    assert p["next"] == {"name": "Ícor", "division": None, "missing_kg": 21.0}


def test_cuts_belong_to_the_rank_above():
    assert place(100 * 99 / 110, 99, 110)["id"] == "ceraunia"  # exactly 90 %
    found = [place(x, None, None)["division"] for x in (50, 52.5, 55, 57.5, 59.99)]
    assert found == [4, 3, 2, 1, 1]
    assert place(29.9, None, None)["id"] == "iron"
    assert place(120, None, None)["next"] is None


def test_next_is_the_following_division_or_rank():
    assert place(50, None, None)["next"] == {
        "name": "Oro",
        "division": 3,
        "missing_kg": None,
    }
    assert place(59, None, None)["next"]["name"] == "Ámbar"
    assert place(59, None, None)["next"]["division"] == 4
    assert place(0, None, None)["next"]["name"] == "Bronce"


@pytest.mark.parametrize(
    ("pct", "progress"),
    [(40, 0), (46.875, 0.6875), (49.999, 0.9999), (50, 0), (15, 0.5),
     (85, 0.5), (100, 0.5), (110, 1), (140, 1)],
)  # fmt: skip
def test_progress_inside_the_rank(pct, progress):
    assert place(pct, None, None)["progress"] == pytest.approx(progress, abs=1e-4)


def test_progress_is_not_full_before_the_next_rank():
    assert place(49.999999, None, None)["progress"] < 1


def test_next_rank_skips_the_divisions():
    p = place(46.875, 84.375, 180)
    assert p["next"] == {"name": "Plata", "division": 1, "missing_kg": 1.5}
    assert p["next_rank"] == {"name": "Oro", "missing_kg": 6.0}
    assert place(46.875, None, None)["next_rank"] == {
        "name": "Oro",
        "missing_kg": None,
    }
    assert place(120, 120, 100)["next_rank"] is None


def test_missing_kilos_round_up_to_half_and_are_never_zero():
    # 100 kg of reference: the cut of Oro III is 52.5 kg.
    assert place(51.9, 51.9, 100)["next"]["missing_kg"] == 1.0
    assert place(52, 52, 100)["next"]["missing_kg"] == 0.5
    assert place(52.499999, 52.499999, 100)["next"]["missing_kg"] == 0.5


def test_full_reps_skips_the_ones_cut_short():
    reps = [{"flags": ["short_squat"]}, {"flags": ["torso_lean"]}, {"flags": []}]
    assert full_reps("squat_side", reps) == 2
    assert full_reps("curl_side", reps) is None


def test_seasons_follow_argentina():
    assert season(datetime(2027, 1, 1, 2, 30, tzinfo=UTC))[0] == "Temporada 3 de 2026"
    name, start, end = season(datetime(2027, 1, 1, 3, 0, tzinfo=UTC))
    assert name == "Temporada 1 de 2027"
    assert start.isoformat() == "2027-01-01T00:00:00-03:00"
    assert end.isoformat() == "2027-05-01T00:00:00-03:00"
    assert season(datetime(2027, 12, 31, 12, tzinfo=UTC))[2].year == 2028


def _without_table(data):
    del data["reference"]["deadlift"]


def _unknown_fault(data):
    data["incomplete_faults"]["squat_side"] = ["short_range"]


def _unordered_cuts(data):
    data["ranks"][2]["from_pct"] = 20


@pytest.mark.parametrize(
    "break_",
    [
        _unordered_cuts,
        _without_table,
        _unknown_fault,
        lambda d: d["ranks"][0].update(from_pct=1),
        lambda d: d["ranks"][1].update(colour="red"),
        lambda d: d["ranks"][-1].update(divisions=True),
        lambda d: d.pop("season_months"),
        lambda d: d.update(season_months=5),
        lambda d: d.update(max_estimate_reps=0),
        lambda d: d.update(extra=1),
        lambda d: d["reference"]["deadlift"].pop("female"),
        lambda d: d["reference"]["deadlift"]["male"]["age"].update({75: float("nan")}),
        lambda d: d["reference"]["deadlift"]["male"]["age"].update({75: -1}),
        lambda d: d["reference"]["deadlift"]["male"].update(bodyweight_kg={}),
    ],
)
def test_a_broken_scale_does_not_load(tmp_path, break_):
    data = copy.deepcopy(yaml.safe_load(YAML.read_text(encoding="utf-8")))
    break_(data)
    path = tmp_path / "strength.yaml"
    path.write_text(yaml.safe_dump(data, sort_keys=False), encoding="utf-8")
    with pytest.raises(ValueError, match=r"strength\.yaml"):
        load(path)


def test_the_scale_loads():
    assert [r["id"] for r in strength.load().ranks][::8] == ["iron", "ichor"]
