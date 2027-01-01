"""Load and validate an exercise's rule file from rules/."""

import math
from dataclasses import dataclass, fields
from pathlib import Path

import yaml

RULES_DIR = Path("rules")

# Current four first, then the rest in catalog order.
EXERCISES = (
    "curl_side",
    "shoulder_press_front",
    "squat_side",
    "bench_side",
    "incline_press",
    "push_up",
    "pull_up",
    "row",
    "pulldown",
    "deadlift",
    "lunge",
    "hip_thrust",
    "lateral_raise",
    "triceps_pushdown",
    "crunch",
    "leg_raise",
)

PHASES = {"lifting", "lowering"}
JOINTS = {"elbow", "knee", "hip", "armpit"}
# Each measure's unit. Decimals: deg 1, ratio 2, ms 0.
UNITS = {
    **dict.fromkeys(
        (
            "elbow",
            "knee",
            "hip",
            "armpit",
            "front_knee",
            "trunk",
            "lateral",
            "side_gap",
            "hip_sag",
            "hip_pike",
            "wrist_return",
        ),
        "deg",
    ),
    "wrist_leg": "ratio",
    "hip_height": "ratio",
    "lifting_ms": "ms",
}
MOMENTS = {
    "turn",
    "rest_min",
    "rest_max",
    "change",
    "range",
    "first_max",
    "first_rise",
}
# Measured once per rep, so `rep` is their only moment.
_PER_REP = {"wrist_return", "lifting_ms"}
# An older pattern that already tells the same story as the fault.
_TWINS = {
    "side_shorter": ("side_gap", "turn"),
    "torso_moves": ("trunk", "change"),
    "lifting_brief": ("lifting_ms", "rep"),
}

# Required numbers of each recognition family, then the optional ones.
_LYING = (
    "max_torso_tilt_ratio",
    "max_shoulder_width_ratio",
    "max_shoulder_travel_ratio",
    "max_torso_change_ratio",
    "min_wrist_drop_ratio",
    "min_top_angle_deg",
)
_FAMILIES = {
    "curl": (
        (
            "max_shoulder_width_ratio",
            "min_wrist_drop_ratio",
            "max_wrist_offset_ratio",
            "min_elbow_drop_ratio",
        ),
        (),
    ),
    "front_press": (
        (
            "min_shoulder_width_ratio",
            "min_wrist_rise_ratio",
            "min_elbow_rise_ratio",
            "min_elbow_span_ratio",
        ),
        (),
    ),
    "squat": (
        ("max_shoulder_width_ratio", "min_hip_drop_ratio", "max_ankle_travel_ratio"),
        (),
    ),
    "lying_press": (_LYING, ("min_torso_tilt_ratio",)),
    "posture": (
        (),
        (
            "min_shoulder_width_ratio",
            "max_shoulder_width_ratio",
            "max_ankle_travel_ratio",
        ),
    ),
}

Interval = tuple[float, float]


@dataclass(frozen=True)
class Score:
    penalty_per_deg: float
    max_penalty: float


@dataclass(frozen=True)
class Fault:
    """One measured error. Data only: which value, when, and its limit."""

    id: str
    measure: str
    at: str
    flag: str  # above | below | outside
    limit: float | Interval
    title: str
    trend: str  # title when it gets worse, even within the limit
    phrase: str  # goes right before the amount
    cue: str
    tip: str  # the same check, worded to read before recording
    score: Score | None = None  # only the first fault
    noun: str | None = None  # only the first fault
    grows: float | None = None  # only the others
    twin: str | None = None

    @property
    def unit(self) -> str:
        return UNITS[self.measure]


@dataclass(frozen=True)
class ExerciseConfig:
    exercise: str
    view: str
    joint: str
    side: str
    rep_starts_at: str
    first_phase: str
    phases: dict[str, str]
    min_visibility: float
    max_gap_ms: int
    max_speed_deg_s: float
    smooth_window_ms: int
    min_amplitude_deg: float
    min_rep_ms: int
    family: str
    recognition: dict
    faults: tuple[Fault, Fault, Fault]


@dataclass(frozen=True)
class Coaching:
    """Limits for describing a set. They never take part in its score."""

    version: int
    phase_band_ratio: float
    min_reps_for_trend: int
    tempo_change_ratio: float
    min_tempo_change_ms: int
    brief_lowering_ms: int
    brief_lifting_ms: int
    range_change_deg: float
    deviation_change_deg: float
    torso_change_deg: float
    min_side_reps: int
    min_side_share: float
    min_fault_reps: int


