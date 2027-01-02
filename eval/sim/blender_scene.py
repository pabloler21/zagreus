"""Animate the mannequin from a case and film it. Runs inside Blender:

blender -b -P eval/sim/blender_scene.py -- CASE.json... --out out/sim
        [--background light|dark|blue] [--frames 1,20] [--measure]

Blender axes: the body faces -Y and its left is +X.
"""

import argparse
import json
import math
import os
import sys
import time
import traceback
from pathlib import Path

import bmesh
import bpy
import numpy as np
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).parent))
import blender_body

BACKGROUNDS = {  # (world, floor)
    "light": ((0.55, 0.57, 0.6), (0.42, 0.43, 0.45)),
    "dark": ((0.05, 0.055, 0.065), (0.06, 0.062, 0.07)),
    "blue": ((0.07, 0.17, 0.38), (0.1, 0.18, 0.32)),
}
SIZE = (1280, 720)
STAGE, BODIES = {}, {}  # built once per process
SENSOR, DISTANCE, MARGIN = 36.0, 5.0, 0.08
FORWARD, DOWN = Vector((0, -1, 0)), Vector((0, 0, -1))
UP, REST_KNEE = Vector((0, 0, 1)), Vector((1, 0, 0))
SEGMENTS = {  # key: (bone, joint at its end)
    "upper_arm": ("upperarm01", "lowerarm01"),
    "forearm": ("lowerarm01", "wrist"),
    "thigh": ("upperleg01", "lowerleg01"),
    "shank": ("lowerleg01", "foot"),
}
LANDMARKS = {  # MediaPipe index of the left one; the right one follows
    11: "upperarm01",
    13: "lowerarm01",
    15: "wrist",
    23: "upperleg01",
    25: "lowerleg01",
    27: "foot",
}
# exercise: (implement, which way the palms look)
GEAR = {
    "squat_side": (None, "down"),
    "lunge": ("dumbbells", "medial"),
    "deadlift": ("barbell", "over"),
    "row": ("barbell", "over"),
    "curl_side": ("dumbbells", "under"),
    "triceps_pushdown": ("two_cables", "medial"),
    "bench_side": ("barbell", "over"),
    "incline_press": ("barbell", "over"),
    "hip_thrust": ("barbell", "over"),
    "push_up": (None, "floor"),
    "crunch": (None, "medial"),
    "leg_raise": (None, "down"),
    "shoulder_press_front": ("dumbbells", "front"),
    "lateral_raise": ("dumbbells", "raise"),
    "pull_up": ("pull_bar", "front"),
    "pulldown": ("cable", "front"),
}
LYING_ON_MAT = ("crunch", "leg_raise")


def ortho(v, axis):
    return v - axis * v.dot(axis)


def frame(direction, side):
    """A rotation matrix with x along `direction` and z towards `side`."""
    x = direction.normalized()
    z = ortho(side, x).normalized()
    return Matrix((x, z.cross(x), z)).transposed()


def turn(rest_dir, rest_side, direction, side):
    return frame(direction, side) @ frame(rest_dir, rest_side).transposed()


class Body:
    def __init__(self, sex):
        self.rig = blender_body.build(sex)
        self.objects = [self.rig, *self.rig.children]
        bones = self.rig.data.bones
        self.order = []  # parents first

        def walk(b):
            self.order.append(b.name)
            for child in b.children:
                walk(child)

        walk(bones["root"])
        self.parent = {b.name: b.parent.name if b.parent else None for b in bones}
        self.rest = {b.name: b.head_local.copy() for b in bones}
        self.basis = {b.name: b.matrix_local.to_3x3() for b in bones}
        for pb in self.rig.pose.bones:
            pb.rotation_mode = "QUATERNION"
        self.meshes = [o for o in self.rig.children if o.type == "MESH"]
        self.hand, self.feet = {}, {}
        for s, x in (("L", 1), ("R", -1)):
            wrist = self.rest[f"wrist.{s}"]
            along = self.rest[f"finger3-1.{s}"] - wrist
            across = self.rest[f"finger5-1.{s}"] - self.rest[f"finger2-1.{s}"]
            across = ortho(across, along.normalized()).normalized()
            palm = across.cross(along).normalized() * x
            grip = along * 0.85 + palm * 0.028
            self.hand[s] = (along.normalized(), palm, across, grip)
            shoe = bpy.data.objects[self.child(f"shoe.{s}")]
            co = self.coords([shoe])
            ankle = np.array(self.rest[f"foot.{s}"])
            low = co[co[:, 2] < co[:, 2].min() + 0.03]
            toe, heel = (
                low[low[:, 1].argmin()].copy(),
                low[low[:, 1].argmax()].copy(),
            )
            toe[2] = heel[2] = co[:, 2].min()
            self.feet[s] = (Vector(heel - ankle), Vector(toe - ankle))
        self.drop = -self.feet["L"][1].z  # ankle height over the sole
        arm_groups = ("upperarm", "lowerarm", "wrist", "finger", "metacarpal")
        self.not_arm = {}
        for o in self.meshes:
            if o.name.startswith("shoe"):
                continue
            ids = {g.index for g in o.vertex_groups if g.name.startswith(arm_groups)}
            self.not_arm[o.name] = np.array(
                [
                    sum(g.weight for g in v.groups if g.group in ids) < 0.3
                    for v in o.data.vertices
                ]
            )

    def child(self, prefix):
        return next(o.name for o in self.rig.children if o.name.startswith(prefix))

    def coords(self, objects):
        """World coordinates of the evaluated meshes, (N, 3)."""
        graph = bpy.context.evaluated_depsgraph_get()
        out = []
        for o in objects:
            e = o.evaluated_get(graph)
            me = e.to_mesh()
            co = np.empty(len(me.vertices) * 3, np.float32)
            me.vertices.foreach_get("co", co)
            m = np.array(e.matrix_world)
            out.append(co.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3])
            e.to_mesh_clear()
        return np.concatenate(out)

    def trunk(self):
        """Posed vertices of torso, hips, head and legs, without the arms."""
        out = []
        for o in self.meshes:
            if o.name not in self.not_arm:
                continue
            mask = self.not_arm[o.name]
            # Subsurf and the mask change the count, so read the armature alone.
            off = [m for m in o.modifiers if m.type != "ARMATURE" and m.show_viewport]
            for m in off:
                m.show_viewport = False
            bpy.context.view_layer.update()
            co = self.coords([o])
            if o.name.startswith("Human") and any(m.type == "MASK" for m in off):
                mask = mask & self.body_mask(o)
            out.append(co[mask])
            for m in off:
                m.show_viewport = True
        bpy.context.view_layer.update()
        return np.concatenate(out)

    def body_mask(self, o):
        """Only the skin: MPFB keeps helper geometry in the base mesh."""
        i = o.vertex_groups["body"].index
        return np.array([any(g.group == i for g in v.groups) for v in o.data.vertices])

    def heads(self, turns):
        """Where each bone starts when each turns by `turns` from rest."""
        head = {"root": self.rest["root"].copy()}
        full = {}
        for name in self.order:
            p = self.parent[name]
            full[name] = turns.get(name) or (full[p] if p else Matrix.Identity(3))
            if p:
                head[name] = head[p] + full[p] @ (self.rest[name] - self.rest[p])
        return head, full

    def apply(self, full, offset):
        for name in self.order:
            p, b = self.parent[name], self.basis[name]
            if name.startswith(("finger", "metacarpal")):
                continue  # set once per clip by `grip`
            parent = full[p] if p else Matrix.Identity(3)
            local = b.transposed() @ parent.transposed() @ full[name] @ b
            self.rig.pose.bones[name].rotation_quaternion = local.to_quaternion()
        self.rig.location = offset

    def grip(self, closed):
        for s in "LR":
            along, palm, _, _ = self.hand[s]
            axis = along.cross(palm).normalized()
            for finger in range(1, 6):
                bend = (55, 75, 50) if closed else (12, 18, 10)
                if finger == 1:
                    bend = (0, 25, 30) if closed else (0, 8, 8)
                for joint, angle in enumerate(bend, 1):
                    name = f"finger{finger}-{joint}.{s}"
                    b = self.basis[name]
                    rot = Matrix.Rotation(math.radians(angle), 3, axis)
                    pb = self.rig.pose.bones[name]
                    pb.rotation_quaternion = (b.transposed() @ rot @ b).to_quaternion()


