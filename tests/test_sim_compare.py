import json
from pathlib import Path

import pytest

from analysis.config import EXERCISES
from analysis.keypoints import Frame, Keypoints
from eval.sim import __main__ as cli
from eval.sim import compare, poses


def reading(status="recognized", reps=((20.0, []),), seen=1.0):
    return {
        "status": status,
        "side": "right",
        "count": len(reps),
        "reps": [{"faults": {"deep": v}, "flags": f} for v, f in reps],
        "seen": seen,
    }


def nobody():
    return Keypoints("x.mp4", 1280, 720, 1000, [Frame(0, None), Frame(67, None)])


@pytest.mark.parametrize("exercise", EXERCISES)
def test_label_read_back(exercise):
    for case in poses.cases(exercise):
        if case == "angled":
            continue
        kp, label = poses.source(exercise, case)
        expected = compare.expected_reading(label)
        read = compare.read_clip(kp, exercise)
        assert [r["flags"] for r in read["reps"]] == [
            r["flags"] for r in expected["reps"]
        ], case
        assert compare.agrees(exercise, expected, read), case


@pytest.mark.parametrize(
    "video, cause",
    [
        (reading(), None),
        (reading("no_pose", ()), "not_detected"),
        (reading("unknown", (), seen=0.2), "not_detected"),
        (reading("unsupported_view", ()), "view_rejected"),
        (reading(reps=((20.0, []), (20.0, []))), "count"),
        (reading(reps=((20.0, []), (20.0, [])), seen=0.5), "not_detected"),
        (reading(reps=((None, []),)), "not_assessed"),
        (reading(reps=((None, []),), seen=0.5), "not_detected"),
        (reading(reps=((40.0, ["deep"]),)), "measure_error"),
    ],
)
def test_cause(video, cause):
    assert compare.cause(reading(), reading(), video) == cause


def row(case, video, exercise="curl_side", sex="f"):
    return compare.compare_clip(
        poses.clip_name(exercise, case, sex),
        poses.source(exercise, case)[1],
        poses.source(exercise, case)[0],
        video,
    )


def test_empty_video_is_a_miss():
    missed = row("correct", nobody())
    assert (missed["video_ok"], missed["cause"]) == (False, "not_detected")
    good = row("correct", poses.source("curl_side", "correct")[0], sex="m")
    assert (good["truth_ok"], good["video_ok"], good["cause"]) == (True, True, None)
    summary = compare.summarize([missed, good])
    assert (summary["clips"], summary["ok"]) == (2, 1)
    assert summary["causes"] == {"not_detected": 1}
    assert summary["other_count"] == [missed["clip"]]
    assert all(f["unpaired"] == 3 for f in summary["faults"]["curl_side"].values())


def test_angled_is_reported_apart():
    angled = row("angled", nobody())
    assert angled["video_ok"] is None and angled["cause"] is None
    summary = compare.summarize([angled])
    assert (summary["clips"], summary["ok"], summary["faults"]) == (0, 0, {})
    assert summary["angled"] == [angled["clip"]]
    text = compare.report_text({"clips": [angled], "missing": []}, "Notas mías")
    assert angled["clip"] in text and "Notas mías" in text


def test_faults_are_counted_per_rep():
    fault = poses.cases("curl_side")[1]
    caught = row(fault, poses.source("curl_side", fault)[0])
    missed = row(fault, poses.source("curl_side", "correct")[0], sex="m")
    counts = compare.summarize([caught, missed])["faults"]["curl_side"][fault]
    assert (counts["hits"], counts["misses"], counts["false_alarms"]) == (3, 3, 0)
    text = compare.report_text({"clips": [caught, missed], "missing": ["x"]}, None)
    assert missed["clip"] in text and "measure_error" in text


def rendered(out: Path, clip: str, fingerprint: str, suffix=".mp4"):
    for path, text in (
        (out / "videos" / f"{clip}{suffix}", "video"),
        (out / "videos" / f"{clip}.sha", fingerprint),
        (out / "truth" / f"{clip}.json", "{}"),
    ):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")


def case_file(out: Path, clip: str, content: str = "{}") -> Path:
    path = out / "cases" / f"{clip}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    return path


def test_half_rendered_clip_is_not_done(tmp_path):
    fingerprint = cli.fingerprint(case_file(tmp_path, "a"))
    rendered(tmp_path, "a", fingerprint, suffix=".part.mp4")
    assert not cli.is_done(tmp_path, "a")


def test_changed_case_is_rendered_again(tmp_path):
    rendered(tmp_path, "a", cli.fingerprint(case_file(tmp_path, "a")))
    assert cli.is_done(tmp_path, "a")
    case_file(tmp_path, "a", json.dumps({"yaw_deg": 15}))
    assert not cli.is_done(tmp_path, "a")


def test_one_failed_clip_does_not_stop_the_batch(tmp_path, monkeypatch):
    class Blender:
        """Renders its cases in order and dies on "b"."""

        def __init__(self, command, **_):
            self.code = 0
            for case in command[command.index("--") + 1 : command.index("--out")]:
                name = Path(case).stem
                if name == "b":
                    self.code = 1
                    break
                rendered(tmp_path, name, "stale")

        def poll(self):
            return self.code

    for name in "abc":
        case_file(tmp_path, name)
    monkeypatch.setenv("ZAGREUS_BLENDER", __file__)
    monkeypatch.setattr(cli.subprocess, "Popen", Blender)
    assert cli.render_pending(tmp_path, ["a", "b", "c"]) == ["b"]
    assert cli.is_done(tmp_path, "a") and cli.is_done(tmp_path, "c")


@pytest.mark.parametrize("value", [None, "nowhere/blender.exe"])
def test_missing_blender_says_what_to_set(monkeypatch, value):
    if value:
        monkeypatch.setenv("ZAGREUS_BLENDER", value)
    else:
        monkeypatch.delenv("ZAGREUS_BLENDER", raising=False)
    with pytest.raises(cli.SimError, match="ZAGREUS_BLENDER"):
        cli.blender()
