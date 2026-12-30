import subprocess
import sys
from pathlib import Path

import pytest

from analysis.pose import Frame, Keypoints
from analysis.series import angle_deg, elbow_series, pick_side, smooth, split_and_fill
from tests.analysis.helpers import keypoints_with


def test_core_modules_do_not_import_pose_stack():
    repo_root = Path(__file__).resolve().parents[2]
    code = (
        "import sys, analysis.series, analysis.reps, analysis.report; "
        "assert 'cv2' not in sys.modules and 'mediapipe' not in sys.modules "
        "and 'numpy' not in sys.modules"
    )
    subprocess.run([sys.executable, "-c", code], cwd=repo_root, check=True)


def test_right_angle():
    assert angle_deg((1, 0), (0, 0), (0, 1)) == pytest.approx(90)


def test_straight_and_degenerate():
    assert angle_deg((-1, 0), (0, 0), (1, 0)) == pytest.approx(180)
    assert angle_deg((0, 0), (0, 0), (1, 0)) is None


def test_elbow_angle_uses_pixels_not_normalized_coords():
    # shoulder (0,0), elbow (0.5,0.5), wrist (1,0): 90° normalised, 126.87° on a 2:1 frame
    kp = keypoints_with(width=200, height=100, left=((0, 0), (0.5, 0.5), (1, 0)))
    assert elbow_series(kp, "left", 0.5)[0][1] == pytest.approx(126.87, abs=0.01)


def test_low_visibility_is_a_gap():
    kp = keypoints_with(left_vis=0.3)
    assert elbow_series(kp, "left", 0.5)[0][1] is None


def test_both_averages_the_elbows_and_needs_both():
    kp = keypoints_with(
        width=100,
        height=100,
        left=((0, 0), (0, 1), (1, 1)),  # 90°
        right=((-1, 0), (0, 0), (1, 0)),  # 180°
    )
    assert elbow_series(kp, "both", 0.5)[0][1] == pytest.approx(135)
    assert elbow_series(keypoints_with(right_vis=0.1), "both", 0.5)[0][1] is None


def test_no_person_is_a_gap():
    kp = Keypoints("v.mp4", 100, 100, 1000, [Frame(0, None)])
    assert elbow_series(kp, "left", 0.5) == [(0, None)]


def test_pick_side_prefers_the_visible_arm():
    assert pick_side(keypoints_with(left_vis=0.9, right_vis=0.3)) == "left"
    assert pick_side(keypoints_with(left_vis=0.2, right_vis=0.8)) == "right"


def test_short_gap_is_interpolated():
    s = [(0, 10.0), (100, None), (200, 30.0)]
    assert split_and_fill(s, 300) == [[(0, 10.0), (100, 20.0), (200, 30.0)]]


def test_tracking_jump_splits_before_gap_filling():
    series = [(0, 30.0), (40, None), (80, 110.0), (280, 30.0)]
    assert split_and_fill(series, 300, 500) == [[(0, 30.0)], [(80, 110.0), (280, 30.0)]]


def test_long_gap_splits_and_edges_are_dropped():
    s = [(0, None), (100, 10.0), (200, 20.0), (300, None), (900, 40.0), (1000, 50.0)]
    assert split_and_fill(s, 300) == [
        [(100, 10.0), (200, 20.0)],
        [(900, 40.0), (1000, 50.0)],
    ]


def test_smooth_keeps_a_constant_and_flattens_a_spike():
    flat = [(t, 5.0) for t in range(0, 1000, 67)]
    assert smooth(flat, 200) == flat
    spike = [(t, 100.0 if t == 335 else 0.0) for t in range(0, 1000, 67)]
    assert max(v for _, v in smooth(spike, 200)) < 50
