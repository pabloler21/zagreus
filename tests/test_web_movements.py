"""web/src/movements.json: how each exercise moves, for the web's preview.

Half a rep, from the rest to the turn, of the simulated set without faults that the
app's exercise card plays. Run as a module to rebuild it.
"""

import json
from pathlib import Path

from analysis.config import EXERCISES
from tests.catalog_cases import build

PATH = Path("web/src/movements.json")
# Shoulders to wrists and hips to ankles, in pairs, and the toes.
POINTS = (*range(11, 17), *range(23, 29), 31, 32)
MIN_VISIBILITY = 0.5  # signal.min_visibility in rules/


def _half_rep(name):
    """Poses as x, y, x, y... in heights of the image. Hidden points are null."""
    kp, _ = build(f"cat_{name}_correct")
    frames = [f.landmarks for f in kp.frames if f.landmarks and f.t_ms <= 5000]
    seen = [all(f[i].visibility >= MIN_VISIBILITY for f in frames) for i in POINTS]
    wide = kp.width / kp.height
    poses = [
        [
            round(v, 3) if visible else None
            for i, visible in zip(POINTS, seen, strict=True)
            for v in (f[i].x * wide, f[i].y)
        ]
        for f in frames
    ]
    away = [
        sum((a - b) ** 2 for a, b in zip(p, poses[0], strict=True) if a is not None)
        for p in poses
    ]
    turn = away.index(max(away))
    rest = max(i for i in range(turn) if away[i] <= max(away) * 0.01)
    return poses[rest : turn + 1]


def movements():
    return {"points": POINTS, "moves": {name: _half_rep(name) for name in EXERCISES}}


def text():
    return json.dumps(movements(), separators=(",", ":")) + "\n"


def test_the_web_has_the_current_movements():
    assert PATH.read_text(encoding="utf-8") == text()


def test_every_exercise_moves():
    for name, poses in movements()["moves"].items():
        assert len(poses) > 5, name
        assert poses[0] != poses[-1], name


if __name__ == "__main__":
    PATH.write_text(text(), encoding="utf-8", newline="\n")
