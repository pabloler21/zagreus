"""uv run python -m eval.clips: one licensed test clip per exercise, plus its keypoints.

eval/clips.json lists the sources. Videos and keypoints stay in out/clips (gitignored).
"""

import hashlib
import itertools
import json
import math
import statistics
import urllib.parse
import urllib.request
from dataclasses import replace
from pathlib import Path, PurePosixPath
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from analysis.pose import Keypoints

MANIFEST = Path(__file__).with_name("clips.json")
CLIPS_DIR = Path(__file__).parents[1] / "out" / "clips"
# Shoulders to ankles: the joints compared to decide whether a clip can be looped.
_BODY = (11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28)
_LOOP_TOLERANCE = 0.03  # mean joint displacement, as a fraction of the frame


def read_manifest() -> dict:
    return json.loads(MANIFEST.read_text(encoding="utf-8"))


def _sha256(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def fetch(exercise: str, entry: dict, root: Path = CLIPS_DIR) -> Path:
    """Download one clip, or reuse it, and check its hash."""
    suffix = PurePosixPath(urllib.parse.urlparse(entry["url"]).path).suffix
    path = root / f"{exercise}{suffix}"
    if path.exists():
        if _sha256(path) != entry["sha256"]:
            raise ValueError(f"{path}: sha256 does not match clips.json")
        return path
    root.mkdir(parents=True, exist_ok=True)
    part = path.with_name(path.name + ".part")
    request = urllib.request.Request(
        entry["url"], headers={"User-Agent": "clip-fetcher/1.0"}
    )
    with urllib.request.urlopen(request, timeout=60) as response:
        part.write_bytes(response.read())
    if _sha256(part) != entry["sha256"]:
        part.unlink()
        raise ValueError(f"{exercise}: downloaded file does not match its sha256")
    part.replace(path)
    return path


def crop_video(
    source: Path, out: Path, box: list[int], start_ms: int, end_ms: int
) -> None:
    """Cut the box of [start_ms, end_ms] out of a long or multi-camera video."""
    import cv2

    x, y, w, h = box
    cap = cv2.VideoCapture(str(source))
    part = out.with_name(f"{out.stem}.part.mp4")
    fps = cap.get(cv2.CAP_PROP_FPS)
    writer = cv2.VideoWriter(str(part), cv2.VideoWriter_fourcc(*"mp4v"), fps, (w, h))
    try:
        # A few extra frames so the sampled timestamps still reach end_ms.
        for i in range(math.ceil((end_ms + 200) / 1000 * fps)):
            ok, frame = cap.read()
            if not ok:
                break
            if i >= round(start_ms / 1000 * fps):
                writer.write(frame[y : y + h, x : x + w])
    finally:
        cap.release()
        writer.release()
    part.replace(out)


def _loopable(first, last) -> bool:
    if first.landmarks is None or last.landmarks is None:
        return False
    moved = [
        math.dist((a.x, a.y), (b.x, b.y))
        for i in _BODY
        for a, b in [(first.landmarks[i], last.landmarks[i])]
        if a.visibility >= 0.5 and b.visibility >= 0.5
    ]
    return bool(moved) and statistics.mean(moved) <= _LOOP_TOLERANCE


def shift(kp: "Keypoints", ms: int) -> "Keypoints":
    frames = [replace(f, t_ms=f.t_ms + ms) for f in kp.frames]
    return replace(kp, duration_ms=kp.duration_ms + ms, frames=frames)


def trim(kp: "Keypoints", start_ms: int, end_ms: int, loops: int = 1) -> "Keypoints":
    """Keep [start_ms, end_ms], rebase time to 0 and optionally repeat it."""
    if not 0 <= start_ms < end_ms <= kp.duration_ms:
        raise ValueError(
            f"{kp.video}: [{start_ms}, {end_ms}] ms outside 0..{kp.duration_ms}"
        )
    frames = [
        replace(f, t_ms=f.t_ms - start_ms)
        for f in kp.frames
        if start_ms <= f.t_ms <= end_ms
    ]
    if not frames:
        raise ValueError(f"{kp.video}: no frames in [{start_ms}, {end_ms}] ms")
    duration = end_ms - start_ms
    if loops > 1:
        if len(frames) < 2 or not _loopable(frames[0], frames[-1]):
            raise ValueError(f"{kp.video}: first and last frames differ, cannot loop")
        step = statistics.median(b.t_ms - a.t_ms for a, b in itertools.pairwise(frames))
        period = round(frames[-1].t_ms + step)
        frames = [
            replace(f, t_ms=f.t_ms + i * period) for i in range(loops) for f in frames
        ]
        duration = period * loops
    return replace(kp, duration_ms=duration, frames=frames)


def load_clip(exercise: str, loops: int = 1) -> "Keypoints":
    from analysis.pose import load_keypoints

    entry = read_manifest()[exercise]
    kp = load_keypoints(CLIPS_DIR / f"{exercise}.keypoints.json")
    return trim(kp, entry["start_ms"], entry["end_ms"], loops)


def main() -> None:
    from analysis.pose import extract, load_keypoints, save_keypoints

    # One clip at a time: MediaPipe has run this machine out of memory before.
    for exercise, entry in read_manifest().items():
        video = fetch(exercise, entry)
        # ponytail: delete the crop and keypoints by hand after editing an entry.
        out = CLIPS_DIR / f"{exercise}.keypoints.json"
        if out.exists():
            load_keypoints(out)
        else:
            if "crop" in entry:
                panel = CLIPS_DIR / f"{exercise}.crop.mp4"
                start, end = entry["start_ms"], entry["end_ms"]
                crop_video(video, panel, entry["crop"], start, end)
                # Keep the keypoints on the source video's clock.
                save_keypoints(shift(extract(panel), start), out)
            else:
                save_keypoints(extract(video), out)
        load_clip(exercise)  # fails here if the interval does not fit the video
        print(f"{exercise}: ok", flush=True)


if __name__ == "__main__":
    main()
