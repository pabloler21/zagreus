"""From keypoints to the web report, worded like the app's result screen.

The texts port app/lib/coaching_text.dart and result.dart; change them together.
"""

from decimal import ROUND_HALF_UP, Decimal
from functools import cache
from pathlib import Path

import yaml

from analysis.coaching import summarize
from analysis.config import (
    EXERCISES,
    JOINTS,
    ExerciseConfig,
    load_coaching,
    load_exercise,
)
from analysis.keypoints import Keypoints
from analysis.measures import excess
from analysis.movement import Match, feedback, recognize
from server.strength import full_reps

ROOT = Path(__file__).resolve().parents[1]

# The app's card for these says what the score measures.
BENCH_NOTE = (
    "Compara la dirección del hombro a la muñeca entre la posición alta del inicio "
    "y la del final, vista de costado. Sigue la muñeca, no la barra. No evalúa toda "
    "la técnica. Terminar la repetición sin extender del todo el brazo también "
    "cambia esta medición: una marca no prueba por sí sola que la muñeca se haya "
    "corrido. Los tiempos y el arco del codo no cambian la nota."
)
_SHORTER = "El recorrido se acortó"
_LAST = {2: "dos", 3: "tres", 4: "cuatro", 5: "cinco"}


@cache
def _rules():
    rules = ROOT / "rules"
    configs = [load_exercise(name, rules) for name in EXERCISES]
    return {c.exercise: c for c in configs}, load_coaching(rules)


@cache
def exercises() -> list[dict]:
    """The catalog, in its order, worded for a camera instead of a phone."""
    path = ROOT / "app" / "assets" / "catalog.yaml"
    catalog = yaml.safe_load(path.read_text(encoding="utf-8"))
    cards, _ = _rules()
    return [
        {
            "id": id_,
            "name": entry["name"],
            "group": group,
            "view": entry["view"],
            "guide": _for_camera(entry["guide"]),
            "measures": cards[id_].faults[0].noun,
        }
        for group, entries in catalog["groups"].items()
        for id_, entry in entries.items()
    ]


def _for_camera(text: str) -> str:
    return (
        text.replace("el celular fijo", "la cámara fija")
        .replace("el celular", "la cámara")
        .replace("celular", "cámara")
    )


def _name(exercise: str) -> str:
    return next(e["name"] for e in exercises() if e["id"] == exercise)


def analyze(kp: Keypoints, exercise: str | None) -> dict:
    """status, message, candidates and report, without id or quota.

    Without a chosen exercise, or when it does not fit, nothing is scored: the
    answer lists what does fit, as the app asks before scoring.
    """
    cards, coaching_rules = _rules()
    if exercise:
        matches, status = recognize(kp, [cards[exercise]], exercise=exercise)
        if status == "recognized":
            match = matches[0]
            result = feedback(kp, match)
            coaching = summarize(kp, match, result, coaching_rules)
            return _answer("recognized", "", report=_report(match, result, coaching))
        if status != "no_pose":
            others = [
                m.config.exercise
                for m in recognize(kp, list(cards.values()))[0]
                if m.config.exercise != exercise
            ]
            if others:
                message = f"El movimiento no coincide con {_name(exercise)}."
                return _answer("mismatch", message, others)
    else:
        matches, status = recognize(kp, list(cards.values()))
        if matches:
            message = "El video no siempre distingue la variante ni el equipo."
            return _answer("confirm", message, [m.config.exercise for m in matches])
    return _answer(status, _abstention(status, exercise))


def _answer(status: str, message: str, candidates=(), report=None) -> dict:
    return {
        "status": status,
        "message": message,
        "candidates": [{"id": c, "name": _name(c)} for c in candidates],
        "report": report,
    }


def _abstention(status: str, exercise: str | None) -> str:
    if status == "no_pose":
        return "No detectamos una persona en cuadro."
    if status == "unsupported_view":
        if exercise:
            return (
                "La cámara no quedó en el ángulo que necesita este ejercicio. "
                "Cambiá la posición y volvé a grabar."
            )
        return (
            "La cámara no quedó en un ángulo que podamos analizar. Elegí el "
            "ejercicio, revisá su vista y volvé a grabar."
        )
    if exercise:
        return (
            "No encontramos repeticiones completas de este ejercicio. Mostrá el "
            "cuerpo entero durante toda la serie y volvé a grabar."
        )
    return (
        "No pudimos identificar la serie. Puede faltar una repetición completa o "
        "parte del cuerpo. Elegí el ejercicio, revisá su guía y volvé a grabar."
    )


