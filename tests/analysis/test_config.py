from pathlib import Path

import pytest

from analysis.config import RULES_DIR, load_exercise

CURL_YAML = (RULES_DIR / "curl_side.yaml").read_text(encoding="utf-8")


def write(dir: Path, name: str, text: str) -> None:
    (dir / f"{name}.yaml").write_text(text, encoding="utf-8")


@pytest.mark.parametrize("name", ["curl_side", "shoulder_press_front"])
def test_every_exercise_yaml_loads(name):
    cfg = load_exercise(name)
    assert cfg.exercise == name


def test_curl_values():
    cfg = load_exercise("curl_side")
    assert (cfg.side, cfg.rep_starts_at, cfg.min_amplitude_deg, cfg.max_gap_ms) == (
        "nearest",
        "max",
        40,
        300,
    )


def test_missing_key_names_file_and_key(tmp_path):
    write(tmp_path, "bad", CURL_YAML.replace("  min_rep_ms: 600", ""))
    with pytest.raises(ValueError, match=r"bad\.yaml.*min_rep_ms"):
        load_exercise("bad", tmp_path)


def test_invalid_choice_is_rejected(tmp_path):
    write(tmp_path, "bad", CURL_YAML.replace("side: nearest", "side: farthest"))
    with pytest.raises(ValueError, match="side"):
        load_exercise("bad", tmp_path)


def test_out_of_range_number_is_rejected(tmp_path):
    write(
        tmp_path, "bad", CURL_YAML.replace("min_visibility: 0.5", "min_visibility: 1.5")
    )
    with pytest.raises(ValueError, match="min_visibility"):
        load_exercise("bad", tmp_path)


def test_unknown_exercise(tmp_path):
    with pytest.raises(FileNotFoundError, match="nope"):
        load_exercise("nope", tmp_path)
