import json

import pytest

from analysis.__main__ import main
from analysis.pose import (
    MODEL_PATH,
    Frame,
    Keypoints,
    Landmark,
    ModelMissingError,
    VideoTooLongError,
    extract,
    load_keypoints,
    read_frames,
    sample_indices,
    save_keypoints,
)
from tests.analysis.helpers import make_video


def test_sample_30fps_keeps_every_other_frame():
    ts = [i * 1000 / 30 for i in range(30)]
    assert sample_indices(ts, 15) == list(range(0, 30, 2))


def test_sample_60fps_keeps_every_fourth_frame():
    ts = [i * 1000 / 60 for i in range(60)]
    assert sample_indices(ts, 15) == list(range(0, 60, 4))


def test_sample_24fps_averages_15_fps():
    ts = [i * 1000 / 24 for i in range(24 * 4)]
    kept = sample_indices(ts, 15)
    assert 59 <= len(kept) <= 61


def test_sample_does_not_burst_after_a_stall():
    ts = [0, 1000, 1010, 1020, 1030, 1066, 1080, 1133]
    assert sample_indices(ts, 15) == [0, 1, 5, 7]


def test_sample_drops_repeated_and_backwards_timestamps():
    ts = [0, 0, 70, 66, 140, 140, 210]
    assert sample_indices(ts, 15) == [0, 2, 4, 6]


def test_sample_keeps_rounded_timestamps_strictly_increasing():
    ts = [0.0, 66.4, 66.6, 133.2]
    kept = sample_indices(ts, 15)
    rounded = [round(ts[i]) for i in kept]
    assert rounded == sorted(set(rounded))


def test_read_frames_samples_about_15_fps(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=2)
    frames = list(read_frames(video))
    times = [t for t, _ in frames]
    assert 28 <= len(frames) <= 31
    assert times == sorted(set(times))
    assert times[0] == 0
    assert frames[0][1].shape == (180, 320, 3)


def test_read_frames_rejects_videos_over_60_s(tmp_path):
    video = make_video(tmp_path / "long.mp4", seconds=61, fps=5, size=(64, 36))
    with pytest.raises(VideoTooLongError, match="60 s"):
        next(read_frames(video))


def test_read_frames_missing_file(tmp_path):
    with pytest.raises(FileNotFoundError, match="nope.mp4"):
        next(read_frames(tmp_path / "nope.mp4"))


def test_keypoints_round_trip(tmp_path):
    kp = Keypoints(
        "v.mp4",
        320,
        180,
        2000,
        [Frame(0, [Landmark(0.1, 0.2, 0.3, 0.9)] * 33), Frame(67, None)],
    )
    save_keypoints(kp, tmp_path / "k.json")
    assert load_keypoints(tmp_path / "k.json") == kp


def test_extract_says_how_to_get_a_missing_model(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=1)
    with pytest.raises(ModelMissingError, match="curl") as exc_info:
        extract(video, model=tmp_path / "missing.task")
    assert "\n" not in str(exc_info.value)


@pytest.mark.parametrize(
    "mutate",
    [
        lambda d: d.update(schema=2),
        lambda d: d["frames"][0].update(landmarks=[d["frames"][0]["landmarks"][0]] * 3),
        lambda d: d.pop("frames"),
        lambda d: d.update(width="320"),
    ],
)
def test_load_keypoints_rejects_malformed_data(tmp_path, mutate, capsys):
    kp = Keypoints(
        "v.mp4",
        320,
        180,
        2000,
        [Frame(0, [Landmark(0.1, 0.2, 0.3, 0.9)] * 33), Frame(67, None)],
    )
    path = tmp_path / "k.json"
    save_keypoints(kp, path)
    data = json.loads(path.read_text(encoding="utf-8"))
    mutate(data)
    path.write_text(json.dumps(data), encoding="utf-8")

    with pytest.raises(ValueError, match=r"k\.json"):
        load_keypoints(path)

    code = main(
        [
            "fake.mp4",
            "--exercise",
            "curl_side",
            "--keypoints",
            str(path),
            "--out",
            str(tmp_path),
        ]
    )
    assert code == 1
    err = capsys.readouterr().err
    assert len(err.strip().splitlines()) == 1 and "Traceback" not in err


@pytest.mark.skipif(not MODEL_PATH.exists(), reason="pose model not downloaded")
def test_extract_on_a_video_without_people(tmp_path):
    video = make_video(tmp_path / "v.mp4", seconds=1, size=(320, 180))
    kp = extract(video)
    assert (kp.width, kp.height) == (320, 180)
    assert 14 <= len(kp.frames) <= 16
    assert all(f.landmarks is None for f in kp.frames)
    assert [f.t_ms for f in kp.frames] == sorted({f.t_ms for f in kp.frames})
