import re
from pathlib import Path

import pytest
import yaml

from analysis.__main__ import main
from analysis.config import EXERCISES, RULES_DIR, load_coaching, load_exercise

CURL_YAML = (RULES_DIR / "curl_side.yaml").read_text(encoding="utf-8")


def write(dir: Path, name: str, text: str) -> None:
    (dir / f"{name}.yaml").write_text(text, encoding="utf-8")


def rejects(tmp_path, data, match):
    write(tmp_path, "bad", yaml.safe_dump(data, allow_unicode=True))
    with pytest.raises(ValueError, match=match):
        load_exercise("bad", tmp_path)


@pytest.mark.parametrize("name", EXERCISES)
def test_every_exercise_yaml_loads(name):
    cfg = load_exercise(name)
    assert cfg.exercise == name
    first, *others = cfg.faults
    assert first.score and first.noun and first.grows is None
    assert all(f.grows and f.score is None and f.noun is None for f in others)
    # Older side patterns read the limit from this fault.
    gaps = [f for f in cfg.faults if f.measure == "side_gap"]
    assert len(gaps) == (cfg.side == "both_mean")
    # Read before recording: what is measured, never a promise about technique.
    assert len({f.tip for f in cfg.faults}) == 3
    assert not re.search(
        r"correct|perfect|lesi|dolor|salud|segur|médic",
        " ".join(f.tip for f in cfg.faults),
    )


def test_scored_ids_are_unique():
    """eval/ reports precision and recall by this id, whatever the exercise."""
    assert len({load_exercise(n).faults[0].id for n in EXERCISES}) == len(EXERCISES)


def test_the_sixteen_exercises_are_the_catalog():
    catalog = yaml.safe_load(
        Path("app/assets/catalog.yaml").read_text(encoding="utf-8")
    )
    assert set(EXERCISES) == {e for g in catalog["groups"].values() for e in g}
    assert {p.stem for p in RULES_DIR.glob("*.yaml")} == {
        *EXERCISES,
        "coaching",
        "strength",
    }


@pytest.mark.parametrize(
    ("index", "change", "match"),
    [
        (1, {"measure": "spine"}, "measure"),
        (1, {"at": "middle"}, "at debe"),
        (1, {"at": "rep"}, "at debe"),
        (1, {"measure": "lifting_ms"}, "at debe"),
        (1, {"measure": "hip_height", "at": "turn"}, "at debe"),
        (1, {"flag": "near"}, "flag"),
        (1, {"limit": float("nan")}, "limit"),
        (1, {"limit": 181}, "limit"),
        (1, {"limit": [75, 110]}, "limit"),
        (1, {"flag": "outside"}, "limit"),
        (1, {"flag": "outside", "limit": [110, 75]}, "limit"),
        (1, {"flag": "outside", "limit": [75, 75]}, "limit"),
        (1, {"flag": "outside", "limit": [75, float("inf")]}, "limit"),
        (1, {"title": " "}, "title"),
        (1, {"cue": None}, "cue"),
        (1, {"tip": None}, "tip"),
        (1, {"tip": "a" * 61}, "tip"),
        (1, {"id": "upper_arm_drift"}, "id repetido"),
        (1, {"score": {"penalty_per_deg": 1, "max_penalty": 4}}, "score"),
        (1, {"noun": "el torso"}, "noun"),
        (1, {"grows": 0}, "grows"),
        (1, {"extra": 1}, "extra"),
        (1, {"twin": "side_shorter"}, "twin"),
        (0, {"grows": 8}, "grows"),
        (0, {"noun": ""}, "noun"),
        (0, {"flag": "outside", "limit": [10, 20]}, "limit"),
        (0, {"measure": "lifting_ms", "at": "rep"}, "limit"),
        (0, {"score": {"penalty_per_deg": 0.1}}, "max_penalty"),
        (0, {"score": {"penalty_per_deg": 0.1, "max_penalty": 11}}, "max_penalty"),
    ],
)
def test_invalid_faults_are_rejected(tmp_path, index, change, match):
    data = yaml.safe_load(CURL_YAML)
    data["faults"][index] |= change
    rejects(tmp_path, data, match)


