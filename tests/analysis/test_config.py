from pathlib import Path

import pytest
import yaml

from analysis.__main__ import main
from analysis.config import EXERCISES, RULES_DIR, load_coaching, load_exercise

CURL_YAML = (RULES_DIR / "curl_side.yaml").read_text(encoding="utf-8")


def write(dir: Path, name: str, text: str) -> None:
    (dir / f"{name}.yaml").write_text(text, encoding="utf-8")


@pytest.mark.parametrize("name", EXERCISES)
def test_every_exercise_yaml_loads(name):
    cfg = load_exercise(name)
    assert cfg.exercise == name


@pytest.mark.parametrize(
    ("key", "invalid"),
    [
        ("max_torso_tilt_ratio", "1.1"),
        ("min_top_angle_deg", "181"),
        ("max_shoulder_travel_ratio", "0"),
        ("max_torso_change_ratio", ".nan"),
        ("min_wrist_drop_ratio", ".inf"),
        ("max_shoulder_width_ratio", "-1"),
        ("id", "uneven_extension"),
        ("rep_starts_at", "min"),
        ("min_amplitude_deg", "181"),
    ],
)
def test_bench_contract(tmp_path, key, invalid):
    text = (RULES_DIR / "bench_side.yaml").read_text(encoding="utf-8")
    prefix, _, rest = text.partition(f"  {key}: ")
    write(
        tmp_path,
        "bench_side",
        f"{prefix}  {key}: {invalid}\n{rest.partition(chr(10))[2]}",
    )
    with pytest.raises(ValueError, match=key):
        load_exercise("bench_side", tmp_path)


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


@pytest.mark.parametrize(
    ("old", "new", "match"),
    [
        ("max_gap_ms: 300", "max_gap_ms: .inf", "max_gap_ms"),
        ("min_visibility: 0.5", "min_visibility: .nan", "min_visibility"),
        ("exercise: curl_side", "exercise: 123", "exercise"),
        ("max_gap_ms: 300", "max_gap_ms: 300.5", "max_gap_ms"),
        ("side: nearest", "side: [nearest]", "side"),
    ],
)
def test_invalid_yaml_values_are_rejected(tmp_path, old, new, match):
    write(tmp_path, "bad", CURL_YAML.replace(old, new))
    with pytest.raises(ValueError, match=match):
        load_exercise("bad", tmp_path)


@pytest.mark.parametrize("text", ["not: [closed", "- just\n- a\n- list\n"])
def test_malformed_yaml_is_rejected_with_value_error(tmp_path, text):
    write(tmp_path, "bad", text)
    with pytest.raises(ValueError, match=r"bad\.yaml"):
        load_exercise("bad", tmp_path)


def test_cli_reports_broken_yaml_in_one_line(tmp_path, monkeypatch, capsys):
    write(tmp_path, "bad", "rep_signal: [unclosed\n")
    monkeypatch.setattr(
        "analysis.__main__.load_exercise", lambda name: load_exercise(name, tmp_path)
    )

    code = main(["fake.mp4", "--exercise", "bad"])

    assert code == 1
    captured = capsys.readouterr()
    assert len(captured.err.strip().splitlines()) == 1
    assert "bad.yaml" in captured.err and "Traceback" not in captured.err


def test_coaching_contract(tmp_path):
    source = yaml.safe_load((RULES_DIR / "coaching.yaml").read_text(encoding="utf-8"))
    rules = load_coaching()
    assert vars(rules) == source
    assert rules.first_phase.keys() == set(EXERCISES)

    def rejects(data):
        write(tmp_path, "coaching", yaml.safe_dump(data))
        with pytest.raises(ValueError, match=r"coaching\.yaml"):
            load_coaching(tmp_path)

    for key in source:
        rejects({k: v for k, v in source.items() if k != key})
        if key != "first_phase":
            for bad in (0, -1, float("nan"), float("inf"), True, "1", None):
                rejects(source | {key: bad})
        if key.endswith(("_ratio", "_share")):
            rejects(source | {key: 1.1})
        elif isinstance(source[key], int) and not key.endswith("_deg"):
            rejects(source | {key: source[key] + 0.5})
    rejects(source | {"min_reps_for_trend": 2})
    rejects(source | {"unknown": 1})
    phases = source["first_phase"]
    rejects(source | {"first_phase": {k: phases[k] for k in list(phases)[1:]}})
    rejects(source | {"first_phase": phases | {"row_side": "lifting"}})
    rejects(source | {"first_phase": phases | {"curl_side": "up"}})
    rejects(source | {"first_phase": None})