class Clip:
    """The whole clip posed as numbers: bone turns, joints and hand grips."""

    def __init__(self, body, case):
        self.body, self.case = body, case
        self.exercise = case["exercise"]
        self.front = case["view"] == "front"
        self.implement, self.palm = GEAR[self.exercise]
        frames = [
            {k: Vector(v).normalized() for k, v in f["bones"].items()}
            for f in case["frames"]
        ]
        self.drawn = frames
        self.bend = self.hinges(frames)
        # A lean from the front bends the spine: pelvis, legs and feet stay.
        self.lean = self.front and any(abs(f["torso"].x) > 1e-3 for f in frames)
        self.rear, self.pitch = None, []
        self.repose(frames)
        if self.exercise == "lunge":
            self.plant_rear_foot()
        self.floor = None

    def repose(self, frames):
        """Pose every frame with these bone directions."""
        self.directions, self.tilt = [], []
        self.turns, self.full, self.head, self.offset = [], [], [], []
        for f, bones in zip(self.case["frames"], frames):
            turns = self.pose(bones, self.bend)
            head, full = self.body.heads(turns)
            hip = (head["upperleg01.L"] + head["upperleg01.R"]) / 2
            offset = Vector(f["root"]) - hip
            tilt = Matrix.Identity(3)
            if self.exercise == "pull_up":
                # The bar is fixed and level: with uneven arms the whole body
                # turns about the hands until both are on it.
                left, right = head["wrist.L"], head["wrist.R"]
                across = left - right
                tilt = Matrix.Rotation(math.atan2(across.z, across.x), 3, "Y")
                bones = {k: tilt @ v for k, v in bones.items()}
                turns = self.pose(bones, self.bend)
                head, full = self.body.heads(turns)
                offset += (left + right - head["wrist.L"] - head["wrist.R"]) / 2
            self.tilt.append(tilt)
            self.directions.append(bones)
            head = {k: v + offset for k, v in head.items()}
            self.turns.append(turns)
            self.full.append(full)
            self.head.append(head)
            self.offset.append(offset)

    def undo_perspective(self, camera):
        """Re-aim the arms that come towards a front camera.

        A nearer joint looks further from the axis. Elbow and wrist are moved so
        that in the picture they are where the drawing puts them, as if the arm
        lay at the depth of its shoulder.
        """
        rest = self.body.rest
        eye = camera.location
        frames = []
        for i, drawn in enumerate(self.drawn):
            bones = dict(drawn)
            for s, k in (("L", "l"), ("R", "r")):
                shoulder = self.head[i][f"upperarm01.{s}"]
                far = shoulder.y - eye.y
                flat, joint, near = shoulder.copy(), shoulder.copy(), 0.0
                for key in ("upper_arm", "forearm"):
                    a, b = SEGMENTS[key]
                    length = (rest[f"{b}.{s}"] - rest[f"{a}.{s}"]).length
                    way = self.tilt[i] @ drawn[f"{key}_{k}"]
                    if way.y == 0:
                        break
                    flat += Vector((way.x, 0, way.z)) * length
                    d = near - way.y * length
                    for _ in range(8):
                        end = eye.lerp(flat, (far - d) / far)
                        end.y = shoulder.y - d
                        across = (end.x - joint.x) ** 2 + (end.z - joint.z) ** 2
                        d = near + math.sqrt(max(length**2 - across, 0))
                    end = eye.lerp(flat, (far - d) / far)
                    end.y = shoulder.y - d
                    turned = self.tilt[i].transposed() @ (end - joint)
                    bones[f"{key}_{k}"] = turned.normalized()
                    joint, near = end, d
            frames.append(bones)
        self.repose(frames)

    def plant_rear_foot(self):
        """The back foot stays on its toes in one spot, heel up.

        Hip and knee angle are the drawing's; the thigh and the foot's pitch
        are solved so the ankle stays a foot's length from the toes.
        """
        body, count = self.body, len(self.head)
        rear = max("LR", key=lambda s: sum(h[f"foot.{s}"].y for h in self.head))
        k = "l" if rear == "L" else "r"
        front = "R" if rear == "L" else "L"
        floor = min(h[f"foot.{front}"].z for h in self.head[:1]) - body.drop
        toe = body.feet[rear][1]
        thigh = (
            body.rest[f"lowerleg01.{rear}"] - body.rest[f"upperleg01.{rear}"]
        ).length
        shank = (body.rest[f"foot.{rear}"] - body.rest[f"lowerleg01.{rear}"]).length
        hips = np.array([h[f"upperleg01.{rear}"].yz for h in self.head])
        legs = np.array(
            [
                thigh * np.array(f[f"thigh_{k}"].yz)
                + shank * np.array(f[f"shank_{k}"].yz)
                for f in self.drawn
            ]
        )
        reach = np.linalg.norm(legs, axis=1)
        pitches = np.radians(np.arange(20, 100.25, 0.25))
        # The ankle for each pitch, from a toe tip at y = 0 on the floor.
        ankles = np.stack(
            [
                -(toe.y * np.cos(pitches) - toe.z * np.sin(pitches)),
                floor - (toe.y * np.sin(pitches) + toe.z * np.cos(pitches)),
            ],
            axis=1,
        )

        def errors(y):
            gap = hips[:, None] - (ankles + (y, 0))[None]
            return np.abs(np.linalg.norm(gap, axis=2) - reach[:, None])

        spots = hips[:, 0].mean() + np.arange(0, 1.0, 0.005)
        worst = np.array([errors(y).min(axis=1).max() for y in spots])
        good = spots[worst <= max(worst.min(), 0.002)]
        spot = float(good[len(good) // 2])
        best = errors(spot).argmin(axis=1)
        print(f"REAR {self.case['clip']} misses {1000 * worst.min():.1f} mm")
        frames = []
        for i in range(count):
            hip = Vector(hips[i])
            ankle = Vector(ankles[best[i]] + (spot, 0))
            line = ankle - hip
            far = min(reach[i], thigh + shank)
            cos = (thigh**2 + far**2 - shank**2) / (2 * thigh * far)
            bend = math.acos(max(-1, min(1, cos)))
            d1, d2 = (self.drawn[i][f"{n}_{k}"].yz for n in ("thigh", "shank"))
            # The knee folds the way the drawing folds it.
            side = -math.copysign(1, d1.cross(d2))
            upper = Matrix.Rotation(side * bend, 2) @ line.normalized()
            lower = (line - upper * thigh).normalized()
            bones = dict(self.drawn[i])
            bones[f"thigh_{k}"] = Vector((0, upper.x, upper.y))
            bones[f"shank_{k}"] = Vector((0, lower.x, lower.y))
            frames.append(bones)
        self.drawn = frames
        self.rear, self.pitch = rear, [float(pitches[b]) for b in best]
        self.repose(frames)

    def rest_feet(self, floor):
        """Move the shanks so both ankles are a sole above the floor."""
        frames = [dict(f) for f in self.drawn]
        for i, bones in enumerate(frames):
            for s, k in (("L", "l"), ("R", "r")):
                knee, ankle = (self.head[i][f"{n}.{s}"] for n in ("lowerleg01", "foot"))
                down = (floor + self.body.drop - knee.z) / (ankle - knee).length
                down = max(-1, min(1, down))
                out = math.copysign(math.sqrt(1 - down**2), bones[f"shank_{k}"].y)
                bones[f"shank_{k}"] = Vector((0, out, down))
        self.drawn = frames
        self.repose(frames)

    def limb(self, bones, key, s):
        return bones[f"{key}_{'l' if s == 'L' else 'r'}"]

    def hinges(self, frames):
        """Per limb, the axis it mostly flexes around in this clip."""
        out = {}
        for s in "LR":
            for first, second in (("upper_arm", "forearm"), ("thigh", "shank")):
                total = Vector()
                for bones in frames:
                    total += self.limb(bones, first, s).cross(
                        self.limb(bones, second, s)
                    )
                out[first, s] = total.normalized() if total.length > 0.5 else None
        return out

    def pose(self, bones, hinges):
        rest = self.body.rest

        def middle(name):
            return (rest[f"{name}.L"] + rest[f"{name}.R"]) / 2

        hips = middle("upperleg01")
        spine = middle("upperarm01") - hips
        target = bones["torso"]
        # Rigid, in the sagittal plane (side views) or the frontal one.
        if self.front:
            angle = math.atan2(target.x, target.z) - math.atan2(spine.x, spine.z)
            axis = "Y"
        else:
            angle = math.atan2(-target.y, target.z) - math.atan2(-spine.y, spine.z)
            axis = "X"
        angle = math.remainder(angle, math.tau)
        bone = "root"
        if self.lean:
            # Turned about the base of the spine, not about the hips' middle.
            bone = "spine05"
            low = rest[bone] - hips
            for _ in range(4):
                line = low + Matrix.Rotation(angle, 3, axis) @ (spine - low)
                angle += math.atan2(target.x, target.z) - math.atan2(line.x, line.z)
        torso = Matrix.Rotation(angle, 3, axis)
        turns = {bone: torso}
        # Leaning while upright, the gaze stays a bit up.
        if not self.front and abs(angle) < math.radians(75):
            turns["neck01"] = Matrix.Rotation(angle * 0.6, 3, "X")
        for s, x in (("L", 1), ("R", -1)):
            for first, second in (("upper_arm", "forearm"), ("thigh", "shank")):
                (a, b), (_, c) = SEGMENTS[first], SEGMENTS[second]
                r1 = rest[f"{b}.{s}"] - rest[f"{a}.{s}"]
                r2 = rest[f"{c}.{s}"] - rest[f"{b}.{s}"]
                d1 = self.limb(bones, first, s)
                d2 = self.limb(bones, second, s)
                rest_hinge = r1.cross(r2) if first == "upper_arm" else REST_KNEE
                rest_hinge = rest_hinge.normalized()
                hinge = hinges[first, s]
                if hinge is None:
                    swing = (torso @ r1).rotation_difference(d1).to_matrix()
                    hinge = swing @ torso @ rest_hinge
                side = d1.cross(d2) + hinge * 0.06
                turns[f"{a}.{s}"] = turn(r1, rest_hinge, d1, side)
                turns[f"{b}.{s}"] = turn(r2, rest_hinge, d2, side)
            self.hand_turn(turns, bones, torso, s, x)
        return turns

    def palm_way(self, d1, d2, hand, x):
        if self.palm in ("over", "under"):
            flex = d1.cross(d2)
            flex = flex if flex.length > 0.15 else Vector((-1, 0, 0))
            way = flex.cross(hand)
            # Hanging straight: overhand looks back, underhand forwards.
            if d1.cross(d2).length <= 0.15:
                way = -FORWARD
            return way if self.palm == "under" else -way
        if self.palm == "front":
            return FORWARD
        if self.palm == "medial":
            return Vector((-x, 0, 0))
        if self.palm == "raise":
            return Vector((x * hand.z, 0, -x * hand.x))
        return DOWN

    def hand_turn(self, turns, bones, torso, s, x):
        along, palm, _, _ = self.body.hand[s]
        d1 = self.limb(bones, "upper_arm", s)
        d2 = self.limb(bones, "forearm", s)
        # On a fixed support the hand stays put and the wrist bends.
        hand = {"push_up": FORWARD, "pull_up": UP}.get(self.exercise, d2)
        way = ortho(self.palm_way(d1, d2, hand, x), hand)
        if way.length < 0.1:
            way = ortho(torso @ palm, hand)
        turns[f"wrist.{s}"] = turn(along, palm, hand, way)
        # Half of the pronation goes to the lower forearm, so the wrist does
        # not pinch. It turns around the line to the wrist, which stays put.
        fore = turns[f"lowerarm01.{s}"]
        axis = (
            fore @ (self.body.rest[f"wrist.{s}"] - self.body.rest[f"lowerarm02.{s}"])
        ).normalized()
        now, want = ortho(fore @ palm, axis), ortho(way, axis)
        if now.length > 0.1 and want.length > 0.1:
            angle = math.atan2(now.cross(want).dot(axis), now.dot(want))
            turns[f"lowerarm02.{s}"] = Matrix.Rotation(angle * 0.6, 3, axis) @ fore

    def pose_feet(self):
        """Flat under weight, on the toes when the heel is up, loose in the air."""
        for i, turns in enumerate(self.turns):
            for s in "LR":
                if self.exercise in ("leg_raise", "pull_up"):
                    # Loose: follows the shank, toes a bit down.
                    pitch = Matrix.Rotation(math.radians(20), 3, "X")
                    foot = turns[f"lowerleg01.{s}"] @ pitch
                else:
                    foot = Matrix.Identity(3)
                    mine = self.head[i][f"foot.{s}"]
                    if s == self.rear:
                        foot = Matrix.Rotation(self.pitch[i], 3, "X")
                    elif self.exercise == "push_up":
                        toe = self.body.feet[s][1]
                        height = self.floor - mine.z

                        def gap(deg, toe=toe, height=height):
                            a = math.radians(deg)
                            return abs(
                                toe.y * math.sin(a) + toe.z * math.cos(a) - height
                            )

                        pitch = math.radians(min(range(91), key=gap))
                        foot = Matrix.Rotation(pitch, 3, "X")
                turns[f"foot.{s}"] = foot
                head, full = self.body.heads(turns)
            self.full[i] = full
            self.head[i] = {k: v + self.offset[i] for k, v in head.items()}

    def apply(self, i):
        self.body.apply(self.full[i], self.offset[i])

    def grips(self, i):
        """Centre of each palm and the line of its knuckles."""
        out = {}
        for s in "LR":
            _, _, across, grip = self.body.hand[s]
            turned = self.full[i][f"wrist.{s}"]
            out[s] = (self.head[i][f"wrist.{s}"] + turned @ grip, turned @ across)
        return out

    def points(self, i):
        """The landmarks of the contract, in the world."""
        head = self.head[i]
        out = {}
        for index, name in LANDMARKS.items():
            out[index], out[index + 1] = head[f"{name}.L"], head[f"{name}.R"]
        for s, k in (("L", 0), ("R", 1)):
            heel, toe = self.body.feet[s]
            foot = self.full[i][f"foot.{s}"]
            out[29 + k] = head[f"foot.{s}"] + foot @ heel
            out[31 + k] = head[f"foot.{s}"] + foot @ toe
        return out


# --- Implements and supports -------------------------------------------------


def add(name, build, color, rough=0.45):
    bm = bmesh.new()
    build(bm)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    me.materials.append(blender_body.material(name, color, rough))
    return o


def cylinder(radius, length, z=0.0):
    return lambda bm: bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        segments=24,
        radius1=radius,
        radius2=radius,
        depth=length,
        matrix=Matrix.Translation((0, 0, z)),
    )


def stack(*builders):
    return lambda bm: [b(bm) for b in builders]


def box(size):
    def build(bm):
        bmesh.ops.create_cube(bm, size=1, matrix=Matrix.Diagonal((*size, 1)))

    return build


def place(o, centre, axis):
    """Lay the object's Z along `axis`."""
    rot = Vector((0, 0, 1)).rotation_difference(axis).to_matrix().to_4x4()
    o.matrix_world = Matrix.Translation(centre) @ rot


STEEL, IRON, PAD, FRAME = (
    (0.5, 0.5, 0.52),
    (0.015, 0.015, 0.017),
    (0.05, 0.012, 0.01),
    (0.03, 0.03, 0.035),
)


def rod(a, b, radius, name="frame", color=FRAME):
    o = add(name, cylinder(radius, (b - a).length), color)
    place(o, (a + b) / 2, b - a)
    return o


def slab(size, centre, rot=None, name="pad", color=PAD):
    o = add(name, box(size), color, 0.7)
    rot = rot.to_4x4() if rot else Matrix.Identity(4)
    o.matrix_world = Matrix.Translation(centre) @ rot
    return o


class Gear:
    """Everything that is not the body: held things move, supports do not."""

    def __init__(self, clip):
        self.clip, self.moving, self.fixed, self.framed = clip, [], [], []
        self.cords = []
        exercise = clip.exercise
        grips = [clip.grips(i) for i in range(len(clip.head))]
        clip.apply(0)
        bpy.context.view_layer.update()
        self.floor_level()
        if exercise == "crunch":
            clip.rest_feet(clip.floor)
        clip.pose_feet()
        self.grips = grips
        getattr(self, clip.implement or "nothing")()
        support = getattr(self, f"support_{exercise}", None)
        if support:
            clip.apply(0)
            bpy.context.view_layer.update()
            support()

    def floor_level(self):
        clip, body = self.clip, self.clip.body
        exercise = clip.exercise
        ankles = [clip.head[0][f"foot.{s}"].z for s in "LR"]
        if exercise == "push_up":
            wrist = min(clip.head[0][f"wrist.{s}"].z for s in "LR")
            clip.floor = wrist - 0.04
        elif exercise in (*LYING_ON_MAT, "pull_up"):
            low = []
            for i in range(0, len(clip.head), 5):
                clip.apply(i)
                bpy.context.view_layer.update()
                low.append(body.coords(body.meshes)[:, 2].min())
            clip.floor = min(low) - (0.35 if exercise == "pull_up" else 0)
            clip.apply(0)
        else:
            clip.floor = min(ankles) - body.drop

    def remove(self):
        for obj in [o for o, _ in self.moving] + self.fixed:
            me = obj.data
            bpy.data.objects.remove(obj)
            bpy.data.meshes.remove(me)

    def nothing(self):
        pass

    def hands(self, i):
        (a, _), (b, _) = self.grips[i]["L"], self.grips[i]["R"]
        return (a + b) / 2, (a - b).normalized(), (a - b).length

    def held(self, obj, pose):
        self.moving.append((obj, pose))
        self.framed.append(obj)

    def bar_pose(self, i):
        centre, axis, _ = self.hands(i)
        return centre, axis

    def barbell(self):
        plates = (cylinder(0.1, 0.045, z) for z in (-0.64, 0.64))
        self.held(add("bar", cylinder(0.0135, 1.5), STEEL, 0.25), self.bar_pose)
        self.held(add("plates", stack(*plates), IRON), self.bar_pose)

    def dumbbells(self):
        # Shorter ones where the hands meet over the head.
        half = (
            0.065
            if self.clip.front and self.clip.exercise != "lateral_raise"
            else 0.085
        )
        for s, x in (("L", 1), ("R", -1)):

            def pose(i, s=s, x=x):
                centre, axis = self.grips[i][s]
                if half < 0.085:
                    # Halfway to level, and slid outwards in the hand when the
                    # two would collide.
                    axis = (
                        axis + Vector((math.copysign(1, axis.x), 0, 0))
                    ).normalized()
                    short = max(0, 2 * half + 0.07 - self.hands(i)[2])
                    centre = centre + Vector((x * short / 2, 0, 0))
                return centre, axis

            width = 0.035 if half < 0.085 else 0.04
            ends = (cylinder(0.048, width, z) for z in (-half, half))
            self.held(add("handle", cylinder(0.014, 2 * half), STEEL, 0.25), pose)
            self.held(add("ends", stack(*ends), IRON), pose)

    def pull_bar(self):
        centre, axis, _ = self.hands(0)
        a, b = centre - axis * 0.75, centre + axis * 0.75
        self.fixed.append(rod(a, b, 0.0165, "bar", STEEL))
        self.framed.append(self.fixed[-1])
        for end in (a, b):
            foot = Vector((end.x, end.y, self.clip.floor))
            self.fixed.append(rod(foot, end + Vector((0, 0, 0.05)), 0.03))

    def cable(self):
        width = max(self.hands(i)[2] for i in range(len(self.grips)))
        length = width + (0.3 if self.clip.front else 0.08)
        self.held(add("bar", cylinder(0.0135, length), STEEL, 0.25), self.bar_pose)
        centres = [self.hands(i)[0] for i in range(len(self.grips))]
        top = max(c.z for c in centres) + 0.45
        first = centres[0]
        # Above the hands, a little away from the head.
        pulley = Vector((0, min(c.y for c in centres) - 0.05, top))
        self.cord(0.005, lambda i: (self.hands(i)[0], pulley))
        # The column stands behind the person, out of the way of the joints.
        x = 0 if self.clip.front else 0.55
        y = 0.7 if self.clip.front else first.y - 0.25
        self.wheel(pulley)
        self.tower(pulley, x, y)

    def two_cables(self):
        """A handle and a cable for each hand, beside the body: a bar would
        cross the legs and a rope's knot would sit inside them."""
        heads = [h["head"] for h in self.clip.head]
        top = max(h.z for h in heads) + 0.35
        # Far enough forward for the cables to pass in front of every face.
        ahead = min(h.y for h in heads) - 0.2
        for i, head in enumerate(heads):
            hand = self.hands(i)[0]
            if head.z > hand.z:
                slope = (top - hand.z) / (head.z - hand.z)
                ahead = min(ahead, hand.y + (head.y - 0.2 - hand.y) * slope)
        for s in "LR":
            pulley = Vector((self.grips[0][s][0].x, ahead, top))
            handle = add("handle", cylinder(0.016, 0.13), IRON)
            self.held(handle, lambda i, s=s: self.grips[i][s])
            self.cord(0.005, lambda i, s=s, p=pulley: (self.grips[i][s][0], p))
            self.wheel(pulley)
        self.tower(Vector((0, ahead, top)), 0.55, ahead - 0.05)

    def cord(self, radius, ends):
        obj = add("cord", cylinder(radius, 1), IRON)
        self.cords.append((obj, ends))
        self.moving.append((obj, None))

    def wheel(self, pulley):
        half = Vector((0.04, 0, 0))
        self.fixed.append(rod(pulley - half, pulley + half, 0.05))

    def tower(self, pulley, x, y):
        """A column and the arm from it to over the pulleys."""
        top = pulley.z
        high = Vector((x, y, top + 0.05))
        self.fixed.append(rod(Vector((x, y, self.clip.floor)), high, 0.035))
        self.fixed.append(rod(high, pulley + Vector((-0.25 * (x > 0), 0, 0.05)), 0.025))

    def update(self, i):
        for obj, pose in self.moving:
            if pose:
                place(obj, *pose(i))
        for obj, ends in self.cords:
            a, b = ends(i)
            place(obj, (a + b) / 2, b - a)
            obj.scale = (1, 1, (b - a).length)

    def legs(self, x, y, top):
        floor = self.clip.floor
        self.fixed.append(
            rod(Vector((x, y, floor)), Vector((x, y, top)), 0.025, "leg", FRAME)
        )

    def pad(self, centre_y, length, top, width=0.27):
        self.fixed.append(
            slab((width, length, 0.07), Vector((0, centre_y, top - 0.035)))
        )
        self.framed.append(self.fixed[-1])
        for y in (centre_y - length * 0.4, centre_y + length * 0.4):
            self.legs(0, y, top - 0.05)

    def under(self, low, high, half=0.12):
        """Lowest point of the trunk between two values of y."""
        co = self.trunk
        inside = (co[:, 1] > low) & (co[:, 1] < high) & (abs(co[:, 0]) < half)
        return float(co[inside, 2].min())

    def joints_y(self):
        head = self.clip.head[0]
        return head["upperleg01.L"].y, head["upperarm01.L"].y

    def back_pad(self, start, length):
        """A pad along the torso, from `start` metres past the hips."""
        head = self.clip.head[0]
        hip = (head["upperleg01.L"] + head["upperleg01.R"]) / 2
        shoulder = (head["upperarm01.L"] + head["upperarm01.R"]) / 2
        up = (shoulder - hip).normalized()
        back = Vector((0, -up.z, up.y))
        back = back if back.z < 0 else -back  # out of the back, downwards
        rel = self.trunk - np.array(hip)
        along, out = rel @ np.array(up), rel @ np.array(back)
        inside = (along > 0) & (along < 0.6) & (abs(self.trunk[:, 0]) < 0.12)
        depth = float(np.percentile(out[inside], 99.5)) - 0.008
        centre = hip + up * (start + length / 2) + back * (depth + 0.035)
        rot = Matrix((Vector((1, 0, 0)), up, Vector((1, 0, 0)).cross(up))).transposed()
        self.fixed.append(slab((0.27, length, 0.07), centre, rot))
        self.framed.append(self.fixed[-1])
        return hip, up, centre

    def support_bench_side(self):
        """Flat, halfway between how low the buttocks and the upper back reach."""
        self.trunk = self.clip.body.trunk()
        hip, shoulder = self.joints_y()
        way = math.copysign(1, shoulder - hip)
        low = [self.under(y - 0.1, y + 0.1) for y in (hip, shoulder)]
        start, end = hip - way * 0.12, shoulder + way * 0.36
        self.pad((start + end) / 2, abs(end - start), sum(low) / 2 + 0.01)

    def support_incline_press(self):
        self.trunk = self.clip.body.trunk()
        hip, up, centre = self.back_pad(0.08, 0.75)
        self.legs(0, centre.y, centre.z - 0.05)
        seat = self.under(hip.y - 0.13, hip.y + 0.13) + 0.012
        self.pad(hip.y - math.copysign(0.07, up.y), 0.3, seat)

    def support_hip_thrust(self):
        """A bench across, under the shoulder blades, touching at the top.

        Close to the shoulder joint, which keeps its height while the torso
        turns about it.
        """
        flattest = min(
            range(len(self.clip.head)),
            key=lambda i: abs(
                self.clip.head[i]["upperarm01.L"].z
                - self.clip.head[i]["upperleg01.L"].z
            ),
        )
        self.clip.apply(flattest)
        bpy.context.view_layer.update()
        self.trunk = self.clip.body.trunk()
        head = self.clip.head[flattest]
        hip, shoulder = head["upperleg01.L"].y, head["upperarm01.L"].y
        way = math.copysign(1, shoulder - hip)
        # Deeper towards the hips when the shoulders rest far from where they end.
        rest = self.clip.head[0]["upperarm01.L"].y
        near = way * min(way * shoulder - 0.06, way * rest + 0.05)
        lows = (near, shoulder + way * 0.14)
        top = self.under(min(lows), max(lows)) + 0.01
        self.fixed.append(
            slab(
                (1.0, abs(lows[1] - near), 0.09),
                Vector((0, sum(lows) / 2, top - 0.045)),
            )
        )
        self.framed.append(self.fixed[-1])
        for x in (-0.44, 0.44):
            self.legs(x, sum(lows) / 2, top - 0.05)

    def support_mat(self):
        co = self.clip.body.coords(self.clip.body.meshes)
        low, high = co[:, 1].min() - 0.08, co[:, 1].max() + 0.08
        self.fixed.append(
            slab(
                (0.68, high - low, 0.03),
                Vector((0, (low + high) / 2, self.clip.floor - 0.015)),
                name="mat",
                color=(0.03, 0.12, 0.14),
            )
        )
        self.framed.append(self.fixed[-1])
        self.clip.floor -= 0.03

    support_crunch = support_leg_raise = support_mat

    def support_pulldown(self):
        self.trunk = self.clip.body.trunk()
        hip = self.clip.head[0]["upperleg01.L"]
        top = self.under(hip.y - 0.1, hip.y + 0.1, 0.2) + 0.015
        self.pad(hip.y - 0.03, 0.3, top, 0.42)


# --- Camera, render and truth -------------------------------------------------


def stage(background):
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x, scene.render.resolution_y = SIZE
    scene.render.resolution_percentage = 100
    scene.render.fps, scene.render.fps_base = 15, 1
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.exposure = -0.25
    scene.eevee.taa_render_samples = 12
    world_color, floor_color = BACKGROUNDS[background]
    world = scene.world or bpy.data.worlds.new("world")
    scene.world = world
    world.use_nodes = True
    node = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    node.inputs[0].default_value = (*world_color, 1)
    node.inputs[1].default_value = 0.7
    floor = add(
        "floor", lambda bm: bmesh.ops.create_grid(bm, size=30), floor_color, 0.9
    )
    lights = []
    for location, energy, size in (
        ((-2.5, -3.5, 3.6), 190, 2),
        ((3, -2, 2.4), 70, 2.5),
        ((1, 3.5, 3.2), 150, 1.5),
        ((-3.5, 0.5, 2.0), 80, 2),
    ):
        data = bpy.data.lights.new("light", "AREA")
        data.energy, data.size = energy, size
        light = bpy.data.objects.new("light", data)
        scene.collection.objects.link(light)
        light.location = location
        aim = Vector((0, 0, 1)) - Vector(location)
        light.rotation_euler = aim.to_track_quat("-Z", "Y").to_euler()
        lights.append(light)
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    scene.collection.objects.link(camera)
    camera.data.sensor_width, camera.data.sensor_fit = SENSOR, "HORIZONTAL"
    scene.camera = camera
    return floor, camera


def frame_camera(camera, clip, gear, yaw_deg):
    """One fixed framing per clip that holds the body and gear in every frame."""
    cloud = []
    body = clip.body
    n = len(clip.head)
    for i in {*range(0, n, 4), n - 1}:
        clip.apply(i)
        gear.update(i)
        bpy.context.view_layer.update()
        cloud.append(body.coords(body.meshes))
        for o in gear.framed:
            m = np.array(o.matrix_world)
            corners = np.array(o.bound_box)
            cloud.append(corners @ m[:3, :3].T + m[:3, 3])
    cloud = np.concatenate(cloud)
    target = (cloud.max(axis=0) + cloud.min(axis=0)) / 2
    yaw = math.radians(yaw_deg)
    toward = Vector((0, -1, 0)) if clip.front else Vector((-1, 0, 0))
    toward = Matrix.Rotation(yaw, 3, "Z") @ toward
    right = np.array(Vector((0, 0, 1)).cross(toward))
    toward = np.array(toward)
    # Aim so the picture is centred in spite of the perspective.
    for _ in range(4):
        rel = cloud - target
        depth = DISTANCE - rel @ toward
        x, y = rel @ right / depth, rel[:, 2] / depth
        target += right * (x.max() + x.min()) / 2 * DISTANCE
        target[2] += (y.max() + y.min()) / 2 * DISTANCE
    rel = cloud - target
    depth = DISTANCE - rel @ toward
    half_x = np.abs(rel @ right / depth).max()
    half_y = np.abs(rel[:, 2] / depth).max() * SIZE[0] / SIZE[1]
    camera.data.lens = SENSOR / 2 * (1 - 2 * MARGIN) / max(half_x, half_y)
    camera.location = Vector(target + toward * DISTANCE)
    camera.rotation_euler = Vector(-toward).to_track_quat("-Z", "Y").to_euler()


def check(clip, camera, i):
    """The posed skeleton matches the case, and every landmark is in the picture."""
    rig = clip.body.rig
    at = {b.name: rig.matrix_world @ b.head for b in rig.pose.bones}

    def flat(v):
        return Vector((v.x, v.z)) if clip.front else Vector((v.y, v.z))

    def middle(name):
        return (at[f"{name}.L"] + at[f"{name}.R"]) / 2

    real = {"torso": middle("upperarm01") - middle("upperleg01")}
    for s, k in (("L", "l"), ("R", "r")):
        for key, (a, b) in SEGMENTS.items():
            real[f"{key}_{k}"] = at[f"{b}.{s}"] - at[f"{a}.{s}"]
    for key, wanted in clip.directions[i].items():
        want, got = flat(wanted), flat(real[key])
        if want.length > 0.2 and abs(math.degrees(want.angle_signed(got))) > 0.5:
            off = math.degrees(want.angle_signed(got))
            raise ValueError(f"frame {i}: {key} is {off:.1f} deg off")
    bpy.context.view_layer.update()
    out = {}
    for index, p in clip.points(i).items():
        v = world_to_camera_view(bpy.context.scene, camera, p)
        if not (0 <= v.x <= 1 and 0 <= v.y <= 1 and v.z > 0):
            raise ValueError(f"frame {i}: landmark {index} out of the picture")
        # From the side the far (left, odd) joints count less, so the engine
        # reads the near side.
        seen = 1 if clip.front or index % 2 == 0 else 0.8
        out[index] = [round(v.x, 5), round(1 - v.y, 5), 0, seen]
    return [out.get(j, [0, 0, 0, 0]) for j in range(33)]


def render(case_path, out_dir, background="light", frames=None):
    """Film one case, or only the stills of `frames` (0-based)."""
    case = json.loads(Path(case_path).read_text(encoding="utf-8"))
    out, clip_name = Path(out_dir).resolve(), case["clip"]
    floor, camera = stage_once(background)
    bodies = BODIES
    sex = case["sex"]
    if sex not in bodies:
        bodies[sex] = Body(sex)
    for key, body in bodies.items():
        for o in body.objects:
            o.hide_render = key != sex or o == body.rig
            o.hide_viewport = key != sex
    body = bodies[sex]
    clip = Clip(body, case)
    body.grip(clip.implement is not None)
    gear = Gear(clip)
    floor.location.z = clip.floor
    if clip.front:
        # The camera axis moves a little with the arms, hence twice. The angled
        # view films the same movement, corrected for the camera straight ahead.
        for _ in range(2):
            frame_camera(camera, clip, gear, 0)
            clip.undo_perspective(camera)
            gear.remove()
            gear = Gear(clip)
    frame_camera(camera, clip, gear, case["yaw_deg"])
    scene = bpy.context.scene
    count = len(case["frames"])

    def show(scene, *_):
        i = scene.frame_current - 1
        clip.apply(i)
        gear.update(i)

    try:
        truth = []
        for i in range(count):
            clip.apply(i)
            bpy.context.view_layer.update()
            truth.append(check(clip, camera, i))
        write_truth(out, clip_name, truth)
        settings = scene.render.image_settings
        if frames is not None:
            settings.media_type = "IMAGE"
            settings.file_format = "PNG"
            for n in frames:
                i = n % count
                scene.frame_set(i + 1)
                show(scene)
                scene.render.filepath = str(out / "stills" / f"{clip_name}_{n}.png")
                bpy.ops.render.render(write_still=True)
            return
        settings.media_type = "VIDEO"
        settings.file_format = "FFMPEG"
        ffmpeg = scene.render.ffmpeg
        ffmpeg.format, ffmpeg.codec, ffmpeg.audio_codec = "MPEG4", "H264", "NONE"
        ffmpeg.constant_rate_factor = "HIGH"
        ffmpeg.gopsize, ffmpeg.max_b_frames, ffmpeg.use_max_b_frames = 15, 0, True
        part = out / "videos" / f"{clip_name}.part.mp4"
        part.parent.mkdir(parents=True, exist_ok=True)
        scene.render.filepath = str(part)
        scene.frame_start, scene.frame_end = 1, count
        bpy.app.handlers.frame_change_pre.append(show)
        try:
            bpy.ops.render.render(animation=True)
        finally:
            bpy.app.handlers.frame_change_pre.remove(show)
        os.replace(part, out / "videos" / f"{clip_name}.mp4")
    finally:
        gear.remove()


def write_truth(out, clip_name, landmarks):
    data = {
        "schema": 1,
        "video": f"{clip_name}.mp4",
        "width": SIZE[0],
        "height": SIZE[1],
        "duration_ms": round(len(landmarks) * 1000 / 15),
        "frames": [
            {"t_ms": round(i * 1000 / 15), "landmarks": lm}
            for i, lm in enumerate(landmarks)
        ],
    }
    path = out / "truth" / f"{clip_name}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")


