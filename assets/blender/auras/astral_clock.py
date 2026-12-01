"""Build the Horloge des Astres meshes and Workbench previews.

flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 \\
    --python "$PWD/assets/blender/auras/astral_clock.py"
Append `-- fine` to export only the pass-two ring and its dark inlay.
"""

from collections import Counter
from math import cos, sin, tau
from pathlib import Path
import sys

import bmesh
import bpy
from mathutils import Vector

OUT = Path(__file__).resolve().parents[2] / "models" / "auras"


def mesh(name, verts, faces, smooth=()):
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    assert not data.validate()
    for i in smooth:
        data.polygons[i].use_smooth = True
    bm = bmesh.new()
    bm.from_mesh(data)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    assert all(e.is_manifold and e.is_contiguous for e in bm.edges), name
    assert all(f.calc_area() > 1e-8 for f in bm.faces), name
    bm.to_mesh(data)
    bm.free()
    ob = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(ob)
    return ob


def band(verts, faces, angles, profile, notch=(), smooth=None):
    start = len(verts)
    n = len(profile)
    count = len(angles)
    for i, angle in enumerate(angles):
        for k, (radius, z) in enumerate(profile):
            r = radius + (notch[k] if notch and i % 4 in (1, 2) else 0)
            verts.append((r * cos(angle), r * sin(angle), z))
    for i in range(count):
        a, b = start + i * n, start + ((i + 1) % count) * n
        for k in range(n):
            j = (k + 1) % n
            if smooth is not None and profile[k][0] == profile[j][0]:
                smooth.append(len(faces))
            faces.append((a + k, b + k, b + j, a + j))


def armillary():
    verts, faces = [], []
    angles = [i * tau / 60 + offset for i in range(60) for offset in (-0.016, -0.008, 0.008, 0.016)]
    profile = [(0.926, -0.0125), (0.993, -0.0125), (1, -0.0065), (1, 0.0065),
               (0.993, 0.0125), (0.926, 0.0125), (0.922, 0)]
    smooth = []
    band(verts, faces, angles, profile, (0.034, 0, 0, 0, 0, 0.034, 0.035), smooth)
    for i in range(12):
        # Rivets sit between graduations; the cut stays open on both faces.
        a = (i * 5 + 0.5) * tau / 60
        radial = Vector((cos(a), sin(a), 0))
        tangential = Vector((-sin(a), cos(a), 0))
        base = len(verts)
        for dz, s in ((-0.032, 0.56), (0, 1), (0.032, 0.56)):
            for r, t in ((0.023, 0), (0, 0.028), (-0.023, 0), (0, -0.028)):
                verts.append(radial * (0.970 + r * s) + tangential * (t * s) + Vector((0, 0, dz)))
        for layer in (base, base + 4):
            for j in range(4):
                k = (j + 1) % 4
                faces.append((layer + j, layer + k, layer + k + 4, layer + j + 4))
        faces.extend(((base, base + 1, base + 2, base + 3), (base + 8, base + 9, base + 10, base + 11)))
    return mesh("ArmillaryRing", verts, faces, smooth)


