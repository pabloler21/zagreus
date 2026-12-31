"""Static packaging checks for platforms that require separate native toolchains."""

import json
import plistlib
import struct
from pathlib import Path

import yaml

IOS = Path("app/ios/Runner")
ANDROID = Path("app/android/app/src/main/kotlin/dev/pablolerner/zagreus")


def read(path):
    return path.read_text(encoding="utf-8")


def test_mobile_channels():
    delegate = read(IOS / "AppDelegate.swift")
    activity = read(ANDROID / "MainActivity.kt")
    video = read(IOS / "Video.swift")
    for channel, client, bridge, methods in [
        ("frames", "offline", "Frames", ["open", "frame", "close"]),
        (
            "replay",
            "replay",
            "Replay",
            ["open", "play", "pause", "seek", "position", "close"],
        ),
    ]:
        dart = read(Path(f"app/lib/{client}.dart"))
        for source in (dart, activity, delegate):
            assert "zagreus/" + channel in source
        for method in methods:
            assert f"'{method}'" in dart
            assert f'"{method}"' in video and f'"{method}"' in read(
                ANDROID / f"{bridge}.kt"
            )
    assert "zagreus/player" in delegate and "zagreus/player" in read(
        Path("app/lib/replay.dart")
    )
    assert "appliesPreferredTrackTransform = true" in video


def test_ios_package():
    info = plistlib.loads((IOS / "Info.plist").read_bytes())
    assert info["NSCameraUsageDescription"] and info["NSMicrophoneUsageDescription"]
    assert plistlib.loads((IOS / "Runner.entitlements").read_bytes())[
        "keychain-access-groups"
    ]
    project = read(IOS.parent / "Runner.xcodeproj/project.pbxproj")
    assert project.count("Video.swift in Sources") == 2
    assert project.count("CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;") == 3
    icons = IOS / "Assets.xcassets/AppIcon.appiconset"
    for item in json.loads(read(icons / "Contents.json"))["images"]:
        expected = int(float(item["size"].split("x")[0]) * int(item["scale"][0]))
        assert struct.unpack(">II", (icons / item["filename"]).read_bytes()[16:24]) == (
            expected,
            expected,
        )
    workflow = yaml.safe_load(read(Path("codemagic.yaml")))["workflows"][
        "ios-rehearsal"
    ]
    assert "publishing" not in workflow and "triggering" not in workflow
    assert "--no-codesign" in workflow["scripts"][-1]["script"]
    from analysis.pose import MODEL_URL

    checksum = json.loads(read(Path("eval/golden/labels.json")))[
        "reference_model_sha256"
    ]
    assert checksum in workflow["scripts"][0]["script"]
    for path in ("README.md", "codemagic.yaml", ".github/workflows/regression.yml"):
        assert MODEL_URL in read(Path(path))


def test_regression_prepares_the_verified_model_for_both_jobs():
    from analysis.pose import MODEL_URL

    workflow = yaml.safe_load(read(Path(".github/workflows/regression.yml")))
    for job, command in [("python", "uv run pytest"), ("app", "flutter test")]:
        commands = "\n".join(s.get("run", "") for s in workflow["jobs"][job]["steps"])
        assert commands.index(MODEL_URL) < commands.index("analysis.prepare_app")
        assert commands.index("analysis.prepare_app") < commands.index(command)
