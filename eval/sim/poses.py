"""The catalog cases as bone directions for the mannequin.

Everything is worked out on the image plane as complex numbers (x right, y down),
in pixels for the drawing and in metres for the mannequin, and turned into
Blender axes at the end: it faces -Y and its left is +X.
"""

import cmath
import math
from functools import cache

from analysis.config import EXERCISES
from tests.catalog_cases import FAULTS, FRONT, card, generate, sometimes, to_segment

FIXED_HAND = ("bench_side", "incline_press", "push_up", "pull_up")
# Seen from the front: a bar would cross the head and dumbbells sink in the thighs.
HANDS_IN_FRONT = ("shoulder_press_front", "pull_up", "pulldown", "lateral_raise")
HAND_DEPTH = 0.16  # metres in front of the shoulders
# The push-up is drawn with the ankle at wrist level; a body rests on its toes.
ANKLE_OVER_WRIST = 0.09  # metres
BAR_OFF_HIPS = 0.14  # metres from the hip centre to the hip thrust's wrists
# A woman's hips are wider than her shoulders: from the side, arms hanging by
# them go a little outwards or the hands sink into the body.
ARMS_BY_THE_HIPS = ("lunge", "leg_raise", "triceps_pushdown")
ABDUCTION = 0.16  # sideways per unit of the drawn arm

# What must not slide; "ankle" for the rest.
ANCHORS = {
    "lunge": "front_ankle",
    "bench_side": "shoulder",
    "incline_press": "shoulder",
    "leg_raise": "shoulder",
    "push_up": "wrist",
    "pull_up": "wrist",
    "pulldown": "hip",
}
ANCHOR_POINT = {"ankle": 27, "front_ankle": 27, "shoulder": 11, "wrist": 15, "hip": 23}

# Limbs a figure does not draw: (direction on the image, towards the camera).
DEFAULT_POSES = {
    "squat_side": {"upper_arm": (1, 0), "forearm": (1, 0)},
    "lunge": {"upper_arm": (1j, 0), "forearm": (1j, 0)},
    "pulldown": {"thigh": (0j, 1), "shank": (1j, 0)},
}
# Pulldown's legs are drawn straight down, but the person sits.
OVERRIDE = ("pulldown",)

SEGMENTS = {
    "upper_arm": (11, 13),
    "forearm": (13, 15),
    "thigh": (23, 25),
    "shank": (25, 27),
}


def cases(exercise):
    faults = (f.id for f in card(exercise).faults)
    return ("correct", *faults, "near", "some", "angled")


def clips():
    return [(e, c, sex) for e in EXERCISES for c in cases(e) for sex in ("f", "m")]


def clip_name(exercise, case, sex):
    return f"{exercise}__{case}__{sex}"


@cache
def source(exercise, case):
    """(keypoints, label) of a case, as the generator draws it. Do not mutate."""
    first = card(exercise).faults[0].id
    if case in ("correct", "angled"):
        kp, label = generate(exercise, 3)
    elif case == "near":
        kp, label = generate(exercise, 3, {first: FAULTS[exercise][first][2]})
    elif case == "some":
        kp, label = generate(exercise, 5, {first: sometimes(exercise, first)[0]})
    else:
        kp, label = generate(exercise, 3, {case: FAULTS[exercise][case][1]})
    if case == "angled":
        label = {**label, "status": None, "side": None, "reps": [], "patterns": []}
    return kp, label


def drawn_points(exercise, case):
    """Per frame, {landmark: pixel} of what the figure draws."""
    kp = source(exercise, case)[0]
    # The push-up is drawn with the head to the left, which on a body whose near
    # side is the right one means face up. Mirrored, the chest faces the floor.
    mirror = exercise == "push_up"
    return [
        {
            j: complex((1 - m.x if mirror else m.x) * kp.width, m.y * kp.height)
            for j, m in enumerate(frame.landmarks)
            if m.visibility
        }
        for frame in kp.frames
    ]