def fine_armillary():
    # 60 recessed graduations cut both faces; neither rim changes radius at a cut.
    angles = [i * tau / 60 + offset for i in range(60) for offset in (-0.008, 0, 0.008)]
    top = [(0.952, 0.0038), (0.959, 0.0075), (0.966, 0.0045), (0.988, 0.0045), (1, 0.0075)]
    profile = top + [(r, -z) for r, z in reversed(top)]
    verts, faces, smooth = [], [], []
    band(verts, faces, angles, profile, smooth=smooth)
    for i in range(1, len(angles), 3):
        for k in (2, 3, 6, 7):
            x, y, z = verts[i * len(profile) + k]
            verts[i * len(profile) + k] = (x, y, z * 0.62)
    for i in range(12):
        angle = i * tau / 12
        radial = Vector((cos(angle), sin(angle), 0))
        tangent = Vector((-sin(angle), cos(angle), 0))
        base = len(verts)
        verts.extend(radial * (0.977 + r) + tangent * t for r, t in (
            (0.011, 0), (0, 0.014), (-0.011, 0), (0, -0.014),
        ))
        verts.extend(radial * 0.977 + Vector((0, 0, z)) for z in (-0.012, 0.012))
        for j in range(4):
            faces.extend(((base + j, base + (j + 1) % 4, base + 4),
                          (base + j, base + (j + 1) % 4, base + 5)))
    ring = mesh("ArmillaryRingFine", verts, faces, smooth)
    assert len(angles) == 3 * 60 and max(v.co.xy.length for v in ring.data.vertices) <= 1.00001

    verts, faces = [], []
    # Dark enamel stops at each groove, leaving a luminous minute line in the cut.
    for sign in (-1, 1):
        for i in range(60):
            base = len(verts)
            for offset, dip in ((0.006, 0.00043), (0.008, 0), (tau / 60 - 0.008, 0), (tau / 60 - 0.006, 0.00043)):
                a = i * tau / 60 + offset
                verts.extend((r * cos(a), r * sin(a), sign * (z - dip)) for r, z in (
                    (0.969, 0.0040), (0.986, 0.0040), (0.986, 0.0058), (0.969, 0.0058),
                ))
            for start in range(base, base + 12, 4):
                for j in range(4):
                    k = (j + 1) % 4
                    faces.append((start + j, start + k, start + k + 4, start + j + 4))
            faces.extend(((base, base + 1, base + 2, base + 3),
                          (base + 12, base + 13, base + 14, base + 15)))
    return ring, mesh("ArmillaryRingFineInlay", verts, faces)


def planet():
    verts, faces, smooth = [], [], []
    angles = [i * tau / 72 for i in range(72)]
    for inner, outer, half in ((0.322, 0.430, 0.011), (0.445, 0.5, 0.008)):
        bevel = half * 0.48
        band(verts, faces, angles, [
            (inner, 0), (inner + bevel, -half), (outer - bevel, -half), (outer, 0),
            (outer - bevel, half), (inner + bevel, half),
        ])
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=32, v_segments=16, radius=0.275)
    bm.verts.index_update()
    start = len(verts)
    verts.extend(v.co.copy() for v in bm.verts)
    for f in bm.faces:
        smooth.append(len(faces))
        faces.append(tuple(start + v.index for v in f.verts))
    bm.free()
    return mesh("RingedPlanet", verts, faces, smooth)


def hand(name, rows):
    verts, faces, sections = [], [], []
    for y, width, hole in rows:
        start = len(verts)
        xs = (-width, -hole, hole, width) if hole else (-width, 0, width)
        # XY sketch becomes an XZ mesh: the FBX maps its blade to Roblox +Y.
        verts.extend((x, -(0.014 if abs(x) == width else 0.023), y) for x in xs)
        sections.append((start, start + 1, start + len(xs) - 2, start + len(xs) - 1))
    for (a, b, c, d), (e, f, g, h) in zip(sections, sections[1:]):
        faces.extend(((a, b, f, e), (c, d, h, g)))
    edges = Counter(tuple(sorted((a, b))) for face in faces for a, b in zip(face, face[1:] + face[:1]))
    n = len(verts)
    verts += [(x, -z, y) for x, z, y in verts]
    faces += [tuple(v + n for v in face) for face in faces]
    faces += [(a, b, b + n, a + n) for (a, b), count in edges.items() if count == 1]
    return mesh(name, verts, faces)


