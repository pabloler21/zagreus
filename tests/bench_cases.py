"""Reserved synthetic controls, independent of the movement and scoring code.

Use pixels before normalizing. Each segment is 140 px long. From the upward
vertical the forearm points at d and the upper arm at d + 5 + R*p. Thus the
elbow angle is 175 - R*p and the shoulder-wrist direction bisects the two.
At each high point (p=0) that direction is d + 2.5 degrees. Successive
differences of the prescribed top directions give the return labels.
"""

import math
from dataclasses import replace
from itertools import pairwise

from analysis.pose import Frame, Keypoints, Landmark
from tests.analysis.test_simulated_sets import simulate

LANDSCAPE = (1280, 720)
HIDDEN = Landmark(0, 0, 0, 0)


def arm(degrees):
    a = math.radians(degrees)
    return 140 * complex(math.sin(a), -math.cos(a))


def pose(p, direction, *, size, mirror, control, rom):
    width, height = size
    points = [HIDDEN] * 33
    shoulder = complex(width / 2 - 130, height / 2 + 100)
    hip = shoulder + 250
    elbow = shoulder + arm(direction + 5 + rom * p)
    wrist = elbow + arm(direction)
    if control == "inclined":
        hip += 140j
    elif control == "zero_scale":
        hip = shoulder
    elif control == "fixed_wrist":
        wrist = shoulder + arm(5) + arm(0)
    elif control == "pushup":
        # Invert the arm about the planted hand and move the torso with it.
        hand = shoulder + 150j
        offset = wrist - shoulder
        elbow = hand + wrist - elbow
        shoulder = hand + offset
        hip = shoulder + 250
        wrist = hand
    elif control == "unrack":
        elbow = shoulder + arm(5 + 25 * p)
        wrist = elbow + arm(25 * p)

    def project(z):
        if control == "pan":
            z += p * 100
        if control == "zoom":
            z = shoulder + (z - shoulder) * (1 + 0.4 * p)
        x = z.real / width
        return Landmark(1 - x if mirror else x, z.imag / height, 0, 1)

    near = int(mirror)
    points[11 + near] = project(shoulder)
    points[13 + near] = project(elbow)
    points[15 + near] = project(wrist)
    points[23 + near] = project(hip)
    # Missing far arm, but the far shoulder normally supplies view evidence.
    if control != "unseen_view":
        points[12 - near] = project(shoulder + (160 if control == "wide" else 15))
    return points


def press(tops=(0, 0), *, steps=5, dt=150, mirror=False, control=None, rom=90):
    size = LANDSCAPE[::-1] if mirror else LANDSCAPE
    frames = []
    for i, (a, b) in enumerate(pairwise(tops)):
        for j in range(int(i > 0), 2 * steps + 1):
            p = (1 - math.cos(math.pi * j / steps)) / 2
            direction = (a if j <= steps else b) * (1 - p)
            points = pose(
                p, direction, size=size, mirror=mirror, control=control, rom=rom
            )
            frames.append(Frame(len(frames) * dt, points))
    return Keypoints("bench.mp4", *size, frames[-1].t_ms, frames)


def clip(kp, frames):
    return replace(kp, frames=frames, duration_ms=frames[-1].t_ms)


def occlude(kp, times):
    frames = []
    for f in kp.frames:
        points = f.landmarks.copy()
        if f.t_ms in times:
            # The far wrist becomes visible. Switching arms would turn an
            # unassessable return into an apparently measured one.
            points[14], points[16] = points[13], points[15]
            points[15] = HIDDEN
        frames.append(Frame(f.t_ms, points))
    return clip(kp, frames)


def bench_cases():
    # The demo can equally depict dumbbells or a bar. The landmarks alone
    # support a movement proposal, never identification of the equipment.
    demo = press((0, 0, 20), steps=10, dt=100)
    yield "bench_side_demo", demo

    # The first three changes round to 9.9, 10.0 and 10.1. The last (35)
    # exceeds the penalty cap. At 10.1 a flag survives rounding the score to 10.
    yield "bench_boundary", press((0, 9.9, -0.14, 9.92, -25.08))

    # Mirrored portrait, right arm, pause mid-descent. A short gap on ascent
    # spans 260 ms between observations, leaving both tops and the turn intact.
    variant = press((0, -15), mirror=True, rom=80)
    times = [0, 140, 330, 470, 700, 920, 1110, 1260, 1380, 1510, 1640, 1810]
    paused = variant.frames[:3] + variant.frames[2:]
    frames = [
        Frame(t, None if t == 1510 else f.landmarks)
        for t, f in zip(times, paused, strict=True)
    ]
    yield "bench_variant", clip(variant, frames)

    # Hide a single wrist sample between two observations 200 ms apart.
    # Include the beginning of the next descent to bracket the missing top.
    # Neither a reconstructed high nor a neighbouring sample is a measurement.
    partial = press((0, 20, 20, 20), steps=10, dt=100)
    for name, t in (("unscored", 2000), ("partial_coverage", 4000)):
        yield (
            "bench_" + name,
            occlude(clip(partial, partial.frames[: t // 100 + 5]), {t}),
        )

    # The 600 ms gap straddling the low breaks the only complete cycle.
    base = press()
    yield "bench_long_gap", occlude(base, {600, 750, 900})
    # 143.9 degrees at the cut. Enough reversal to see movement, but a
    # partial top at either end does not complete a repetition.
    yield "bench_cut", clip(base, base.frames[:9])
    yield "bench_cut_start", clip(base, base.frames[2:])
    for control in (
        "inclined",
        "zero_scale",
        "fixed_wrist",
        "pushup",
        "unrack",
        "pan",
        "zoom",
        "wide",
        "unseen_view",
    ):
        yield "bench_" + control, press(control=control)

    # Independent complete movements separated by a cut, in one recording.
    curl = simulate("curl_side", [0], size=LANDSCAPE)
    tail = [replace(f, t_ms=f.t_ms + 2000) for f in curl.frames]
    yield "bench_mixed", clip(base, base.frames + tail)