def test_exactly_three_complete_faults(tmp_path):
    for index, key in (
        (0, "score"),
        (0, "noun"),
        (1, "grows"),
        (2, "phrase"),
        (2, "tip"),
    ):
        data = yaml.safe_load(CURL_YAML)
        del data["faults"][index][key]
        rejects(tmp_path, data, key)
    data = yaml.safe_load(CURL_YAML)
    rejects(tmp_path, data | {"faults": data["faults"][:2]}, "tres")
    extra = data["faults"][1] | {"id": "another"}
    rejects(tmp_path, data | {"faults": [*data["faults"], extra]}, "tres")
    rejects(tmp_path, data | {"faults": None}, "tres")


@pytest.mark.parametrize(
    ("name", "change", "match"),
    [
        ("curl_side", {"family": "swim"}, "family"),
        ("curl_side", {"trunk_deg": [0, 10]}, "trunk_deg"),
        ("bench_side", {"max_torso_tilt_ratio": 1.1}, "max_torso_tilt_ratio"),
        ("bench_side", {"min_top_angle_deg": 181}, "min_top_angle_deg"),
        ("bench_side", {"max_shoulder_travel_ratio": 0}, "max_shoulder_travel_ratio"),
        ("bench_side", {"max_torso_change_ratio": float("nan")}, "max_torso_change"),
        ("bench_side", {"min_wrist_drop_ratio": float("inf")}, "min_wrist_drop"),
        ("bench_side", {"max_shoulder_width_ratio": -1}, "max_shoulder_width"),
        ("row", {"trunk_deg": [90, 20]}, "trunk_deg"),
        ("row", {"trunk_deg": 20}, "trunk_deg"),
        ("row", {"wrists": "beside"}, "wrists"),
        ("row", {"joint_deg": {"wrist": {"rest": [0, 10]}}}, "wrist"),
        ("row", {"joint_deg": {"hip": {"end": [0, 10]}}}, "end"),
        ("row", {"joint_deg": {"hip": {"rest": [10, 0]}}}, "rest"),
    ],
)
def test_invalid_recognition_is_rejected(tmp_path, name, change, match):
    data = yaml.safe_load((RULES_DIR / f"{name}.yaml").read_text(encoding="utf-8"))
    data["recognition"] |= change
    rejects(tmp_path, data, match)


def test_posture_always_checks_the_view(tmp_path):
    data = yaml.safe_load((RULES_DIR / "row.yaml").read_text(encoding="utf-8"))
    del data["recognition"]["max_shoulder_width_ratio"]
    rejects(tmp_path, data, "shoulder_width_ratio")


def test_invalid_card_sections_are_rejected(tmp_path):
    source = yaml.safe_load(CURL_YAML)
    rejects(tmp_path, source | {"extra": 1}, "extra")
    rejects(tmp_path, source | {"view": "back"}, "view")
    rejects(tmp_path, source | {"first_phase": "up"}, "first_phase")
    rejects(tmp_path, source | {"phases": {"lifting": "Subida"}}, "lowering")
    rejects(tmp_path, source | {"reps": source["reps"] | {"min_sets": 1}}, "min_sets")
    for key in source:
        rejects(tmp_path, {k: v for k, v in source.items() if k != key}, key)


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

    def rejects(data):
        write(tmp_path, "coaching", yaml.safe_dump(data))
        with pytest.raises(ValueError, match=r"coaching\.yaml"):
            load_coaching(tmp_path)

    for key in source:
        rejects({k: v for k, v in source.items() if k != key})
        for bad in (0, -1, float("nan"), float("inf"), True, "1", None):
            rejects(source | {key: bad})
        if key.endswith(("_ratio", "_share")):
            rejects(source | {key: 1.1})
        elif isinstance(source[key], int) and not key.endswith("_deg"):
            rejects(source | {key: source[key] + 0.5})
    rejects(source | {"min_reps_for_trend": 2})
    rejects(source | {"unknown": 1})
