import cmath
import math

import pytest

from analysis.config import EXERCISES
from eval.sim import poses
from tests.catalog_cases import FRONT, card


def rig(*metres):
    keys = ("torso", "upper_arm", "forearm", "thigh", "shank")
    return dict(zip((*keys, "shoulder_width", "hip_width"), metres, strict=True))


# The two mannequins, and one with longer arms.
RIG = rig(0.451, 0.234, 0.212, 0.376, 0.381, 0.309, 0.190)
MALE = rig(0.475, 0.262, 0.274, 0.440, 0.446, 0.380, 0.222)
LONG_ARMS = RIG | {k: RIG[k] * 1.15 for k in ("upper_arm", "forearm")}
RIGS = [RIG, MALE, LONG_ARMS]
RIG_IDS = ["f", "m", "long_arms"]
ALL = [(e, c) for e in EXERCISES for c in poses.cases(e)]
FIXED_HAND = ("bench_side", "incline_press", "push_up", "pull_up")
JOINT = {"ankle": 27, "front_ankle": 27, "shoulder": 11, "wrist": 15, "hip": 23}


def test_224_unique_clips():
    names = [poses.clip_name(*clip) for clip in poses.clips()]
    assert len(names) == len(set(names)) == 224
    assert poses.cases("squat_side") == (
        "correct",
        "short_squat",
        "torso_lean",
        "incomplete_rise",
        "near",
        "some",
        "angled",
    )


def plane(vector, front):
    """A Blender vector back on the image: x to the right, y downwards."""
    x, y, z = vector
    return complex(x if front else -y, -z)


def names(exercise):
    """Bone suffix of the generator's sides 0 and 1."""
    return ("_l", "_r") if exercise in FRONT else ("_r", "_l")


def body(frame, rig, exercise, side):
    """Joints on the image (metres, hip centre at 0), numbered as side 0."""
    front = exercise in FRONT
    suffix = names(exercise)[side]
    bone = {k: plane(v, front) for k, v in frame["bones"].items()}
    shoulder = rig["torso"] * bone["torso"]
    hip = 0j
    if front:
        sign = 1 if side == 0 else -1
        across = bone["torso"] / abs(bone["torso"]) * 1j
        shoulder += sign * rig["shoulder_width"] / 2 * across
        hip += sign * rig["hip_width"] / 2
    p = {11: shoulder, 23: hip}
    p[13] = shoulder + rig["upper_arm"] * bone["upper_arm" + suffix]
    p[15] = p[13] + rig["forearm"] * bone["forearm" + suffix]
    p[25] = hip + rig["thigh"] * bone["thigh" + suffix]
    p[27] = p[25] + rig["shank"] * bone["shank" + suffix]
    return p


def angle(a, b, c):
    return abs(math.degrees(cmath.phase((c - b) / (a - b))))


def check_angles(exercise, case, rig):
    drawn = poses.drawn_points(exercise, case)
    frames = poses.bone_case(exercise, case, "f", rig)["frames"]
    assert len(frames) == len(drawn)
    joints = {
        "elbow": (11, 13, 15),
        "knee": (23, 25, 27),
        "hip": (11, 23, 25),
        "armpit": (23, 11, 13),
    }
    if exercise in FRONT:
        del joints["hip"]  # legs are not read from the front
    if exercise in (*FIXED_HAND, "deadlift", "shoulder_press_front", "pulldown"):
        del joints["armpit"]
    if exercise == "hip_thrust":
        del joints["elbow"], joints["armpit"]  # the arms hold the bar on the hips
    if exercise == "pulldown":
        del joints["knee"]  # it sits
    for n, (points, frame) in enumerate(zip(drawn, frames, strict=True)):
        # The crunch's knee is only the drawing's with the hip on the floor.
        lifted = exercise == "crunch" and abs(points[23] - drawn[0][23]) > 0.01
        for side in (0, 1):
            real = body(frame, rig, exercise, side)
            for name, ids in joints.items():
                if lifted and name == "knee":
                    continue
                if any(j + side not in points for j in ids):
                    continue
                want = angle(*(points[j + side] for j in ids))
                got = angle(*(real[j] for j in ids))
                assert abs(want - got) < 0.1, (exercise, case, n, side, name)
            if exercise in FIXED_HAND and 15 + side in points:
                want = points[15 + side] - points[11 + side]
                got = real[15] - real[11]
                turned = abs(math.degrees(cmath.phase(got / want)))
                assert turned < 0.1, (exercise, case, n, "hand")


