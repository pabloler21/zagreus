"""uv run python -m eval.demos: one tracked repetition of a real person per exercise.

Home plays them. Needs the clips of `python -m eval.clips`. The results are processed
video: they go to the ignored app assets, never to the repo. Without them the app draws
the plain figure.
"""

import math
from pathlib import Path

import cv2

from analysis.config import load_exercise
from analysis.movement import recognize
from analysis.pose import TARGET_FPS, Frame, _decoded, _open, load_keypoints, sampled
from analysis.series import JOINTS
from eval.clips import CLIPS_DIR, load_clip, read_manifest

OUT = Path(__file__).parents[1] / "app" / "assets" / "local"
_HEIGHT = 640
_MIN_ASPECT = 0.8
_MARGIN = 0.12  # of the body's longest side
_REPEATS = 3  # then it rests
_INK = (241, 244, 244)
_LINKS = [(11, 12), (23, 24)] + [
    (a + s, b + s)
    for a, b in [(11, 13), (13, 15), (11, 23), (23, 25), (25, 27), (27, 31)]
    for s in (0, 1)
]
_BODY = sorted({i for link in _LINKS for i in link} | {0})


def sources() -> dict:
    """Real people only, and nothing that asks for a credit on screen."""
    return {e: c for e, c in read_manifest().items() if "Public Domain" in c["note"]}


def body_box(frames: list[Frame], w: int, h: int) -> tuple[int, int, int, int]:
    """What the body reaches during the repetition, inside a w x h picture."""
    xs = [f.landmarks[i].x * w for f in frames for i in _BODY]
    ys = [f.landmarks[i].y * h for f in frames for i in _BODY]
    pad = _MARGIN * max(max(xs) - min(xs), max(ys) - min(ys))
    y1, y2 = max(0, min(ys) - pad), min(h, max(ys) + pad)
    wide = min(w, max(max(xs) - min(xs) + 2 * pad, _MIN_ASPECT * (y2 - y1)))
    x1 = min(max(0, (min(xs) + max(xs) - wide) / 2), w - wide)
    return round(x1), round(y1), round(x1 + wide), round(y2)


def render(exercise: str, entry: dict, out: Path) -> Path:
    (match,), _ = recognize(
        load_clip(exercise), [load_exercise(exercise)], exercise=exercise
    )
    rep = match.reps[len(match.reps) // 2]
    start, end = (entry["start_ms"] + t for t in (rep.start_ms, rep.end_ms))
    kp = load_keypoints(CLIPS_DIR / f"{exercise}.keypoints.json")
    tracked = [f for f in kp.frames if start <= f.t_ms <= end and f.landmarks]
    x, y, w, h = entry.get("crop", (0, 0, kp.width, kp.height))
    x1, y1, x2, y2 = body_box(tracked, w, h)
    scale = _HEIGHT / (y2 - y1)
    sides = ("left", "right") if match.side == "both" else (match.side,)
    measured = [JOINTS[match.config.joint][side] for side in sides]

    frames = []
    cap = _open(CLIPS_DIR / f"{exercise}.mp4")
    for t, bgr in sampled(_decoded(cap), TARGET_FPS):
        if t > end:
            break
        if t < start:
            continue
        # Black and white: the app has no hue.
        grey = cv2.cvtColor(bgr[y : y + h, x : x + w], cv2.COLOR_BGR2GRAY)
        grey = cv2.resize(
            cv2.convertScaleAbs(grey[y1:y2, x1:x2], alpha=0.75),
            None,
            fx=scale,
            fy=scale,
            interpolation=cv2.INTER_CUBIC,
        )
        picture = cv2.cvtColor(grey, cv2.COLOR_GRAY2BGR)
        body = min(tracked, key=lambda f: abs(f.t_ms - t)).landmarks
        at = [
            (round((p.x * w - x1) * scale), round((p.y * h - y1) * scale)) for p in body
        ]
        for a, b in _LINKS:
            cv2.line(picture, at[a], at[b], _INK, 3, cv2.LINE_AA)
        for a, b, c in measured:
            cv2.line(picture, at[a], at[b], _INK, 7, cv2.LINE_AA)
            cv2.line(picture, at[b], at[c], _INK, 7, cv2.LINE_AA)
            for px, py in (at[a], at[b], at[c]):
                cv2.rectangle(picture, (px - 8, py - 8), (px + 8, py + 8), _INK, -1)
        frames.append(picture)
    cap.release()

    animation = cv2.Animation()
    animation.frames = frames
    animation.durations = [math.ceil(1000 / TARGET_FPS)] * len(frames)
    animation.loop_count = _REPEATS
    path = out / f"demo_{exercise}.webp"
    if not cv2.imwriteanimation(str(path), animation, [cv2.IMWRITE_WEBP_QUALITY, 60]):
        raise OSError(f"could not write {path}")
    return path


def main() -> None:
    OUT.mkdir(exist_ok=True)
    for exercise, entry in sources().items():
        path = render(exercise, entry, OUT)
        print(f"{path.name}: {path.stat().st_size // 1024} KB", flush=True)


if __name__ == "__main__":
    main()
