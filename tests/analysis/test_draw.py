from pathlib import Path

import cv2
import pytest

from analysis.draw import _current_rep_number, _label, render
from analysis.pose import Frame, Keypoints, Landmark, read_frames
from analysis.reps import Rep
from tests.analysis.helpers import make_video


def _landmarks_in_lower_right() -> list[Landmark]:
    lms = [Landmark(0.8, 0.8, 0.0, 1.0) for _ in range(33)]
    lms[11] = Landmark(0.65, 0.6, 0.0, 1.0)
    lms[13] = Landmark(0.8, 0.8, 0.0, 1.0)
    lms[15] = Landmark(0.95, 0.65, 0.0, 1.0)
    return lms


def _decode_all(path: Path) -> list:
    cap = cv2.VideoCapture(str(path))
    try:
        frames = []
        while True:
            ok, frame = cap.read()
            if not ok:
                break
            frames.append(frame)
        return frames
    finally:
        cap.release()


def test_render_writes_every_sampled_frame(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=2, size=(180, 320))  # vertical
    frames = [Frame(t, None) for t, _ in read_frames(video)]
    kp = Keypoints("v.mp4", 180, 320, 2000, frames)
    out = tmp_path / "out.mp4"

    written = render(video, kp, "left", [], out, min_visibility=0.5)

    assert written == len(frames)
    decoded = _decode_all(out)
    assert len(decoded) == len(frames)
    for frame in decoded:
        assert (frame.shape[1], frame.shape[0]) == (180, 320)
        # Even without a person, the label is drawn in bone white over the scrim.
        assert frame[5:45, 5:170].max() > 180


def test_render_matches_keypoints_by_timestamp(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=1, size=(320, 180))
    sampled = list(read_frames(video))
    assert len(sampled) >= 3
    target_t = sampled[1][0]
    lms = _landmarks_in_lower_right()
    # Only the second sampled timestamp is present (out of order, plus an extra
    # timestamp that never occurs in the decoded video).
    kp = Keypoints(
        "v.mp4",
        320,
        180,
        1000,
        [Frame(999_999, lms), Frame(target_t, lms)],
    )
    out = tmp_path / "out.mp4"

    written = render(video, kp, "left", [], out, min_visibility=0.5)

    assert written == len(sampled)
    decoded = _decode_all(out)
    assert len(decoded) == len(sampled)
    # Lower-right area is clear of the top-left label: a skeleton appears only on
    # the frame whose t_ms matches the keypoints.
    assert decoded[0][100:, 195:].max() < 160
    assert decoded[1][100:, 195:].max() > 180
    assert decoded[2][100:, 195:].max() < 160


def test_render_returns_zero_when_no_frames_decoded(monkeypatch, tmp_path):
    monkeypatch.setattr("analysis.draw.read_frames", lambda path: iter(()))
    kp = Keypoints("v.mp4", 180, 320, 0, [])

    assert (
        render(Path("v.mp4"), kp, "left", [], tmp_path / "out.mp4", min_visibility=0.5)
        == 0
    )


def test_render_rejects_mismatched_keypoint_size(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=1, size=(320, 180))
    kp = Keypoints("v.mp4", 180, 320, 1000, [])
    out = tmp_path / "out.mp4"

    with pytest.raises(ValueError, match="320"):
        render(video, kp, "left", [], out, min_visibility=0.5)
    assert not out.exists()


def test_current_rep_number_uses_rep_ranges_and_finished_count():
    reps = [
        Rep(1, 100, 200, 300, 40.0, 160.0),
        Rep(2, 400, 500, 600, 40.0, 160.0),
    ]
    assert _current_rep_number(0, reps) == 0
    assert _current_rep_number(100, reps) == 1
    assert _current_rep_number(300, reps) == 1
    assert _current_rep_number(350, reps) == 1
    assert _current_rep_number(450, reps) == 2
    assert _current_rep_number(650, reps) == 2


def test_label_formats_angle_and_missing_angle():
    reps = [Rep(1, 100, 200, 300, 40.0, 160.0)]
    assert _label(50, None, reps) == "Rep 00 · —"
    assert _label(150, 91.6, reps) == "Rep 01 · 92°"
    assert _label(150, 91.4, reps) == "Rep 01 · 91°"