def stage_once(background):
    if not STAGE:
        STAGE[background] = stage(background)
    if background not in STAGE:
        raise ValueError("one background per process")
    return STAGE[background]


def measure(out_dir):
    out = Path(out_dir).resolve()
    out.mkdir(parents=True, exist_ok=True)
    for sex in "fm":
        rig = blender_body.build(sex)
        data = blender_body.measurements(rig)
        (out / f"rig_{sex}.json").write_text(json.dumps(data, indent=2), "utf-8")
        print("MEASURED", sex, data)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cases", nargs="*")
    parser.add_argument("--out", default="out/sim")
    parser.add_argument("--background", choices=BACKGROUNDS, default="light")
    parser.add_argument("--frames", type=lambda s: [int(n) for n in s.split(",")])
    parser.add_argument("--measure", action="store_true")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1 :])
    if args.measure:
        stage(args.background)
        measure(args.out)
    failed = []
    for path in args.cases:
        start = time.perf_counter()
        try:
            render(path, args.out, args.background, args.frames)
        except (ValueError, RuntimeError, KeyError, OSError) as error:
            traceback.print_exc()
            failed.append(f"{Path(path).stem}: {error}")
            continue
        print(f"DONE {Path(path).stem} {time.perf_counter() - start:.1f}s", flush=True)
    for line in failed:
        print("FAILED", line)
    sys.exit(1 if failed else 0)


if __name__ == "__main__" and "--" in sys.argv:
    main()
