"""Load and validate an exercise's rule file from rules/."""

import math
from dataclasses import dataclass
from pathlib import Path

import yaml

RULES_DIR = Path("rules")

_CHOICES = {
    ("", "view"): {"side", "front"},
    ("rep_signal", "angle"): {"elbow", "knee"},
    ("rep_signal", "side"): {"nearest", "both_mean"},
    ("rep_signal", "rep_starts_at"): {"max", "min"},
}


@dataclass(frozen=True)
class Experiment:
    id: str
    threshold_deg: float
    penalty_per_deg: float
    max_penalty: float
    cue: str


@dataclass(frozen=True)
class ExerciseConfig:
    exercise: str
    view: str
    angle: str
    side: str
    rep_starts_at: str
    min_visibility: float
    max_gap_ms: int
    max_speed_deg_s: float
    smooth_window_ms: int
    min_amplitude_deg: float
    min_rep_ms: int
    recognition: dict[str, float]
    experiment: Experiment


_PROFILES = {
    "bench_side": (
        "side",
        "nearest",
        "max",
        "bench_return_drift",
        (
            "max_torso_tilt_ratio",
            "max_shoulder_width_ratio",
            "max_shoulder_travel_ratio",
            "max_torso_change_ratio",
            "min_wrist_drop_ratio",
            "min_top_angle_deg",
        ),
    ),
    "squat_side": (
        "side",
        "nearest",
        "max",
        "short_squat",
        ("max_shoulder_width_ratio", "min_hip_drop_ratio", "max_ankle_travel_ratio"),
    ),
    "curl_side": (
        "side",
        "nearest",
        "max",
        "upper_arm_drift",
        (
            "max_shoulder_width_ratio",
            "min_wrist_drop_ratio",
            "max_wrist_offset_ratio",
            "min_elbow_drop_ratio",
        ),
    ),
    "shoulder_press_front": (
        "front",
        "both_mean",
        "min",
        "uneven_extension",
        (
            "min_shoulder_width_ratio",
            "min_wrist_rise_ratio",
            "min_elbow_rise_ratio",
            "min_elbow_span_ratio",
        ),
    ),
}


EXERCISES = tuple(_PROFILES)


def load_exercise(name: str, rules_dir: Path = RULES_DIR) -> ExerciseConfig:
    path = rules_dir / f"{name}.yaml"
    if not path.exists():
        raise FileNotFoundError(f"no hay reglas para el ejercicio {name!r} en {path}")
    try:
        data = yaml.safe_load(path.read_text(encoding="utf-8"))
    except yaml.YAMLError as e:
        msg = " ".join(str(e).split())
        raise ValueError(f"{path.name}: YAML inválido ({msg})") from e
    if not isinstance(data, dict):
        raise ValueError(  # noqa: TRY004  # ValueError is what the CLI catches
            f"{path.name}: el YAML tiene que ser un mapeo"
        )

    def get(section: str, key: str):
        node = data.get(section) if section else data
        if not isinstance(node, dict) or key not in node:
            raise ValueError(
                f"{path.name}: falta {section + '.' if section else ''}{key}"
            )
        value = node[key]
        allowed = _CHOICES.get((section, key))
        if allowed is not None and (not isinstance(value, str) or value not in allowed):
            raise ValueError(
                f"{path.name}: {key} debe ser uno de {sorted(allowed)}, no {value!r}"
            )
        if key == "exercise" and (not isinstance(value, str) or not value.strip()):
            raise ValueError(f"{path.name}: exercise tiene que ser un texto no vacío")
        return value

    def number(
        section: str, key: str, upper: float | None = None, *, integer: bool = False
    ) -> float:
        value = get(section, key)
        if (
            isinstance(value, bool)
            or not isinstance(value, int | float)
            or not math.isfinite(value)
            or value <= 0
        ):
            raise ValueError(f"{path.name}: {key} tiene que ser un número mayor que 0")
        if integer and not (isinstance(value, int) or value.is_integer()):
            raise ValueError(f"{path.name}: {key} tiene que ser un número entero")
        if upper is not None and value > upper:
            raise ValueError(f"{path.name}: {key} tiene que ser como máximo {upper}")
        return value

    exercise = get("", "exercise")
    if exercise not in _PROFILES:
        raise ValueError(f"{path.name}: exercise desconocido")
    view, side, start, rule, ratios = _PROFILES[exercise]
    for section, key, expected in (
        ("", "view", view),
        ("rep_signal", "angle", "knee" if exercise == "squat_side" else "elbow"),
        ("rep_signal", "side", side),
        ("rep_signal", "rep_starts_at", start),
        ("experiment", "id", rule),
    ):
        if get(section, key) != expected:
            raise ValueError(f"{path.name}: {key} debe ser {expected}")
    cue = get("experiment", "cue")
    if not isinstance(cue, str) or not cue.strip():
        raise ValueError(f"{path.name}: cue debe ser un texto no vacío")
    return ExerciseConfig(
        exercise=exercise,
        view=view,
        angle=get("rep_signal", "angle"),
        side=get("rep_signal", "side"),
        rep_starts_at=get("rep_signal", "rep_starts_at"),
        min_visibility=float(number("signal", "min_visibility", upper=1)),
        max_gap_ms=int(number("signal", "max_gap_ms", integer=True)),
        max_speed_deg_s=number("signal", "max_speed_deg_s"),
        smooth_window_ms=int(number("signal", "smooth_window_ms", integer=True)),
        min_amplitude_deg=float(number("reps", "min_amplitude_deg", upper=180)),
        min_rep_ms=int(number("reps", "min_rep_ms", integer=True)),
        recognition={
            key: number(
                "recognition",
                key,
                upper=180
                if key.endswith("_deg")
                else 1
                if exercise == "bench_side"
                else None,
            )
            for key in ratios
        },
        experiment=Experiment(
            rule,
            number("experiment", "threshold_deg", upper=180),
            number("experiment", "penalty_per_deg"),
            number("experiment", "max_penalty", upper=10),
            cue,
        ),
    )
