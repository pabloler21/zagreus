import json

import cv2

from analysis.__main__ import main
from analysis.config import load_exercise
from analysis.pose import Frame, Keypoints, read_frames, save_keypoints
from analysis.report import analyze, build_report
from tests.analysis.helpers import keypoints_from_angles, make_video, wave


def test_report_from_synthetic_keypoints():
    cfg = load_exercise("curl_side")
    kp = keypoints_from_angles(wave(3))
    side, reps = analyze(kp, cfg)
    report = build_report(kp, cfg, side, reps, 1234)
    assert side == "left"
    assert len(report["reps"]) == 3
    assert set(report) == {
        "schema",
        "video",
        "exercise",
        "duration_ms",
        "processing_ms",
        "side",
        "reps",
    }
    assert set(report["reps"][0]) == {
        "n",
        "start_ms",
        "turn_ms",
        "end_ms",
        "angle_min_deg",
        "angle_max_deg",
    }
    assert report["schema"] == 1
    assert report["processing_ms"] == 1234


def test_no_person_gives_an_empty_report():
    kp = Keypoints(
        "v.mp4", 320, 180, 2000, [Frame(t, None) for t in range(0, 2000, 67)]
    )
    _side, reps = analyze(kp, load_exercise("curl_side"))
    assert reps == []


def test_cli_writes_the_report_from_saved_keypoints(tmp_path, capsys):
    save_keypoints(keypoints_from_angles(wave(2)), tmp_path / "k.json")
    code = main(
        [
            "clip.mp4",
            "--exercise",
            "curl_side",
            "--keypoints",
            str(tmp_path / "k.json"),
            "--out",
            str(tmp_path),
        ]
    )
    assert code == 0
    report = json.loads((tmp_path / "clip.report.json").read_text(encoding="utf-8"))
    assert len(report["reps"]) == 2
    assert "2 reps" in capsys.readouterr().out


def test_cli_video_out_writes_annotated_video(tmp_path):
    video = make_video(tmp_path / "clip.mp4", seconds=2, size=(100, 100))
    save_keypoints(keypoints_from_angles(wave(2)), tmp_path / "k.json")
    video_out = tmp_path / "nested" / "annotated.mp4"

    code = main(
        [
            str(video),
            "--exercise",
            "curl_side",
            "--keypoints",
            str(tmp_path / "k.json"),
            "--out",
            str(tmp_path / "reports"),
            "--video-out",
            str(video_out),
        ]
    )

    assert code == 0
    cap = cv2.VideoCapture(str(video_out))
    try:
        assert (
            int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)),
            int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT)),
        ) == (100, 100)
        count = 0
        while True:
            ok, _ = cap.read()
            if not ok:
                break
            count += 1
    finally:
        cap.release()
    assert count == len(list(read_frames(video))) > 0
    report = json.loads(
        (tmp_path / "reports" / "clip.report.json").read_text(encoding="utf-8")
    )
    assert len(report["reps"]) == 2


def test_cli_reports_errors_in_one_line(tmp_path, capsys):
    code = main(
        [str(tmp_path / "nope.mp4"), "--exercise", "curl_side", "--out", str(tmp_path)]
    )
    assert code == 1
    err = capsys.readouterr().err
    assert "nope.mp4" in err and "Traceback" not in err


def test_cli_out_pointing_to_a_file_fails_cleanly(tmp_path, capsys):
    save_keypoints(keypoints_from_angles(wave(2)), tmp_path / "k.json")
    out_file = tmp_path / "already-a-file"
    out_file.write_text("occupied", encoding="utf-8")

    code = main(
        [
            "clip.mp4",
            "--exercise",
            "curl_side",
            "--keypoints",
            str(tmp_path / "k.json"),
            "--out",
            str(out_file),
        ]
    )

    assert code == 1
    captured = capsys.readouterr()
    assert len(captured.err.strip().splitlines()) == 1
    assert "Traceback" not in captured.err
    assert captured.out == ""