def unit(z):
    return z / abs(z)


def two_links(end, a, b, side):
    """Unit directions of two links of lengths a and b that reach `end`."""
    reach = abs(end)
    cos = (a**2 + reach**2 - b**2) / (2 * a * reach)
    first = unit(end) * cmath.rect(1, side * math.acos(max(-1, min(1, cos))))
    return first, unit(end - a * first)


def bend_side(start, middle, end):
    return 1 if cmath.phase((middle - start) / (end - start)) >= 0 else -1


def drawn_bones(exercise, points):
    """{(bone, side): (direction, depth)} as drawn; side 0 is the generator's."""
    if exercise in FRONT:
        torso = points[11] + points[12] - points[23] - points[24]
    else:
        torso = points[11] - points[23]
    bones = {("torso", 0): (unit(torso), 0)}
    for side in (0, 1):
        for bone, (a, b) in SEGMENTS.items():
            default = DEFAULT_POSES.get(exercise, {}).get(bone)
            if default and exercise in OVERRIDE:
                value = default
            elif a + side in points and b + side in points:
                value = (unit(points[b + side] - points[a + side]), 0)
            else:
                value = default or bones[bone, 0]  # the far side copies the near one
            bones[bone, side] = value
    return bones


def fix_hands(bones, points, rig):
    """Keep the elbow angle and shoulder-wrist direction with real lengths."""
    a, b = rig["upper_arm"], rig["forearm"]
    for side in (0, 1):
        if 15 + side not in points:
            bones["upper_arm", side] = bones["upper_arm", 0]
            bones["forearm", side] = bones["forearm", 0]
            continue
        s, e, w = (points[i + side] for i in (11, 13, 15))
        elbow = abs(cmath.phase((w - e) / (s - e)))
        reach = math.sqrt(a**2 + b**2 - 2 * a * b * math.cos(elbow))
        upper, fore = two_links(reach * unit(w - s), a, b, bend_side(s, e, w))
        bones["upper_arm", side], bones["forearm", side] = (upper, 0), (fore, 0)


def unlock_knees(bones):
    """Hips rising before the chest are drawn with the knee bent backwards past
    straight. Bending it the right way keeps every angle the drawing shows."""
    thigh, shank = bones["thigh", 0][0], bones["shank", 0][0]
    if cmath.phase(shank / thigh) < 0:
        for side in (0, 1):
            bones["shank", side] = (thigh**2 / shank, 0)


def deadlift_arm(bones, points, rig):
    """A straight arm that leaves the hands as far from the leg, in torsos."""
    hip, knee, ankle, shoulder, wrist = (points[i] for i in (23, 25, 27, 11, 15))
    gap = min(to_segment(wrist, hip, knee), to_segment(wrist, knee, ankle))
    want = gap / abs(shoulder - hip) * rig["torso"]
    k = rig["thigh"] * bones["thigh", 0][0]
    a = k + rig["shank"] * bones["shank", 0][0]
    s = rig["torso"] * bones["torso", 0][0]
    arm = rig["upper_arm"] + rig["forearm"]

    def far(angle):  # radians forward of hanging straight down
        w = s + arm * 1j * cmath.rect(1, -angle)
        return min(to_segment(w, 0j, k), to_segment(w, k, a)) > want

    # From straight ahead back to the first touch: the hands stay in front.
    angle, step = math.pi / 2, math.radians(0.5)
    while far(angle):
        angle -= step
        if angle < -math.pi / 2:
            raise ValueError("the hands do not reach the leg's height")
    low, high = angle, angle + step
    for _ in range(40):
        middle = (low + high) / 2
        low, high = (low, middle) if far(middle) else (middle, high)
    direction = (1j * cmath.rect(1, -high), 0)
    for side in (0, 1):
        bones["upper_arm", side] = bones["forearm", side] = direction


