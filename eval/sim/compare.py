"""What the engine reads from a simulated video against the known answer.

Three readings per clip: the label of the case, the engine on the mannequin's
real joints (truth) and the engine on what MediaPipe sees in the video.
"""

from collections import Counter
from functools import cache
from pathlib import Path

from analysis.coaching import summarize as coach
from analysis.config import EXERCISES, UNITS, load_coaching, load_exercise
from analysis.keypoints import Keypoints
from analysis.movement import feedback, recognize
from analysis.series import ARM, LEG

RULES = Path(__file__).resolve().parents[2] / "rules"
MEASURES = (
    "lowering_ms",
    "lifting_ms",
    "hold_ms",
    "range_deg",
    "left_deg",
    "right_deg",
    "side_gap_deg",
)
TOLERANCE = {"deg": 1.5, "ratio": 0.03, "ms": 67}
# ponytail: below this share of frames with every needed point, a lost rep or a
# rejected view is blamed on detection. A heuristic; look at the clip to be sure.
SEEN = 0.9

# What each measure reads: s, e, w, h, k, a, and f for the two feet.
PARTS = {
    "elbow": "sew",
    "knee": "hka",
    "hip": "shk",
    "armpit": "hse",
    "front_knee": "hkaf",
    "trunk": "sh",
    "lateral": "sh",
    "hip_sag": "sha",
    "hip_pike": "sha",
    "wrist_leg": "swhka",
    "wrist_return": "sewh",
    "hip_height": "sh",
}


@cache
def card(exercise):
    return load_exercise(exercise, RULES)


def read_clip(kp: Keypoints, exercise: str) -> dict:
    """What the product answers when the user has chosen the exercise."""
    matches, status = recognize(kp, [card(exercise)], exercise=exercise)
    side, reps = None, []
    if status == "recognized":
        match = matches[0]
        result = feedback(kp, match)
        coaching = coach(kp, match, result, load_coaching(RULES))
        side = match.side
        reps = [
            {
                "faults": seen["faults"],
                "flags": seen["flags"],
                "score": scored["score"],
                "measures": {k: seen[k] for k in MEASURES},
            }
            for seen, scored in zip(coaching["reps"], result["reps"], strict=True)
        ]
    elif status != "no_pose":
        others = recognize(kp, [card(e) for e in EXERCISES])[0]
        if any(m.config.exercise != exercise for m in others):
            status = "mismatch"
    return {"status": status, "side": side, "count": len(reps), "reps": reps}


def expected_reading(label: dict) -> dict:
    reps = [
        {
            "faults": r["faults"],
            "flags": r["flags"],
            "measures": {k: r[k] for k in MEASURES},
        }
        for r in label["reps"]
    ]
    return {
        "status": label["status"],
        "side": label["side"],
        "count": len(reps),
        "reps": reps,
    }


def _values(rep):
    return {**rep["faults"], **rep.get("measures", {})}


def _unit(exercise, name):
    for fault in card(exercise).faults:
        if fault.id == name:
            return UNITS[fault.measure]
    return "ms" if name.endswith("_ms") else "deg"


def agrees(exercise, expected, read) -> bool:
    """Same status, side, count, flags, and every measure within its tolerance."""
    if any(expected[k] != read[k] for k in ("status", "side", "count")):
        return False
    for a, b in zip(expected["reps"], read["reps"], strict=True):
        if set(a["flags"]) != set(b["flags"]):
            return False
        mine = _values(b)
        for name, want in _values(a).items():
            got = mine[name]
            if (want is None) != (got is None):
                return False
            limit = TOLERANCE[_unit(exercise, name)] + 1e-9
            if want is not None and abs(got - want) > limit:
                return False
    return True


def cause(expected, truth, video) -> str | None:
    """Why the video reading differs from the label. `truth` does not change the
    answer: whether the animation itself is right is the row's truth_ok."""
    if expected["status"] is None:
        return None
    if video["status"] == "no_pose":
        return "not_detected"
    hidden = video.get("seen", 1) < SEEN
    if video["status"] != expected["status"]:
        return "not_detected" if hidden else "view_rejected"
    if video["count"] != expected["count"]:
        return "not_detected" if hidden else "count"
    pairs = list(zip(expected["reps"], video["reps"], strict=True))
    # A value the app left out is not a wrong flag: compare only what it measured.
    missing = [
        {
            k
            for k, v in want["faults"].items()
            if v is not None and got["faults"][k] is None
        }
        for want, got in pairs
    ]
    if any(
        set(want["flags"]) - gone != set(got["flags"])
        for (want, got), gone in zip(pairs, missing, strict=True)
    ):
        return "measure_error"
    if any(missing):
        return "not_detected" if hidden else "not_assessed"
    return None