def _report(match: Match, result: dict, coaching: dict) -> dict:
    cfg = match.config
    first = cfg.faults[0]
    flagged = [r for r in result["reps"] if r["flags"]]
    # Findings about the scored fault already carry their reps and advice.
    repeats = {
        "deviation_grows",
        f"fault_always.{first.id}",
        f"fault_some.{first.id}",
        first.twin,
    }
    covered = {n for p in coaching["patterns"] if p["id"] in repeats for n in p["reps"]}
    return {
        "id": None,
        "exercise": cfg.exercise,
        "exercise_name": _name(cfg.exercise),
        "noun": first.noun,
        "score": result["score"],
        "assessed": result["assessed"],
        "total": result["total"],
        "joint": cfg.joint,
        "side": match.side,
        "phases": dict(cfg.phases),
        "reps": [
            {
                "n": rep.n,
                "start_ms": rep.start_ms,
                "turn_ms": rep.turn_ms,
                "end_ms": rep.end_ms,
                "score": scored["score"],
                "flagged": bool(scored["flags"]),
                **{k: seen[k] for k in ("lifting_ms", "lowering_ms", "range_deg")},
            }
            for rep, scored, seen in zip(
                match.reps, result["reps"], coaching["reps"], strict=True
            )
        ],
        "flags": [
            {
                "title": first.title,
                "reps": [r["rep_id"]],
                "excess_deg": r["flags"][0]["excess_deg"],
                "cue": r["flags"][0]["cue"],
            }
            # Furthest past the limit first.
            for r in sorted(flagged, key=lambda r: -r["flags"][0]["excess_deg"])
            if r["rep_id"] not in covered
        ],
        "findings": findings(cfg, coaching, bool(flagged)),
        "main": _main(match, coaching),
        "note": BENCH_NOTE if cfg.family == "lying_press" else None,
        "full_reps": full_reps(cfg.exercise, coaching["reps"]),
    }


def _where(found: list[int], total: int) -> str:
    n = len(found)
    if total == 1:
        return ""
    if n == total:
        return "en toda la serie"
    if n == 1:
        return f"en la rep {found[0]:02}"
    if n in _LAST and found == list(range(total - n + 1, total + 1)):
        return f"en las últimas {_LAST[n]}"
    return f"en {n} de {total} reps"


def _main(match: Match, coaching: dict) -> dict | None:
    """The fault the report opens with: the scored one, else the card's next."""
    cfg = match.config
    reps = coaching["reps"]
    fault = next((f for f in cfg.faults if any(f.id in r["flags"] for r in reps)), None)
    if fault is None:
        return None
    values = {
        r["rep_id"]: r["faults"][fault.id] for r in reps if fault.id in r["flags"]
    }
    found = sorted(values)
    # max keeps the first of a tie.
    worst = max(found, key=lambda n: excess(values[n], fault))
    if fault.flag == "outside":
        low, high = (format_amount(x, fault.unit) for x in fault.limit)
        limit = f"va de {low} a {high}"
    else:
        limit = f"es {format_amount(fault.limit, fault.unit)}"
    joint = fault.measure if fault.measure in JOINTS else None
    drawable = (
        joint
        and fault.at == "turn"
        and match.side != "both"
        and fault.flag in ("above", "below")
    )
    return {
        "title": fault.title,
        "where": _where(found, len(reps)),
        "detail": (
            f"En la rep {worst:02}, {fault.phrase} "
            f"{format_amount(values[worst], fault.unit)}. El límite {limit}."
        ),
        "cue": fault.cue,
        "reps": found,
        "worst": worst,
        "pause_at_turn": fault.at in ("turn", "change"),
        "joint": joint,
        "angle": {
            "limit_deg": fault.limit,
            "values": {str(n): values[n] for n in found},
        }
        if drawable
        else None,
    }


def _grows(pattern_id: str) -> bool:
    return pattern_id == "deviation_grows" or pattern_id.startswith("fault_grows.")


def findings(cfg: ExerciseConfig, coaching: dict, flagged: bool) -> list[dict]:
    """localFeedback: one sentence per pattern with its numbers."""
    faults = {f.id: f for f in cfg.faults}
    first = cfg.faults[0]
    ids = [p["id"] for p in coaching["patterns"]]
    marked = flagged or any(r["flags"] for r in coaching["reps"])
    # A card whose range fault grew already tells this.
    shorter = any(
        f.trend == _SHORTER
        and (f"fault_grows.{f.id}" in ids or (f is first and "deviation_grows" in ids))
        for f in cfg.faults
    )
    patterns = [
        p
        for p in coaching["patterns"]
        if not (marked and p["id"] == "steady")
        and not (shorter and p["id"] == "range_shorter")
    ]
    # A fault's growth says more than "always": it goes first.
    for growth in [p for p in patterns if _grows(p["id"])]:
        id_ = first.id if growth["id"] == "deviation_grows" else None
        always = f"fault_always.{id_ or growth['id'].partition('.')[2]}"
        at = next((i for i, p in enumerate(patterns) if p["id"] == always), None)
        if at is not None and at < patterns.index(growth):
            patterns.remove(growth)
            patterns.insert(at, growth)

    said = set()  # each piece of advice is given once

    def advice(fault) -> str:
        if fault is None or not fault.cue or fault.cue in said:
            return ""
        said.add(fault.cue)
        return f" {fault.cue}"

    return [_sentence(cfg, faults, coaching["reps"], p, advice) for p in patterns]


