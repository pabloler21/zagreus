"""Build ignored application assets from the canonical sources."""

import hashlib
import json
import shutil
from pathlib import Path

from analysis.config import EXERCISES, load_coaching, load_exercise
from analysis.pose import MODEL_PATH, save_keypoints
from tests.catalog_cases import build


def prepare():
    directory = Path("app/assets/local")
    directory.mkdir(exist_ok=True)
    fixtures = Path("eval/golden")
    labels = json.loads((fixtures / "labels.json").read_text())
    if (
        hashlib.sha256(MODEL_PATH.read_bytes()).hexdigest()
        != labels["reference_model_sha256"]
    ):
        raise ValueError("Unexpected MediaPipe model checksum")
    shutil.copyfile(MODEL_PATH, directory / "pose.task")
    for name in EXERCISES:
        load_exercise(name)
        shutil.copyfile(Path("rules") / (name + ".yaml"), directory / (name + ".yaml"))
        # The example movement is a simulated set without faults.
        moves, _ = build(f"cat_{name}_correct")
        save_keypoints(moves, directory / f"move_{name}.json")
    shutil.copyfile("rules/strength.yaml", directory / "strength.yaml")
    for emblem in Path("web/src/ranks").glob("*.svg"):
        shutil.copyfile(emblem, directory / f"rank_{emblem.name}")
    load_coaching()
    shutil.copyfile(Path("rules/coaching.yaml"), directory / "coaching.yaml")
    for name in (
        "curl_side0",
        "shoulder_press_front0",
        "squat_left",
        "bench_side_demo",
        "empty",
        *("coach_" + exercise for exercise in EXERCISES),
    ):
        shutil.copyfile(fixtures / (name + ".json"), directory / (name + ".json"))


if __name__ == "__main__":
    prepare()
