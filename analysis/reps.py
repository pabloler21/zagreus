"""Rep counting with a zigzag detector on the main angle.

Pure Python on lists, no numpy or scipy: this is the logic the Dart interpreter must match.
"""

from dataclasses import dataclass

from analysis.series import Point

Extremum = tuple[str, int, float]  # ("max" | "min", t_ms, value)


@dataclass(frozen=True)
class Rep:
    n: int
    start_ms: int
    turn_ms: int
    end_ms: int
    angle_min_deg: float
    angle_max_deg: float


def find_extrema(segment: list[Point], min_amplitude: float) -> list[Extremum]:
    """Peaks and valleys, confirmed only when the signal turns back by min_amplitude.

    Wiggles smaller than min_amplitude never confirm anything. The last candidate is
    kept if it is min_amplitude away from the last confirmed extremum, so a set that
    ends at its rest position still closes its last rep.
    """
    if not segment:
        return []
    out: list[Extremum] = []
    direction: str | None = None  # "up" or "down" once the first extremum is known
    hi = lo = cand = segment[0]
    for t, v in segment:
        if direction is None:
            hi = (t, v) if v > hi[1] else hi
            lo = (t, v) if v < lo[1] else lo
            if v - lo[1] >= min_amplitude:
                out.append(("min", *lo))
                direction, cand = "up", (t, v)
            elif hi[1] - v >= min_amplitude:
                out.append(("max", *hi))
                direction, cand = "down", (t, v)
        elif direction == "up":
            if v > cand[1]:
                cand = (t, v)
            elif cand[1] - v >= min_amplitude:
                out.append(("max", *cand))
                direction, cand = "down", (t, v)
        else:
            if v < cand[1]:
                cand = (t, v)
            elif v - cand[1] >= min_amplitude:
                out.append(("min", *cand))
                direction, cand = "up", (t, v)
    if direction is not None and abs(cand[1] - out[-1][2]) >= min_amplitude:
        out.append(("max" if direction == "up" else "min", *cand))
    return out


def count_reps(
    segments: list[list[Point]], starts_at: str, min_amplitude: float, min_rep_ms: int
) -> list[Rep]:
    """Reps as starts_at -> opposite -> starts_at extrema (max-min-max for a curl).

    A rep never spans two segments, and one shorter than min_rep_ms is dropped. The end
    of a rep is the start of the next.
    """
    reps: list[Rep] = []
    for segment in segments:
        ext = find_extrema(segment, min_amplitude)
        i = 0
        while i + 2 < len(ext):
            start, turn, end = ext[i], ext[i + 1], ext[i + 2]
            if start[0] != starts_at:
                i += 1
                continue
            if end[1] - start[1] >= min_rep_ms:
                values = (start[2], turn[2], end[2])
                reps.append(
                    Rep(
                        n=len(reps) + 1,
                        start_ms=start[1],
                        turn_ms=turn[1],
                        end_ms=end[1],
                        angle_min_deg=round(min(values), 1),
                        angle_max_deg=round(max(values), 1),
                    )
                )
            i += 2
    return reps