@pytest.mark.parametrize("rig", RIGS, ids=RIG_IDS)
def test_directions_keep_every_joint_angle(rig):
    for exercise, case in ALL:
        check_angles(exercise, case, rig)


@pytest.mark.parametrize("rig", RIGS, ids=RIG_IDS)
def test_anchor_does_not_slide(rig):
    for exercise, case in ALL:
        data = poses.bone_case(exercise, case, "f", rig)
        front = exercise in FRONT
        drawn = poses.drawn_points(exercise, case)
        scale = rig["torso"] / abs(drawn[0][11] - drawn[0][23])
        if front:
            ends = [(p[11] + p[12] - p[23] - p[24]) / 2 for p in drawn[:1]]
            scale = rig["torso"] / abs(ends[0])
        joint = JOINT[data["anchor"]]
        sides = (0, 1) if front else (0,)
        first = None
        for points, frame in zip(drawn, data["frames"], strict=True):
            found = [body(frame, rig, exercise, s)[joint] for s in sides]
            real = plane(frame["root"], front) + sum(found) / len(sides)
            moved = sum(points[joint + s] for s in sides) / len(sides) * scale
            first = first if first is not None else real - moved
            assert abs(real - moved - first) < 0.001, (exercise, case)


def test_every_bone_has_a_unit_direction():
    bones = {"torso"} | {
        f"{bone}_{side}"
        for bone in ("upper_arm", "forearm", "thigh", "shank")
        for side in "lr"
    }
    for exercise, case in ALL:
        for frame in poses.bone_case(exercise, case, "m", RIG)["frames"]:
            assert set(frame["bones"]) == bones
            assert all(abs(math.hypot(*v) - 1) < 1e-6 for v in frame["bones"].values())


def test_side_zero_is_the_near_body_side():
    curl = poses.bone_case("curl_side", "correct", "f", RIG)
    assert curl["label"]["side"] == "right"
    first = curl["frames"][0]["bones"]["forearm_r"]
    assert any(f["bones"]["forearm_r"] != first for f in curl["frames"])

    pull = poses.bone_case("pull_up", "uneven_pull", "f", RIG)
    assert pull["label"]["side"] == "both"
    assert {r["short_side"] for r in pull["label"]["reps"]} == {"left"}

    def bend(frame, s):
        bones = frame["bones"]
        a, b = (plane(bones[f"{k}_{s}"], True) for k in ("upper_arm", "forearm"))
        return 180 - abs(math.degrees(cmath.phase(b / a)))

    # The short arm stays more open at the top of the pull.
    assert min(bend(f, "l") for f in pull["frames"]) > 10 + min(
        bend(f, "r") for f in pull["frames"]
    )


def test_knees_and_elbows_bend_the_way_a_body_does():
    """Seen from the right, whatever the body is doing: facing is the torso
    turned clockwise, the shank folds back and the forearm folds forwards."""
    for exercise, case in ALL:
        if exercise in FRONT:
            continue
        for n, frame in enumerate(poses.bone_case(exercise, case, "f", RIG)["frames"]):
            for s in "rl":
                b = {k: plane(v, False) for k, v in frame["bones"].items()}
                knee = math.degrees(cmath.phase(b[f"shank_{s}"] / b[f"thigh_{s}"]))
                elbow = math.degrees(
                    cmath.phase(b[f"forearm_{s}"] / b[f"upper_arm_{s}"])
                )
                assert knee > -1, (exercise, case, n, s, "knee", knee)
                assert elbow < 1, (exercise, case, n, s, "elbow", elbow)


def test_push_up_faces_the_floor():
    torso = poses.bone_case("push_up", "correct", "f", RIG)["frames"][0]["bones"]
    assert (plane(torso["torso"], False) * 1j).imag > 0  # facing, y downwards


def test_deadlift_keeps_the_hands_as_far_from_the_leg():  # R2
    def gap(points, hip, knee, ankle, wrist, torso):
        w = points[wrist]
        legs = (points[hip], points[knee]), (points[knee], points[ankle])
        return min(poses.to_segment(w, a, b) for a, b in legs) / torso

    for case in ("correct", "bar_away"):
        drawn = poses.drawn_points("deadlift", case)
        data = poses.bone_case("deadlift", case, "f", LONG_ARMS)
        for points, frame in zip(drawn, data["frames"], strict=True):
            real = body(frame, LONG_ARMS, "deadlift", 0)
            torso = abs(points[11] - points[23])
            want = gap(points, 23, 25, 27, 15, torso)
            got = gap(real, 23, 25, 27, 15, LONG_ARMS["torso"])
            assert abs(want - got) < 0.002, case