def crunch_legs(bones, points, first, scale, rig):
    """Ankle still, hip as high in torsos, and the drawing's hip angle."""
    a, b = rig["thigh"], rig["shank"]
    ankle = a * unit(first[25] - first[23]) + b * unit(first[27] - first[25])
    lift = (first[23] - points[23]).imag * scale  # upwards
    side = bend_side(points[23], points[25], points[27])
    thigh, shank = two_links(ankle + 1j * lift, a, b, side)
    turn = thigh / bones["thigh", 0][0]
    for s in (0, 1):
        bones["thigh", s], bones["shank", s] = (thigh, 0), (shank, 0)
        # The torso and arms turn together with the thigh.
        for bone in ("upper_arm", "forearm"):
            bones[bone, s] = (bones[bone, s][0] * turn, 0)
    bones["torso", 0] = (bones["torso", 0][0] * turn, 0)


def ankle_to_shoulder(bones, rig):
    return (
        rig["torso"] * bones["torso", 0][0]
        - rig["thigh"] * bones["thigh", 0][0]
        - rig["shank"] * bones["shank", 0][0]
    )


def turn_the_line(bones, line, height):
    """Turn shank, thigh and torso as one piece until `line`, one of its ends
    seen from the other, drops `height` (negative: rises)."""
    across = abs(line) ** 2 - height**2
    if across < 0:
        raise ValueError("the body is too short to reach that height")
    turn = unit(complex(math.copysign(math.sqrt(across), line.real), height) / line)
    for key in [("torso", 0)] + [(b, s) for b in ("thigh", "shank") for s in (0, 1)]:
        bones[key] = (bones[key][0] * turn, 0)


def push_up_line(bones, rig):
    """The ankle ends just over the wrist."""
    upper, fore = bones["upper_arm", 0][0], bones["forearm", 0][0]
    wrist = rig["upper_arm"] * upper + rig["forearm"] * fore
    height = wrist.imag - ANKLE_OVER_WRIST  # below the shoulder
    turn_the_line(bones, -ankle_to_shoulder(bones, rig), height)


def hip_thrust_line(bones, rig):
    """The shoulders stay on the bench: as high over the ankle as at the top of
    the correct set. Drawn with the shank always upright, they would ride it."""

    def hip_angle(p):
        return abs(cmath.phase((p[25] - p[23]) / (p[11] - p[23])))

    top = max(drawn_points("hip_thrust", "correct"), key=hip_angle)
    height = -ankle_to_shoulder(drawn_bones("hip_thrust", top), rig).imag
    turn_the_line(bones, ankle_to_shoulder(bones, rig), -height)


def hold_the_bar_on_the_hips(bones, rig):
    """Straight arms to just in front of the hip crease. The card does not read
    them, and the drawn ones leave the bar in the air or through the hips."""
    torso = bones["torso", 0][0]
    front = torso * 1j  # the way the body faces
    arm = (unit(BAR_OFF_HIPS * front - rig["torso"] * torso), 0)
    for side in (0, 1):
        bones["upper_arm", side] = bones["forearm", side] = arm


def turn_arms_with_the_side(bones, points, rig):
    """From the front the armpit is read against the shoulder-hip line, which
    on a real body with shoulders wider than hips is not the drawing's."""
    torso = bones["torso", 0][0]
    for side, sign in ((0, 1), (1, -1)):
        real = (
            rig["torso"] * torso
            + sign * (rig["shoulder_width"] * torso * 1j - rig["hip_width"]) / 2
        )
        turn = unit(real / (points[11 + side] - points[23 + side]))
        for bone in ("upper_arm", "forearm"):
            bones[bone, side] = (bones[bone, side][0] * turn, 0)