def visibility(kp: Keypoints, exercise: str, side: str | None) -> dict:
    """Of the landmarks the card uses, on the side (or sides) it reads."""
    cfg = card(exercise)
    measures = [f.measure for f in cfg.faults] + [cfg.joint]
    parts = "sh" + "".join(
        PARTS.get(cfg.joint if m == "side_gap" else m, "") for m in measures
    )
    if "wrists" in cfg.recognition:
        parts += "w"
    sides = ["left", "right"]
    if side in sides and cfg.side != "both_mean":
        sides = [side]
    needed = set()
    for s in sides:
        points = dict(zip("sewhka", (*ARM[s], *LEG[s]), strict=True))
        needed |= {points[p] for p in parts if p in points}
    if "f" in parts:  # the front leg is told apart with both legs and feet
        needed |= {*LEG["left"], *LEG["right"], 29, 30, 31, 32}
    people = [f.landmarks for f in kp.frames if f.landmarks]
    values = [p[i].visibility for p in people for i in needed]
    seen = sum(
        all(p[i].visibility >= cfg.min_visibility for i in needed) for p in people
    )
    frames = len(kp.frames) or 1
    return {
        "visibility": round(sum(values) / len(values), 3) if values else 0,
        "person": round(len(people) / frames, 3),
        "seen": round(seen / frames, 3),
    }


def compare_clip(clip: str, label: dict, truth: Keypoints, video: Keypoints) -> dict:
    """One row of the results. `label` has its side already on the real body."""
    exercise, case, sex = clip.split("__")
    expected = expected_reading(label)
    real, seen = read_clip(truth, exercise), read_clip(video, exercise)
    side = expected["side"] or real["side"] or seen["side"]
    seen.update(visibility(video, exercise, side))
    angled = expected["status"] is None
    why = cause(expected, real, seen)
    # Video minus truth, per rep, only what differs.
    diff = []
    if real["count"] == seen["count"]:
        for a, b in zip(real["reps"], seen["reps"], strict=True):
            mine = _values(b)
            diff.append(
                {
                    k: round(mine[k] - v, 2)
                    for k, v in _values(a).items()
                    if v is not None and mine[k] is not None and mine[k] != v
                }
            )
    row = {
        "clip": clip,
        "exercise": exercise,
        "case": case,
        "sex": sex,
        "expected": expected,
        "truth": real,
        "video": seen,
        "truth_ok": None if angled else agrees(exercise, expected, real),
        "video_ok": None if angled else why is None,
        "cause": why,
        "diff": diff,
    }
    for name in ("expected", "truth", "video"):
        for rep in row[name]["reps"]:
            del rep["measures"]
    return row


def summarize(rows: list[dict]) -> dict:
    """Counts over the rows; `angled` clips are only listed."""
    judged = [r for r in rows if r["case"] != "angled"]
    exercises, faults = {}, {}
    for row in judged:
        exercise = row["exercise"]
        by_sex = exercises.setdefault(exercise, {})
        tally = by_sex.setdefault(row["sex"], {"clips": 0, "ok": 0})
        tally["clips"] += 1
        tally["ok"] += row["video_ok"]
        counts = faults.setdefault(
            exercise,
            {
                f.id: dict.fromkeys(
                    ("hits", "false_alarms", "misses", "not_assessed", "unpaired"), 0
                )
                for f in card(exercise).faults
            },
        )
        expected, video = row["expected"], row["video"]
        if expected["count"] != video["count"]:
            # The reps cannot be paired: counted as such, never dropped.
            for fault in counts.values():
                fault["unpaired"] += expected["count"]
            continue
        for want, got in zip(expected["reps"], video["reps"], strict=True):
            for id_, fault in counts.items():
                if want["faults"][id_] is None:
                    continue
                if got["faults"][id_] is None:
                    fault["not_assessed"] += 1
                elif id_ in got["flags"]:
                    fault["hits" if id_ in want["flags"] else "false_alarms"] += 1
                elif id_ in want["flags"]:
                    fault["misses"] += 1
    return {
        "clips": len(judged),
        "ok": sum(r["video_ok"] for r in judged),
        "causes": dict(Counter(r["cause"] for r in judged if r["cause"])),
        "exercises": exercises,
        "faults": faults,
        "other_count": [
            r["clip"] for r in judged if r["expected"]["count"] != r["video"]["count"]
        ],
        "truth_wrong": [r["clip"] for r in judged if not r["truth_ok"]],
        "angled": [r["clip"] for r in rows if r["case"] == "angled"],
    }