def export(ob, direction, color, *, preview=True, resolution=448):
    scene = bpy.context.scene
    mat = bpy.data.materials.new("Astral metal")
    mat.diffuse_color = (*color, 1)
    ob.data.materials.append(mat)
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(island_margin=0.002)
    bpy.ops.object.mode_set(mode="OBJECT")
    ob.data.calc_loop_triangles()
    tris = len(ob.data.loop_triangles)
    assert 0 < tris < 4000 and all(len(f.vertices) <= 4 for f in ob.data.polygons), ob.name
    assert len(ob.data.uv_layers) == len(ob.data.materials) == 1
    assert all(-1e-6 <= uv <= 1 + 1e-6 for item in ob.data.uv_layers.active.uv for uv in item.vector)
    assert ob.location.length == 0 and ob.rotation_euler.to_quaternion().angle == 0 and tuple(ob.scale) == (1, 1, 1)
    # Match the existing ASTREIA FBX imports so the mesh axes stay consistent.
    bpy.ops.export_scene.fbx(
        filepath=str(OUT / f"{ob.name}.fbx"), use_selection=True, object_types={"MESH"},
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_ALL", axis_forward="-Z", axis_up="Y",
        mesh_smooth_type="FACE", use_triangles=True, bake_anim=False, add_leaf_bones=False,
    )
    lower = Vector(tuple(min(c[i] for c in ob.bound_box) for i in range(3)))
    upper = Vector(tuple(max(c[i] for c in ob.bound_box) for i in range(3)))
    center = (lower + upper) / 2
    extent = max(upper - lower)
    print(f"{ob.name}: {tris} tris; extent {tuple(round(x, 4) for x in upper - lower)}; bbox centre {tuple(round(x, 4) for x in center)}")
    if not preview:
        return
    data = bpy.data.cameras.new("Preview")
    data.type = "ORTHO"
    data.ortho_scale = extent * 1.22
    camera = bpy.data.objects.new("Preview", data)
    scene.collection.objects.link(camera)
    camera.location = center + Vector(direction).normalized() * extent * 2.8
    camera.rotation_euler = (center - camera.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = camera
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.view_settings.view_transform = "Standard"
    shading = scene.display.shading
    shading.light = "STUDIO"
    shading.color_type = "MATERIAL"
    shading.show_cavity = True
    shading.cavity_type = "BOTH"
    shading.background_type = "WORLD"
    scene.world.color = (0.019, 0.025, 0.051)
    scene.render.resolution_x = scene.render.resolution_y = resolution
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / f"{ob.name}_preview.png")
    bpy.ops.render.render(write_still=True)


MINUTE = [(-0.2, 0.004, 0), (-0.159, 0.049, 0), (-0.11, 0.064, 0),
          (-0.055, 0.04, 0), (0, 0.048, 0), (0.055, 0.028, 0),
          (0.37, 0.019, 0), (0.54, 0.027, 0), (0.593, 0.053, 0),
          (0.66, 0.093, 0.048), (0.78, 0.038, 0), (1, 0.002, 0)]
HOUR = [(-0.22, 0.004, 0), (-0.166, 0.065, 0), (-0.106, 0.082, 0),
        (-0.05, 0.044, 0), (0, 0.055, 0), (0.09, 0.042, 0),
        (0.33, 0.041, 0), (0.44, 0.075, 0), (0.53, 0.121, 0.068),
        (0.62, 0.097, 0.054), (0.68, 0.067, 0), (0.78, 0.033, 0), (1, 0.002, 0)]

if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    only_fine = "--" in sys.argv and sys.argv[sys.argv.index("--") + 1:] == ["fine"]
    if not only_fine:
        jobs = (
            (armillary, (0.26, -0.55, 1), (0.69, 0.36, 0.088)),
            (planet, (1.0, -1.7, 1.25), (0.16, 0.62, 0.55)),
            (lambda: hand("HourHand", HOUR), (0.28, -1, 0.15), (0.71, 0.40, 0.12)),
            (lambda: hand("MinuteHand", MINUTE), (-0.24, -1, 0.15), (0.82, 0.64, 0.28)),
        )
        for build, view, tint in jobs:
            bpy.ops.object.select_all(action="SELECT")
            bpy.ops.object.delete(use_global=False)
            export(build(), view, tint)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    fine, inlay = fine_armillary()
    view = (0.28, -0.54, 1)
    export(inlay, view, (0.29, 0.12, 0.04), preview=False)
    export(fine, view, (0.91, 0.60, 0.23), resolution=960)