def joints(bones, rig, side):
    """One side's joints on the image, in metres from the hip centre."""
    shoulder = rig["torso"] * bones["torso", 0][0]
    p = {23: 0j, 11: shoulder}
    for start, bone, end in (
        (11, "upper_arm", 13),
        (13, "forearm", 15),
        (23, "thigh", 25),
        (25, "shank", 27),
    ):
        direction, depth = bones[bone, side]
        p[end] = p[start] + rig[bone] * direction * math.sqrt(1 - depth**2)
    return p


def frame_bones(exercise, points, first, scale, rig):
    bones = drawn_bones(exercise, points)
    if exercise in FIXED_HAND:
        fix_hands(bones, points, rig)
    if exercise == "push_up":
        push_up_line(bones, rig)
    elif exercise == "deadlift":
        unlock_knees(bones)
        deadlift_arm(bones, points, rig)
    elif exercise == "crunch":
        crunch_legs(bones, points, first, scale, rig)
    elif exercise == "hip_thrust":
        hip_thrust_line(bones, rig)
        hold_the_bar_on_the_hips(bones, rig)
    elif exercise == "lateral_raise":
        turn_arms_with_the_side(bones, points, rig)
    if exercise in HANDS_IN_FRONT:
        depth = HAND_DEPTH / (rig["upper_arm"] + rig["forearm"])
        for bone in ("upper_arm", "forearm"):
            for side in (0, 1):
                bones[bone, side] = (bones[bone, side][0], depth)
    return bones


def blender(z, depth, front):
    """A direction of the image (scaled down by its depth) in Blender axes."""
    z *= math.sqrt(1 - depth**2)
    return [z.real, -depth, -z.imag] if front else [0, -z.real, -z.imag]


def translate(label, front):
    """Seen from its side, the generator's "left" is the body's near, right side."""
    if front or label["side"] != "left":
        return label
    return {**label, "side": "right"}


def bone_case(exercise, case, sex, rig):
    label = source(exercise, case)[1]
    front = exercise in FRONT
    drawn = drawn_points(exercise, case)
    first = drawn[0]
    torso = (
        (first[11] + first[12] - first[23] - first[24]) / 2
        if front
        else first[11] - first[23]
    )
    scale = rig["torso"] / abs(torso)
    anchor = ANCHORS.get(exercise, "ankle")
    point = ANCHOR_POINT[anchor]
    sides = (0, 1) if front else (0,)
    names = ("l", "r") if front else ("r", "l")

    def mean(values):
        return sum(values) / len(values)

    frames = []
    for n, points in enumerate(drawn):
        bones = frame_bones(exercise, points, first, scale, rig)
        real = [joints(bones, rig, side) for side in (0, 1)]
        offset = mean([real[s][point] for s in sides])
        moved = mean([points[point + s] for s in sides]) * scale
        if n == 0:
            # z = 0 is the lowest joint of the first frame.
            lowest = max(z.imag for body in real for z in body.values())
            origin = offset - 1j * lowest - moved
        root = moved + origin - offset
        out = {"torso": blender(*bones["torso", 0], front)}
        for bone in SEGMENTS:
            for side, name in enumerate(names):
                out[f"{bone}_{name}"] = blender(*bones[bone, side], front)
        if sex == "f" and exercise in ARMS_BY_THE_HIPS:
            for bone in ("upper_arm", "forearm"):
                for name, sign in (("l", 1), ("r", -1)):
                    v = [sign * ABDUCTION, *out[f"{bone}_{name}"][1:]]
                    out[f"{bone}_{name}"] = [c / math.hypot(*v) for c in v]
        xz = [root.real, 0] if front else [0, -root.real]
        frames.append({"root": [*xz, -root.imag], "bones": out})

    return {
        "clip": clip_name(exercise, case, sex),
        "exercise": exercise,
        "case": case,
        "sex": sex,
        "view": "front" if front else "side",
        "yaw_deg": 15 if case == "angled" else 0,
        "fps": 15,
        "anchor": anchor,
        "frames": frames,
        "label": translate(label, front),
    }
