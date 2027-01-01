import hashlib

import pytest

from analysis.config import load_exercise
from analysis.movement import recognize
from analysis.pose import Frame, Keypoints, Landmark
from eval.clips import CLIPS_DIR, fetch, load_clip, read_manifest, trim

# The elbows close as the third press ends, so its view check fails (1.06 < 1.10).
COUNTED = {"shoulder_press_front": 2}


def keypoints(xs: list[float]) -> Keypoints:
    frames = [
        Frame(i * 100, [Landmark(x, 0.5, 0.0, 1.0)] * 33) for i, x in enumerate(xs)
    ]
    return Keypoints("v.mp4", 100, 100, 100 * len(xs), frames)


def test_altered_hash_fails_and_leaves_nothing(tmp_path):
    source = tmp_path / "source.mp4"
    source.write_bytes(b"video")
    entry = {"url": source.as_uri(), "sha256": hashlib.sha256(b"other").hexdigest()}
    with pytest.raises(ValueError, match="sha256"):
        fetch("crunch", entry, tmp_path / "out")
    assert list((tmp_path / "out").iterdir()) == []

    entry["sha256"] = hashlib.sha256(b"video").hexdigest()
    path = fetch("crunch", entry, tmp_path / "out")
    path.write_bytes(b"altered")
    with pytest.raises(ValueError, match="sha256"):
        fetch("crunch", entry, tmp_path / "out")
    assert path.exists()


@pytest.mark.parametrize("start, end", [(-1, 200), (0, 301), (200, 200)])
def test_trim_outside_video_fails(start, end):
    with pytest.raises(ValueError, match="outside"):
        trim(keypoints([0.1, 0.5, 0.1]), start, end)


def test_trim_rebases_and_loops_only_matching_ends():
    clip = trim(keypoints([0.9, 0.1, 0.5, 0.1]), 100, 300, loops=2)
    assert [f.t_ms for f in clip.frames] == [0, 100, 200, 300, 400, 500]
    assert clip.duration_ms == 600
    with pytest.raises(ValueError, match="cannot loop"):
        trim(keypoints([0.1, 0.5, 0.9]), 0, 300, loops=2)


@pytest.mark.parametrize("exercise", read_manifest())
def test_real_clip(exercise):
    if not (CLIPS_DIR / f"{exercise}.keypoints.json").exists():
        pytest.skip(f"{exercise}: not in out/clips, run `uv run python -m eval.clips`")
    entry = read_manifest()[exercise]
    clip = load_clip(exercise)
    assert clip.duration_ms == entry["end_ms"] - entry["start_ms"]
    assert entry["reps"] >= 1
    assert sum(f.landmarks is not None for f in clip.frames) > 0.9 * len(clip.frames)
    (match,), status = recognize(clip, [load_exercise(exercise)], exercise=exercise)
    assert status == "recognized"
    assert len(match.reps) == COUNTED.get(exercise, entry["reps"])
