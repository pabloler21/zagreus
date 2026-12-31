import pytest

from analysis.reps import count_reps, find_extrema
from tests.analysis.helpers import shift, wave


def test_three_curls_from_extended():
    reps = count_reps([wave(3)], "max", 40, 600)
    assert len(reps) == 3
    assert [r.n for r in reps] == [1, 2, 3]
    assert reps[0].turn_ms == pytest.approx(1000, abs=70)
    assert reps[0].angle_min_deg == pytest.approx(40, abs=1)
    assert reps[0].angle_max_deg == pytest.approx(160, abs=1)


def test_last_rep_counts_when_the_set_ends_extended():
    assert len(count_reps([wave(1)], "max", 40, 600)) == 1


def test_noise_does_not_add_reps():
    assert len(count_reps([wave(3, noise=5)], "max", 40, 600)) == 3


def test_small_wiggles_are_not_reps():
    assert count_reps([wave(5, low=90, high=110)], "max", 40, 600) == []


def test_press_starts_at_the_bottom():
    assert len(count_reps([wave(4, start="min")], "min", 40, 600)) == 4


def test_too_fast_reps_are_dropped():
    assert count_reps([wave(3, period_ms=400)], "max", 40, 600) == []


def test_a_rep_never_spans_two_segments():
    # joined, these would give 2 reps: the second would cross the gap
    first, second = wave(1.5), shift(wave(0.5, start="min"), by_ms=5000)
    assert len(count_reps([first, second], "max", 40, 600)) == 1


def test_extrema_alternate():
    kinds = [k for k, _, _ in find_extrema(wave(2, noise=5), 40)]
    assert kinds == ["max", "min", "max", "min", "max"]
