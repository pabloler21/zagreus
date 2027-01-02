"""The clothed grey mannequin (MPFB), built inside Blender."""

import bmesh
import bpy
from bl_ext.user_default.mpfb.services.humanservice import HumanService
from bl_ext.user_default.mpfb.services.targetservice import TargetService
from mathutils import Matrix, Vector

LOOKS = {
    "f": {
        "gender": 0.0,
        "muscle": 0.65,
        "weight": 0.47,
        "height": 0.52,
        "cupsize": 0.4,
    },
    "m": {"gender": 1.0, "muscle": 0.7, "weight": 0.5, "height": 0.55},
}
SKIN, TOP, BOTTOM, SHOE = (
    (0.52, 0.53, 0.55),
    (0.035, 0.08, 0.17),
    (0.02, 0.022, 0.028),
    (0.12, 0.12, 0.12),
)


def material(name, color, rough=0.7):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    shader = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Roughness"].default_value = rough
    shader.inputs["Base Color"].default_value = (*color, 1)
    return m


def group(body, name):
    i = body.vertex_groups[name].index
    return {v.index for v in body.data.vertices if any(g.group == i for g in v.groups)}


def smooth(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    for p in obj.data.polygons:
        p.use_smooth = True
        p.material_index = 0


def garment(body, name, keep, marked, mat, grow, cuts):
    """A copy of some vertices of the body, with straight hems.

    A cut is (point, normal, which): what lies past the plane is removed, among
    the vertices `which(co, is_marked)` picks.
    """
    o = body.copy()
    o.data, o.name = body.data.copy(), name
    bpy.context.collection.objects.link(o)
    for m in [m for m in o.modifiers if m.type != "ARMATURE"]:
        o.modifiers.remove(m)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    tag = bm.verts.layers.int.new("marked")
    bm.verts.ensure_lookup_table()
    for v in bm.verts:
        v[tag] = v.index in marked
    bmesh.ops.delete(
        bm, geom=[v for v in bm.verts if v.index not in keep], context="VERTS"
    )
    for point, normal, which in cuts:
        inside = {v for v in bm.verts if which(v.co, v[tag])}
        edges = [e for e in bm.edges if inside.issuperset(e.verts)]
        faces = [f for f in bm.faces if inside.issuperset(f.verts)]
        bmesh.ops.bisect_plane(
            bm,
            geom=[*inside, *edges, *faces],
            plane_co=point,
            plane_no=normal,
            clear_outer=True,
        )
    bm.normal_update()
    for v in bm.verts:
        v.co += v.normal * grow
    bm.to_mesh(o.data)
    bm.free()
    smooth(o, mat)
    o.modifiers.new("s", "SUBSURF").render_levels = 1


def shoe(rig, points, side):
    bm = bmesh.new()
    for c in points:
        bm.verts.new(c)
    bmesh.ops.convex_hull(bm, input=bm.verts)
    bmesh.ops.delete(
        bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS"
    )
    me = bpy.data.meshes.new("shoe")
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(f"shoe.{side}", me)
    bpy.context.collection.objects.link(o)
    r = o.modifiers.new("r", "REMESH")
    r.mode, r.voxel_size, r.use_smooth_shade = "VOXEL", 0.007, True
    o.modifiers.new("m", "SMOOTH").iterations = 8
    d = o.modifiers.new("d", "DISPLACE")
    d.strength, d.mid_level = 0.007, 0
    me.materials.append(material("shoe", SHOE))
    # Remesh drops vertex weights, so the shoe hangs from the bone instead.
    bone = rig.data.bones[f"foot.{side}"]
    o.parent, o.parent_type, o.parent_bone = rig, "BONE", bone.name
    o.matrix_parent_inverse = (
        bone.matrix_local @ Matrix.Translation((0, bone.length, 0))
    ).inverted()


def build(sex):
    """The armature; the body, clothes and shoes are its children."""
    macro = TargetService.get_default_macro_info_dict()
    macro.update(age=0.5, **LOOKS[sex])
    body = HumanService.create_human(macro_detail_dict=macro)
    rig = HumanService.add_builtin_rig(body, "default")
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    bpy.ops.object.shape_key_remove(all=True, apply_mix=True)

    head = {b.name: b.head_local.copy() for b in rig.data.bones}
    co = [v.co.copy() for v in body.data.vertices]
    knee, ankle = head["lowerleg01.L"].z, head["foot.L"].z
    waist, neck = head["upperleg01.L"].z + 0.10, head["neck01"].z
    leg_end = ankle + 0.07 if sex == "f" else knee + 0.06
    sleeve = 0.35 if sex == "f" else 0.55  # of the upper arm
    arm_groups = {
        g.index
        for g in body.vertex_groups
        if g.name.startswith(("upperarm", "lowerarm", "wrist", "finger", "metacarpal"))
    }
    arms = {
        v.index
        for v in body.data.vertices
        if sum(g.weight for g in v.groups if g.group in arm_groups) > 0.5
    }

    def arm_line(x):
        s = "L" if x > 0 else "R"
        start = head[f"upperarm01.{s}"]
        return start, head[f"lowerarm01.{s}"] - start

    def along(c):
        start, line = arm_line(c.x)
        return (c - start).dot(line) / line.length_squared

    def is_top(i, margin):
        if i in arms:
            return along(co[i]) < sleeve - margin / 0.25
        return waist - 0.07 + margin < co[i].z < neck - 0.01 - margin

    def is_bottom(i, margin):
        return i not in arms and leg_end + margin < co[i].z < waist + 0.03

    tights, skin = group(body, "helper-tights"), group(body, "body")
    up, down = Vector((0, 0, 1)), Vector((0, 0, -1))
    sleeves = []
    for x in (1, -1):
        start, line = arm_line(x)
        sleeves.append(
            (
                start + line * sleeve,
                line.normalized(),
                lambda c, marked, x=x: marked and c.x * x > 0,
            )
        )
    every = lambda c, marked: True
    garment(
        body,
        "top",
        {i for i in tights if is_top(i, -0.06)},
        arms,
        material("top", TOP, 0.85),
        0.009,
        [
            (Vector((0, 0, waist - 0.07)), down, lambda c, marked: not marked),
            (Vector((0, 0, neck - 0.01)), Vector((0, 0.25, 1)), every),
            *sleeves,
        ],
    )
    garment(
        body,
        "bottom",
        {i for i in tights if is_bottom(i, -0.06)},
        arms,
        material("bottom", BOTTOM, 0.85),
        0.006 if sex == "f" else 0.014,
        [
            (Vector((0, 0, leg_end)), down, every),
            (Vector((0, 0, waist + 0.03)), up, every),
        ],
    )
    for x, side in ((1, "L"), (-1, "R")):
        shoe(
            rig,
            [co[i] for i in skin if co[i].z < ankle + 0.035 and co[i].x * x > 0],
            side,
        )

    hidden = {
        i
        for i in skin
        if is_top(i, 0.025) or is_bottom(i, 0.025) or co[i].z < ankle + 0.01
    }
    body.vertex_groups.new(name="shown").add(list(skin - hidden), 1, "REPLACE")
    for m in body.modifiers:
        if m.type == "MASK":
            m.vertex_group = "shown"
    body.modifiers.new("s", "SUBSURF").render_levels = 1
    smooth(body, material("skin", SKIN, 0.55))
    rig.hide_render = True
    return rig


def measurements(rig):
    """Joint-to-joint lengths in metres, which posing never changes."""
    head = {b.name: b.head_local for b in rig.data.bones}

    def length(a, b):
        return (head[f"{a}.L"] - head[f"{b}.L"]).length

    def middle(name):
        return (head[f"{name}.L"] + head[f"{name}.R"]) / 2

    return {
        "torso": (middle("upperarm01") - middle("upperleg01")).length,
        "upper_arm": length("upperarm01", "lowerarm01"),
        "forearm": length("lowerarm01", "wrist"),
        "thigh": length("upperleg01", "lowerleg01"),
        "shank": length("lowerleg01", "foot"),
        "shoulder_width": (head["upperarm01.L"] - head["upperarm01.R"]).length,
        "hip_width": (head["upperleg01.L"] - head["upperleg01.R"]).length,
    }