WHY = {
    "not_detected": "el detector no vio a la persona o un punto necesario",
    "view_rejected": "la app no aceptó el movimiento o la vista, con los puntos a la vista",
    "count": "contó otra cantidad de repeticiones",
    "measure_error": "midió distinto y cruzó el límite",
    "not_assessed": "contó bien, pero dejó sin medir algún dato con los puntos a la vista",
}


def _table(head, rows):
    lines = [head, ["---"] * len(head), *rows]
    return "\n".join("| " + " | ".join(map(str, line)) + " |" for line in lines)


def _flags(reading):
    """'3 reps: 1 shallow · 2 ok · 3 ok', or the status when nothing was read."""
    if reading["status"] != "recognized":
        return reading["status"] or "-"
    reps = " · ".join(
        f"{n} {', '.join(r['flags']) or 'sin fallos'}"
        + ("" if None not in r["faults"].values() else " (sin evaluar algo)")
        for n, r in enumerate(reading["reps"], 1)
    )
    return f"{reading['count']} reps: {reps}"


def _numbers(row):
    found = [
        f"rep {n}: " + ", ".join(f"{k} {v:+g}" for k, v in rep.items())
        for n, rep in enumerate(row["diff"], 1)
        if rep
    ]
    return "; ".join(found) or "-"


def report_text(results: dict, notes: str | None) -> str:
    rows = results["clips"]
    s = summarize(rows)
    parts = [
        "# Videos simulados: lo que lee la app contra la respuesta conocida",
        (
            "Un maniquí de Blender, ángulos dibujados y una escena limpia. "
            "No es validación con personas."
        ),
        "## Lectura",
        notes or "_Pendiente: escribir en `out/sim/notes.md` y volver a generar._",
        "## En general",
        _table(
            ["Qué", "Clips"],
            [
                ["Comparados (sin la cámara girada)", s["clips"]],
                ["Coinciden en cantidad y avisos", s["ok"]],
                ["No coinciden", s["clips"] - s["ok"]],
                *(
                    [f"- `{name}`: {WHY[name]}", n]
                    for name, n in sorted(s["causes"].items())
                ),
                ["La animación no da la etiqueta", len(s["truth_wrong"])],
                ["Sin video al día", len(results["missing"])],
            ],
        ),
        "## Por ejercicio",
        _table(
            ["Ejercicio", "Mujer", "Hombre"],
            [
                [
                    e,
                    *(
                        f"{by[x]['ok']} de {by[x]['clips']}" if x in by else "-"
                        for x in "fm"
                    ),
                ]
                for e, by in s["exercises"].items()
            ],
        ),
        "## Por fallo (repeticiones)",
        "«Sin comparar» son las repeticiones de clips donde se contó otra cantidad.",
        _table(
            [
                "Ejercicio",
                "Fallo",
                "Aciertos",
                "Falsas alarmas",
                "Omisiones",
                "No evaluados",
                "Sin comparar",
            ],
            [
                [e, id_, *counts.values()]
                for e, by in s["faults"].items()
                for id_, counts in by.items()
            ],
        ),
        "## Clips que no coinciden",
        (
            "Las diferencias son video menos articulaciones reales. «Puntos» es la "
            "visibilidad media y «persona», la parte de los cuadros con alguien."
        ),
        _table(
            ["Clip", "Causa", "Esperado", "En el video", "Diferencias", "Puntos"],
            [
                [
                    r["clip"],
                    r["cause"],
                    _flags(r["expected"]),
                    _flags(r["video"]),
                    _numbers(r),
                    f"{r['video']['visibility']}, persona {r['video']['person']}",
                ]
                for r in rows
                if r["cause"]
            ],
        ),
        "## La animación no da la etiqueta",
        "Ver si falla la animación o si el caso cae justo en un límite de la app.",
        _table(
            ["Clip", "Esperado", "Con las articulaciones reales"],
            [
                [r["clip"], _flags(r["expected"]), _flags(r["truth"])]
                for r in rows
                if r["truth_ok"] is False
            ],
        ),
        "## Cámara girada 15° (no suma aciertos ni errores)",
        _table(
            ["Clip", "Con las articulaciones reales", "En el video"],
            [
                [r["clip"], _flags(r["truth"]), _flags(r["video"])]
                for r in rows
                if r["case"] == "angled"
            ],
        ),
    ]
    if results["missing"]:
        parts += ["## Sin video al día", ", ".join(results["missing"])]
    return "\n\n".join(parts) + "\n"