def _read(path: Path) -> dict:
    try:
        data = yaml.safe_load(path.read_text(encoding="utf-8"))
    except yaml.YAMLError as e:
        msg = " ".join(str(e).split())
        raise ValueError(f"{path.name}: YAML inválido ({msg})") from e
    if not isinstance(data, dict):
        raise ValueError(  # noqa: TRY004  # ValueError is what the CLI catches
            f"{path.name}: el YAML tiene que ser un mapeo"
        )
    return data


def _is_positive(value) -> bool:
    return (
        isinstance(value, int | float)
        and not isinstance(value, bool)
        and math.isfinite(value)
        and value > 0
    )


def load_coaching(rules_dir: Path = RULES_DIR) -> Coaching:
    path = rules_dir / "coaching.yaml"
    data = _read(path)
    for field in fields(Coaching):
        key = field.name
        if key not in data:
            raise ValueError(f"{path.name}: falta {key}")
        value = data[key]
        if not _is_positive(value):
            raise ValueError(f"{path.name}: {key} tiene que ser un número mayor que 0")
        if field.type is int and not isinstance(value, int):
            raise ValueError(f"{path.name}: {key} tiene que ser un número entero")
        if key.endswith(("_ratio", "_share")) and value > 1:
            raise ValueError(f"{path.name}: {key} tiene que ser como máximo 1")
    # A trend compares the first and last thirds, so it needs three reps.
    if data["min_reps_for_trend"] < 3:
        raise ValueError(f"{path.name}: min_reps_for_trend tiene que ser al menos 3")
    if data.keys() != {f.name for f in fields(Coaching)}:
        raise ValueError(f"{path.name}: hay claves desconocidas")
    return Coaching(**data)


