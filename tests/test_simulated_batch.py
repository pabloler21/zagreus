"""Run synthetic sequences through the CLI, serialized reports and evaluator."""

import json
from dataclasses import replace

import analysis.__main__
from analysis.__main__ import main
from analysis.config import load_exercise
from analysis.pose import save_keypoints
from eval.metrics import evaluate, read_labels, summary
from tests.analysis.test_simulated_sets import EXERCISES, simulate


def test_simulated_batch(tmp_path, monkeypatch):
    legacy = ("curl_side", "shoulder_press_front", "squat_side", "bench_side")
    monkeypatch.setattr(analysis.__main__, "EXERCISES", legacy)
    rules = {name: load_exercise(name).faults[0].id for name in EXERCISES}
    rows = ["video,exercise,start_ms,end_ms,errors"]

    def run(kp, stem):
        video = stem + ".mp4"
        path = tmp_path / (stem + ".keypoints.json")
        save_keypoints(replace(kp, video=video), path)
        assert (
            main(
                [
                    video,
                    "--experimental",
                    "--keypoints",
                    str(path),
                    "--out",
                    str(tmp_path),
                ]
            )
            == 0
        )
        return json.loads(
            (tmp_path / (stem + ".report.json")).read_text(encoding="utf-8")
        )

    for name, rule in rules.items():
        for idx, half in enumerate((700, 850, 1100, 1250, 1500)):
            stem = f"{name}_{idx}"
            size = (720, 1280) if idx % 2 else (1280, 720)
            kp = simulate(name, [0, 30, 5, 35], arm=idx % 2, size=size, half_ms=half)
            for i in range(4):
                error = rule if i in (1, 3) else ""
                rows.append(
                    f"{stem}.mp4,{name},{i * 2 * half},{(i + 1) * 2 * half},{error}"
                )
            run(kp, stem)

            # Negative controls: no pose, motionless, truncated, missing hips or wrists.
            if idx == 0:
                frames = [replace(f, landmarks=None) for f in kp.frames]
            elif idx == 1:
                frames = [
                    replace(f, landmarks=kp.frames[0].landmarks) for f in kp.frames
                ]
            elif idx == 2:
                frames = kp.frames[:10]
            else:
                frames = kp.frames
                for f in frames:
                    for joint in (23, 24) if idx == 3 else (15, 16):
                        f.landmarks[joint] = replace(f.landmarks[joint], visibility=0)
            control = stem + "_control"
            rows.append(f"{control}.mp4,unknown,0,0,?")
            report = run(
                replace(kp, frames=frames, duration_ms=frames[-1].t_ms), control
            )
            assert "feedback" not in report and not report["reps"]

    csv_path = tmp_path / "labels.csv"
    csv_path.write_text("\n".join(rows) + "\n", encoding="utf-8")
    counts, metrics = evaluate(read_labels(csv_path, rules), tmp_path, rules)
    print(summary(counts, metrics))
    assert counts["unknown"]["correct"] == 10
    for exercise, rule in rules.items():
        assert counts[exercise]["aligned"] == 5
        m = metrics[rule]
        assert m["assessed"] == 20
        assert m["tp"] == m["support"] == 10
        assert m["fp"] == 0
