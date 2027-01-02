"""uv run python -m eval.sim prepare|render|compare|report [--only TEXT]"""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

from analysis import pose
from analysis.keypoints import load_keypoints, save_keypoints
from eval.sim import compare, poses

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "out" / "sim"
RESULTS = ROOT / "eval" / "sim" / "results.json"
BODY = ROOT / "eval" / "sim" / "blender_body.py"
SCENE = ROOT / "eval" / "sim" / "blender_scene.py"
CHUNK = 8  # cases per Blender process: starting it is slow, and it can die


class SimError(Exception):
    pass


def blender() -> str:
    path = os.environ.get("ZAGREUS_BLENDER", "")
    if not Path(path).is_file():
        raise SimError(
            "falta Blender: poné en ZAGREUS_BLENDER la ruta absoluta de blender.exe "
            "(versión y MPFB en eval/README.md)"
        )
    return path


def digest(*paths: Path) -> str:
    found = hashlib.sha256()
    for path in paths:
        found.update(path.read_bytes() if path.is_file() else b"")
    return found.hexdigest()


def fingerprint(case: Path) -> str:
    return digest(case, BODY, SCENE)


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8") if path.is_file() else ""


def _write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def is_done(out: Path, clip: str) -> bool:
    """A finished video and truth, made from the current case and scripts."""
    video = out / "videos" / f"{clip}.mp4"
    return (
        video.is_file()
        and (out / "truth" / f"{clip}.json").is_file()
        and _read(video.with_suffix(".sha"))
        == fingerprint(out / "cases" / f"{clip}.json")
    )


def _blender(out: Path, args: list[str]) -> subprocess.Popen:
    out.mkdir(parents=True, exist_ok=True)
    command = [blender(), "-b", "--python-exit-code", "1", "-P", str(SCENE), "--"]
    with (out / "blender.log").open("ab") as log:
        return subprocess.Popen(
            [*command, *args, "--out", str(out)],
            stdout=log,
            stderr=subprocess.STDOUT,
        )


def selected(only: str) -> list[tuple[str, str, str]]:
    found = [c for c in poses.clips() if only in poses.clip_name(*c)]
    if not found:
        raise SimError(f"ningún clip contiene «{only}»")
    return found


def prepare(only: str = "", out: Path = OUT) -> list[str]:
    """Write the case files; returns the clips that could not be written."""
    rigs = [out / "rig_f.json", out / "rig_m.json"]
    stamp = out / "rig.sha"
    if not all(r.is_file() for r in rigs) or _read(stamp) != digest(BODY):
        print("midiendo los maniquíes...", flush=True)
        for rig in rigs:
            rig.unlink(missing_ok=True)
        code = _blender(out, ["--measure"]).wait()
        if code or not all(r.is_file() for r in rigs):
            raise SimError(
                f"Blender no pudo medir los maniquíes (¿está MPFB instalado?). "
                f"Detalle en {out / 'blender.log'}"
            )
        _write(stamp, digest(BODY))
    sizes = {sex: json.loads(_read(out / f"rig_{sex}.json")) for sex in "fm"}
    failed = []
    for exercise, case, sex in selected(only):
        clip = poses.clip_name(exercise, case, sex)
        path = out / "cases" / f"{clip}.json"
        try:
            data = poses.bone_case(exercise, case, sex, sizes[sex])
        except (ValueError, ZeroDivisionError) as error:
            path.unlink(missing_ok=True)
            print(f"{clip}: {error}")
            failed.append(clip)
            continue
        _write(path, json.dumps(data, separators=(",", ":")))
    return failed


def render_pending(out: Path, clips: list[str]) -> list[str]:
    """Render what is not up to date; returns the clips that failed."""
    pending = [c for c in clips if not is_done(out, c)]
    print(f"{len(pending)} clips por grabar, {len(clips) - len(pending)} al día")
    if not pending:
        return []
    blender()
    start, done = time.monotonic(), []

    def run(chunk: list[str]) -> int:
        for clip in chunk:  # what appears from now on is new
            for stale in (f"videos/{clip}.mp4", f"videos/{clip}.sha"):
                (out / stale).unlink(missing_ok=True)
            (out / "truth" / f"{clip}.json").unlink(missing_ok=True)
        cases = [out / "cases" / f"{c}.json" for c in chunk]
        prints = {c: fingerprint(p) for c, p in zip(chunk, cases, strict=True)}
        process = _blender(out, [str(p) for p in cases])
        try:
            while True:
                code = process.poll()
                for clip in chunk:
                    video = out / "videos" / f"{clip}.mp4"
                    truth = out / "truth" / f"{clip}.json"
                    if clip in done or not (video.is_file() and truth.is_file()):
                        continue
                    # The truth file may still be half written while Blender runs.
                    try:
                        json.loads(_read(truth))
                    except json.JSONDecodeError:
                        continue
                    _write(video.with_suffix(".sha"), prints[clip])
                    done.append(clip)
                    elapsed = time.monotonic() - start
                    print(
                        f"[{len(done)}/{len(pending)}] {clip} · {elapsed:.0f} s",
                        flush=True,
                    )
                if code is not None:
                    return code
                time.sleep(1)
        finally:
            if process.poll() is None:
                process.kill()

    for i in range(0, len(pending), CHUNK):
        chunk = pending[i : i + CHUNK]
        if run(chunk) and len(chunk) > 1:
            # A crash stops the whole chunk: give each unfinished clip its own process.
            for clip in [c for c in chunk if c not in done]:
                run([clip])
    return [c for c in pending if c not in done]


