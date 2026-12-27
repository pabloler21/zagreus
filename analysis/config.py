"""Load and validate an exercise's rule file from rules/."""

import math
from dataclasses import dataclass
from pathlib import Path

import yaml

RULES_DIR = Path("rules")

_CHOICES = {
    ("", "view"): {"side", "front"},
    ("rep_signal", "angle"): {"elbow"},
    ("rep_signal", "side"): {"nearest", "both_mean"},
    ("rep_signal", "rep_starts_at"): {"max", "min"},
}


@dataclass(frozen=True)
class ExerciseConfig:
    exercise: str
    view: str
    angle: str
    side: str
    rep_starts_at: str
    min_visibility: float
    max_gap_ms: int
    smooth_window_ms: int
    min_amplitude_deg: float
    min_rep_ms: int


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

    return ExerciseConfig(
        exercise=get("", "exercise"),
        view=get("", "view"),
        angle=get("rep_signal", "angle"),
        side=get("rep_signal", "side"),
        rep_starts_at=get("rep_signal", "rep_starts_at"),
        min_visibility=float(number("signal", "min_visibility", upper=1)),
        max_gap_ms=int(number("signal", "max_gap_ms", integer=True)),
        smooth_window_ms=int(number("signal", "smooth_window_ms", integer=True)),
        min_amplitude_deg=float(number("reps", "min_amplitude_deg")),
        min_rep_ms=int(number("reps", "min_rep_ms", integer=True)),
    )
