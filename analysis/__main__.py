"""uv run python -m analysis VIDEO [--exercise NAME] [--experimental]."""

import argparse
import json
import sys
import time
from pathlib import Path

from analysis.coaching import summarize
from analysis.config import EXERCISES, load_coaching, load_exercise
from analysis.draw import render
from analysis.movement import feedback, recognize
from analysis.pose import extract, load_keypoints, save_keypoints
from analysis.report import analyze, build_report


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Count the reps in one video of one set."
    )
    parser.add_argument("video", type=Path)
    parser.add_argument(
        "--exercise",
        default="auto",
        help="auto (default), " + ", ".join(EXERCISES),
    )
    parser.add_argument(
        "--keypoints", type=Path, help="reuse saved keypoints, skip MediaPipe"
    )
    parser.add_argument("--out", type=Path, default=Path("out"))
    parser.add_argument("--video-out", type=Path, help="write the annotated video here")
    parser.add_argument(
        "--experimental",
        action="store_true",
        help="include unvalidated technique metrics",
    )
    args = parser.parse_args(argv)
    # Windows consoles default to cp1252, which breaks "·" and accents.
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")

    start = time.perf_counter()
    try:
        auto = args.exercise == "auto"
        # Naming the exercise alone keeps the original angle-only count.
        recognized = auto or args.experimental
        configs = [load_exercise(n) for n in (EXERCISES if auto else [args.exercise])]
        if args.keypoints:
            kp = load_keypoints(args.keypoints)
        else:
            kp = extract(args.video)
            args.out.mkdir(parents=True, exist_ok=True)
            save_keypoints(kp, args.out / f"{args.video.stem}.keypoints.json")
        details = {}
        if recognized:
            matches, status = recognize(
                kp, configs, exercise=None if auto else args.exercise
            )
            if status == "recognized":
                match = matches[0]
                cfg, side, reps = match.config, match.side, match.reps
                if args.experimental:
                    result = details["feedback"] = feedback(kp, match)
                    details["coaching"] = summarize(kp, match, result, load_coaching())
            else:
                side, reps = None, []
                if matches:
                    details["candidates"] = [m.config.exercise for m in matches]
                details["message"] = {
                    "no_pose": "No se detectó a la persona. Revisá el encuadre.",
                    "ambiguous": "Hay más de un ejercicio posible. Indicá cuál con --exercise.",
                    "unsupported_view": "La cámara no está en el ángulo que necesita el ejercicio.",
                    "unknown": "Movimiento sin identificar. Mostrá el cuerpo completo durante una repetición completa.",
                }[status]
            details.update(schema=2, status=status)
        else:
            cfg = configs[0]
            side, reps = analyze(kp, cfg)
        if args.video_out and side:
            args.video_out.parent.mkdir(parents=True, exist_ok=True)
            render(
                args.video,
                kp,
                side,
                reps,
                args.video_out,
                min_visibility=cfg.min_visibility,
                joint=cfg.joint,
            )
        processing_ms = round((time.perf_counter() - start) * 1000)
        if side:
            report = build_report(kp, cfg, side, reps, processing_ms)
        else:
            report = {
                "video": kp.video,
                "exercise": None,
                "side": None,
                "reps": [],
                "duration_ms": kp.duration_ms,
                "processing_ms": processing_ms,
            }
        report.update(details)
        args.out.mkdir(parents=True, exist_ok=True)
        out_path = args.out / f"{args.video.stem}.report.json"
        out_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    # OSError: missing file or model. ValueError: video too long or a bad rule file.
    except (OSError, ValueError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1

    print(out_path)
    if side:
        print(
            f"{cfg.exercise} · {len(reps)} reps · lado {side} · {processing_ms / 1000:.1f} s"
        )
    else:
        print(details["message"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