def keypoints(out: Path, clip: str, fresh: bool):
    """MediaPipe's points of a video, kept while the video does not change."""
    video = out / "videos" / f"{clip}.mp4"
    cached = out / "keypoints" / f"{clip}.json"
    stamp = cached.with_suffix(".sha")
    made_from = digest(video)
    if not fresh and cached.is_file() and _read(stamp) == made_from:
        return load_keypoints(cached)
    stamp.unlink(missing_ok=True)
    kp = pose.extract(video, ROOT / pose.MODEL_PATH)
    cached.parent.mkdir(parents=True, exist_ok=True)
    save_keypoints(kp, cached)
    _write(stamp, made_from)
    # Read back, so a first run and a cached one see the same rounded points.
    return load_keypoints(cached)


def compare_all(only: str, fresh: bool) -> int:
    rows, missing = [], []
    clips = selected(only)
    for n, (exercise, case, sex) in enumerate(clips, 1):
        clip = poses.clip_name(exercise, case, sex)
        if not is_done(OUT, clip):
            missing.append(clip)
            continue
        # The label the video was made from, not today's catalog.
        label = json.loads(_read(OUT / "cases" / f"{clip}.json"))["label"]
        truth = load_keypoints(OUT / "truth" / f"{clip}.json")
        row = compare.compare_clip(clip, label, truth, keypoints(OUT, clip, fresh))
        rows.append(row)
        print(f"[{n}/{len(clips)}] {clip} · {row['cause'] or 'ok'}", flush=True)
    if not rows:
        raise SimError("no hay ningún video al día para comparar: corré render")
    path = OUT / "results.partial.json" if only else RESULTS
    write_results(path, rows, sorted(missing))
    print(path)
    if missing:
        print(f"sin video al día ({len(missing)}): {', '.join(missing)}")
    return 1 if missing else 0


def write_results(path: Path, rows: list[dict], missing: list[str]) -> None:
    """One clip per line, sorted, so two runs can be compared."""

    def dump(value) -> str:
        return json.dumps(value, sort_keys=True, separators=(",", ":"))

    rows = sorted(rows, key=lambda r: r["clip"])
    lines = ",\n".join(dump(r) for r in rows)
    _write(
        path,
        f'{{"clips":[\n{lines}\n],\n"missing":{dump(missing)},\n'
        f'"summary":{dump(compare.summarize(rows))}}}\n',
    )


def report(only: str) -> None:
    partial = OUT / "results.partial.json"
    source = partial if only and partial.is_file() else RESULTS
    if not source.is_file():
        raise SimError(f"falta {source}: corré compare")
    results = json.loads(_read(source))
    for key in ("clips", "missing"):
        results[key] = [
            r for r in results[key] if only in (r if key == "missing" else r["clip"])
        ]
    path = OUT / ("report.partial.md" if only else "report.md")
    _write(path, compare.report_text(results, _read(OUT / "notes.md").strip()))
    print(path)


def main() -> int:
    parser = argparse.ArgumentParser(prog="python -m eval.sim")
    parser.add_argument("command", choices=("prepare", "render", "compare", "report"))
    parser.add_argument("--only", default="", help="part of the clip name")
    parser.add_argument("--fresh", action="store_true", help="compare: extract again")
    args = parser.parse_args()
    # Windows consoles default to cp1252, which breaks "·" and accents.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    try:
        if args.command == "compare":
            return compare_all(args.only, args.fresh)
        if args.command == "report":
            report(args.only)
            return 0
        failed = prepare(args.only)
        if args.command == "render":
            clips = [poses.clip_name(*c) for c in selected(args.only)]
            failed += render_pending(OUT, [c for c in clips if c not in failed])
        if failed:
            print(f"fallaron ({len(failed)}): {', '.join(failed)}", file=sys.stderr)
        return 1 if failed else 0
    except (SimError, pose.ModelMissingError) as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
