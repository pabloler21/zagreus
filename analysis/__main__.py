"""uv run python -m analysis VIDEO --exercise NAME: video in, rep report out."""

import argparse
import json
import sys
import time
from pathlib import Path

from analysis.config import load_exercise
from analysis.draw import render
from analysis.pose import extract, load_keypoints, save_keypoints
from analysis.report import analyze, build_report


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Count the reps in one video of one set."
    )
    parser.add_argument("video", type=Path)
    parser.add_argument(
        "--exercise", required=True, help="a file name in rules/, e.g. curl_side"
    )
    parser.add_argument(
        "--keypoints", type=Path, help="reuse saved keypoints, skip MediaPipe"
    )
    parser.add_argument("--out", type=Path, default=Path("out"))
    parser.add_argument("--video-out", type=Path, help="write the annotated video here")
    args = parser.parse_args(argv)
    # Windows consoles default to cp1252, which breaks "·" and accents.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

    start = time.perf_counter()
    try:
        cfg = load_exercise(args.exercise)
        if args.keypoints:
            kp = load_keypoints(args.keypoints)
        else:
            kp = extract(args.video)
            args.out.mkdir(parents=True, exist_ok=True)
            save_keypoints(kp, args.out / f"{args.video.stem}.keypoints.json")
        side, reps = analyze(kp, cfg)
        if args.video_out:
            args.video_out.parent.mkdir(parents=True, exist_ok=True)
            render(
                args.video,
                kp,
                side,
                reps,
                args.video_out,
                min_visibility=cfg.min_visibility,
            )
        processing_ms = round((time.perf_counter() - start) * 1000)
        report = build_report(kp, cfg, side, reps, processing_ms)
        args.out.mkdir(parents=True, exist_ok=True)
        out_path = args.out / f"{args.video.stem}.report.json"
        out_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    # OSError: missing file or model. ValueError: video too long or a bad rule file.
    except (OSError, ValueError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1

    print(out_path)
    print(f"{len(reps)} reps · lado {side} · {processing_ms / 1000:.1f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