def format_amount(value: float, unit: str) -> str:
    """coach.dart formatAmount. Ties round away from zero, as in Dart."""

    def fixed(number: float, places: str) -> str:
        return str(Decimal(number).quantize(Decimal(places), ROUND_HALF_UP))

    if unit == "ratio":
        return f"{fixed(value * 100, '1')} % del largo del torso"
    if unit == "ms":
        return f"{fixed(value / 1000, '0.1')} s".replace(".", ",")
    return f"{fixed(value, '0.1').removesuffix('.0').replace('.', ',')}°"


def _format_reps(reps: list[int]) -> str:
    if len(reps) < 2:
        return "".join(map(str, reps))
    return f"{', '.join(map(str, reps[:-1]))} y {reps[-1]}"


def _capital(text: str) -> str:
    return text[0].upper() + text[1:]


def _say(title: str, body: str) -> dict:
    return {"title": title, "body": body}


def _sentence(cfg, faults, reps, p, advice) -> dict:
    id_, unit = p["id"], p["unit"]
    before = None if p["from"] is None else format_amount(p["from"], unit)
    to = None if p["to"] is None else format_amount(p["to"], unit)
    found = p["reps"]
    if len(reps) > 1 and len(found) == len(reps):
        in_reps = "En toda la serie"
    else:
        label = "la rep" if len(found) == 1 else "las reps"
        in_reps = f"En {label} {_format_reps(found)}"
    mean = "" if len(found) == 1 else " en promedio"

    if "." in id_ or id_ == "deviation_grows":
        fault = cfg.faults[0] if "." not in id_ else faults[id_.partition(".")[2]]
        told = f"{in_reps}, {fault.phrase} {to}{mean}"
        if _grows(id_):
            return _say(fault.trend, f"{told}; al principio, {before}.{advice(fault)}")
        return _say(fault.title, f"{told}.{advice(fault)}")

    def twin() -> str:
        """The advice of the fault this pattern stands in for."""
        return advice(next((f for f in cfg.faults if f.twin == id_), None))

    # What a phase is called in this exercise: Bajada, Vuelta, Tirón, Empuje.
    name = cfg.phases["lifting" if "lifting" in id_ else "lowering"]
    male = name in ("Tirón", "Empuje")
    phase = f"{'el' if male else 'la'} {name.lower()}"
    verb = {"Bajada": "bajaste", "Subida": "subiste"}.get(name)
    brief = (
        f"{_capital(phase)} duró {to} de promedio."
        if verb is None
        else f"{_capital(verb)} en {to} de promedio."
    )

    def tempo(speed: str) -> dict:
        body = (
            f"{in_reps} {phase} duró {to}{mean}; al principio, {before}."
            if verb is None
            else f"{in_reps} {verb} en {to}{mean}; al principio, en {before}."
        )
        ending = "o" if male else "a"
        return _say(f"{_capital(phase)} se hizo más {speed}{ending}", body)

    match id_:
        case "side_shorter":
            left = p["side"] == "left"
            side, other = ("izquierdo", "derecho") if left else ("derecho", "izquierdo")
            # Pushing, the short side stays more bent; pulling, less.
            longer = 0.0
            for n in found:
                rep = reps[n - 1]
                if rep["left_deg"] is not None and rep["right_deg"] is not None:
                    longer += (rep["left_deg"] - rep["right_deg"]) * (1 if left else -1)
            cue = twin()
            if cfg.joint == "armpit":
                return _say(
                    f"El brazo {side} subió menos",
                    f"{in_reps} subió unos {to} menos que el {other}.{cue}",
                )
            how = "menos" if longer > 0 else "más"
            return _say(
                f"El brazo {side} quedó más corto",
                f"{in_reps} terminó unos {to} {how} flexionado que el {other}.{cue}",
            )
        case "range_shorter":
            return _say(
                _SHORTER,
                f"{in_reps} fue de {to}{mean}; al principio, de {before}. "
                "Probá repetir el mismo recorrido en cada rep.",
            )
        case "torso_moves":
            return _say(
                "El torso se balanceó",
                f"{in_reps} el torso se movió {to}{mean}.{twin()}",
            )
        case "lowering_brief":
            what = "ir" if verb is None else "bajar"
            return _say(
                f"{name} breve",
                f"{brief} Probá {what} más lento y compará cómo se siente.",
            )
        case "lifting_brief":
            return _say(f"{name} breve", f"{brief}{twin()}")
        case "lowering_faster" | "lifting_faster":
            return tempo("rápid")
        case "lowering_slower" | "lifting_slower":
            return tempo("lent")
        case _:
            return _say(
                "Serie pareja",
                "Las mediciones cambiaron poco entre el principio y el final.",
            )