def load_exercise(name: str, rules_dir: Path = RULES_DIR) -> ExerciseConfig:
    path = rules_dir / f"{name}.yaml"
    if not path.exists():
        raise FileNotFoundError(f"no hay reglas para el ejercicio {name!r} en {path}")
    data = _read(path)

    def fail(message: str):
        raise ValueError(f"{path.name}: {message}")

    def section(node, where: str, required, optional=()) -> dict:
        """A mapping with exactly the known keys."""
        if not isinstance(node, dict):
            fail(f"{where} tiene que ser un mapeo")
        for key in required:
            if key not in node:
                fail(f"falta {where}.{key}")
        unknown = [str(k) for k in node if k not in required and k not in optional]
        if unknown:
            fail(f"clave desconocida en {where}: {', '.join(unknown)}")
        return node

    def choice(node: dict, key: str, allowed):
        value = node[key]
        if not isinstance(value, str) or value not in allowed:
            fail(f"{key} debe ser uno de {sorted(allowed)}, no {value!r}")
        return value

    def text(node: dict, key: str) -> str:
        value = node[key]
        if not isinstance(value, str) or not value.strip():
            fail(f"{key} tiene que ser un texto no vacío")
        return value

    def number(
        node: dict, key: str, upper: float | None = None, *, integer: bool = False
    ) -> float:
        value = node[key]
        if not _is_positive(value):
            fail(f"{key} tiene que ser un número mayor que 0")
        if integer and not (isinstance(value, int) or value.is_integer()):
            fail(f"{key} tiene que ser un número entero")
        if upper is not None and value > upper:
            fail(f"{key} tiene que ser como máximo {upper}")
        return value

    def interval(value, key: str) -> Interval:
        if (
            not isinstance(value, list)
            or len(value) != 2
            or not all(v == 0 or _is_positive(v) for v in value)
            or any(isinstance(v, bool) for v in value)
            or value[0] >= value[1]
            or value[1] > 180
        ):
            fail(f"{key} tiene que ser un intervalo creciente entre 0 y 180")
        return value[0], value[1]

    def recognition(node) -> tuple[str, dict]:
        if not isinstance(node, dict) or "family" not in node:
            fail("falta recognition.family")
        family = choice(node, "family", _FAMILIES)
        required, optional = _FAMILIES[family]
        posture = ("trunk_deg", "wrists", "joint_deg") if family == "posture" else ()
        section(node, "recognition", ("family", *required), (*optional, *posture))
        out = {}
        for key in node:
            if key in (*required, *optional):
                out[key] = number(
                    node,
                    key,
                    upper=180
                    if key.endswith("_deg")
                    else 1
                    if family == "lying_press"
                    else None,
                )
        if family != "posture":
            return family, out
        widths = {"min_shoulder_width_ratio", "max_shoulder_width_ratio"}
        if not widths & out.keys():
            fail("recognition necesita el ancho de hombros (shoulder_width_ratio)")
        if "trunk_deg" in node:
            out["trunk_deg"] = interval(node["trunk_deg"], "trunk_deg")
        if "wrists" in node:
            out["wrists"] = choice(node, "wrists", {"above", "below"})
        if "joint_deg" in node:
            joints = section(node["joint_deg"], "joint_deg", (), JOINTS)
            out["joint_deg"] = {
                joint: {
                    when: interval(value, f"joint_deg.{joint}.{when}")
                    for when, value in section(
                        moments, f"joint_deg.{joint}", (), ("rest", "turn")
                    ).items()
                }
                for joint, moments in joints.items()
            }
        return family, out

    def fault(node, first: bool) -> Fault:
        texts = ("id", "title", "trend", "phrase", "cue", "tip")
        section(
            node,
            "faults",
            (*texts, "measure", "at", "flag", "limit")
            + (("score", "noun") if first else ("grows",)),
            ("twin",),
        )
        if len(text(node, "tip")) > 60:
            fail("tip tiene que tener como máximo 60 caracteres")
        measure = choice(node, "measure", UNITS)
        at = choice(
            node,
            "at",
            {"rep"}
            if measure in _PER_REP
            else {"change"}  # a height in the frame means nothing by itself
            if measure == "hip_height"
            else MOMENTS,
        )
        flag = choice(node, "flag", {"above", "below", "outside"})
        unit = UNITS[measure]
        upper = 180 if unit == "deg" else None
        limit = (
            interval(node["limit"], "limit")
            if flag == "outside"
            else number(node, "limit", upper)
        )
        twin = choice(node, "twin", _TWINS) if "twin" in node else None
        if twin and _TWINS[twin] != (measure, at):
            fail(f"twin {twin} no corresponde a {measure}@{at}")
        rest = {}
        if first:
            # The score and `deviation_deg` are defined in degrees past one limit.
            if unit != "deg" or flag == "outside":
                fail("limit del primer fallo tiene que ser un solo valor en grados")
            score = section(node["score"], "score", ("penalty_per_deg", "max_penalty"))
            rest["score"] = Score(
                number(score, "penalty_per_deg"), number(score, "max_penalty", 10)
            )
            rest["noun"] = text(node, "noun")
        else:
            rest["grows"] = number(node, "grows", upper)
        return Fault(
            measure=measure,
            at=at,
            flag=flag,
            limit=limit,
            twin=twin,
            **{key: text(node, key) for key in texts},
            **rest,
        )

    section(
        data,
        "la ficha",
        ("exercise", "view", "rep_signal", "first_phase", "phases")
        + ("signal", "reps", "recognition", "faults"),
    )
    exercise = text(data, "exercise")
    if exercise not in EXERCISES:
        fail("exercise desconocido")
    rep_signal = section(
        data["rep_signal"], "rep_signal", ("joint", "side", "rep_starts_at")
    )
    signal = section(
        data["signal"],
        "signal",
        ("min_visibility", "max_gap_ms", "max_speed_deg_s", "smooth_window_ms"),
    )
    reps = section(data["reps"], "reps", ("min_amplitude_deg", "min_rep_ms"))
    phases = section(data["phases"], "phases", sorted(PHASES))
    family, limits = recognition(data["recognition"])
    faults = data["faults"]
    if not isinstance(faults, list) or len(faults) != 3:
        fail("faults tiene que tener exactamente tres fallos")
    faults = tuple(fault(node, i == 0) for i, node in enumerate(faults))
    if len({f.id for f in faults}) != 3:
        fail("faults tiene un id repetido")
    return ExerciseConfig(
        exercise=exercise,
        view=choice(data, "view", {"side", "front", "front_or_back"}),
        joint=choice(rep_signal, "joint", JOINTS),
        side=choice(rep_signal, "side", {"nearest", "both_mean"}),
        rep_starts_at=choice(rep_signal, "rep_starts_at", {"max", "min"}),
        first_phase=choice(data, "first_phase", PHASES),
        phases={key: text(phases, key) for key in sorted(PHASES)},
        min_visibility=float(number(signal, "min_visibility", upper=1)),
        max_gap_ms=int(number(signal, "max_gap_ms", integer=True)),
        max_speed_deg_s=number(signal, "max_speed_deg_s"),
        smooth_window_ms=int(number(signal, "smooth_window_ms", integer=True)),
        min_amplitude_deg=float(number(reps, "min_amplitude_deg", upper=180)),
        min_rep_ms=int(number(reps, "min_rep_ms", integer=True)),
        family=family,
        recognition=limits,
        faults=faults,
    )