def test_crunch_hip_lifts_by_torsos_over_a_still_ankle():  # R3
    drawn = poses.drawn_points("crunch", "hip_lift")
    data = poses.bone_case("crunch", "hip_lift", "f", LONG_ARMS)
    torso = abs(drawn[0][11] - drawn[0][23])
    z0 = data["frames"][0]["root"][2]
    for points, frame in zip(drawn, data["frames"], strict=True):
        want = (drawn[0][23] - points[23]).imag / torso
        got = (frame["root"][2] - z0) / RIG["torso"]
        assert abs(want - got) < 0.002


def test_push_up_rests_on_its_toes():  # R4
    for rig_ in RIGS:
        for case in ("correct", "hip_sag"):
            for frame in poses.bone_case("push_up", case, "f", rig_)["frames"]:
                real = body(frame, rig_, "push_up", 0)
                assert abs((real[15] - real[27]).imag - 0.09) < 1e-6


@pytest.mark.parametrize("rig", RIGS, ids=RIG_IDS)
def test_hip_thrust_hands_hold_the_bar_in_front_of_the_hips(rig):
    for case in poses.cases("hip_thrust"):
        for frame in poses.bone_case("hip_thrust", case, "f", rig)["frames"]:
            torso = plane(frame["bones"]["torso"], False)
            for side in (0, 1):
                wrist = body(frame, rig, "hip_thrust", side)[15]
                along = (wrist / torso).real
                front = (wrist / torso).imag  # clockwise of the torso
                assert front >= 0.1, (case, side, front)
                assert abs(along) < 0.1, (case, side, along)


@pytest.mark.parametrize("rig", RIGS, ids=RIG_IDS)
def test_hip_thrust_shoulders_stay_on_the_bench(rig):
    low, high = card("hip_thrust").recognition["trunk_deg"]
    heights, upright = [], 0
    for case in poses.cases("hip_thrust"):
        for frame in poses.bone_case("hip_thrust", case, "f", rig)["frames"]:
            real = body(frame, rig, "hip_thrust", 0)
            heights.append((real[27] - real[11]).imag)  # shoulder over ankle
            trunk = abs(math.degrees(cmath.phase(real[11] / -1j)))
            assert low + 5 < trunk < high - 5, (case, trunk)
            shank = plane(frame["bones"]["shank_r"], False)
            upright += case == "correct" and abs(shank - 1j) < 1e-6
    assert max(heights) - min(heights) < 0.001
    assert upright  # the drawing's top, shank vertical, is the height kept


@pytest.mark.parametrize(
    "exercise", ["shoulder_press_front", "pull_up", "pulldown", "lateral_raise"]
)
def test_hands_stay_in_front_of_the_body(exercise):  # R5
    for frame in poses.bone_case(exercise, "correct", "f", LONG_ARMS)["frames"]:
        for side in "lr":
            depth = sum(
                -LONG_ARMS[bone] * frame["bones"][f"{bone}_{side}"][1]
                for bone in ("upper_arm", "forearm")
            )
            assert abs(depth - 0.16) < 1e-6


def test_angled_is_the_correct_set_with_the_camera_turned():
    straight = poses.bone_case("row", "correct", "m", RIG)
    angled = poses.bone_case("row", "angled", "m", RIG)
    assert angled["frames"] == straight["frames"]
    assert (straight["yaw_deg"], angled["yaw_deg"]) == (0, 15)
    assert angled["label"]["status"] is None and angled["label"]["reps"] == []
    assert card("row").exercise == angled["label"]["exercise"]


def test_a_womans_arms_hang_clear_of_her_hips():
    for exercise in poses.ARMS_BY_THE_HIPS:
        for sex, out in (("f", True), ("m", False)):
            bones = poses.bone_case(exercise, "correct", sex, RIG)["frames"][0]["bones"]
            assert (bones["upper_arm_l"][0] > 0.1) == out
            assert (bones["forearm_r"][0] < -0.1) == out
