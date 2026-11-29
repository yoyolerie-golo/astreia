"""
ASTREIA - shared Blender helpers (World Phase 3)

Conventions for every hero model:
  - 1 Blender unit = 1 Roblox stud. In Roblox Studio's 3D Importer, keep the
    file units as "Studs" (or check the imported size matches the numbers in
    each script's docstring).
  - Z-up while modelling; exported as Y-up / -Z forward for Roblox.
  - One mesh object per material ("Handle_Wood", "Glow_Neon", ...). Roblox
    imports each as a MeshPart; the suffix says which Roblox Material to set
    (Neon parts are the glowing ones).
  - Low-poly, flat-shaded, stylised. Triangle counts stay far below Roblox's
    20k-per-mesh limit.

Requires Blender 4.x / 5.x. Used by the model scripts in this folder.
"""

import math
import os

import bpy
import bmesh
from mathutils import Euler, Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
EXPORT_DIR = os.path.join(HERE, "export")

# ---------------------------------------------------------------------------
# Palette (matches src/world / Config colours)
# ---------------------------------------------------------------------------

def rgb(r, g, b):
    return (r / 255.0, g / 255.0, b / 255.0, 1.0)


PALETTE = {
    "wood": rgb(122, 86, 66),
    "wood_dark": rgb(84, 58, 48),
    "brass": rgb(214, 168, 96),
    "brass_dark": rgb(150, 112, 62),
    "silver": rgb(196, 206, 228),
    "stone": rgb(176, 168, 204),
    "violet": rgb(120, 90, 180),
    "night": rgb(36, 28, 64),
    "teal": rgb(88, 232, 214),
    "ice": rgb(150, 210, 255),
    "gold": rgb(255, 204, 122),
    "rose": rgb(255, 140, 200),
    "cream": rgb(255, 242, 224),
    "aurora": rgb(108, 238, 212),
    "net_cord": rgb(230, 214, 186),
    "silk": rgb(168, 212, 255),
    "glass": rgb(200, 230, 255),
    "eye": rgb(30, 20, 50),
}


# ---------------------------------------------------------------------------
# Scene
# ---------------------------------------------------------------------------

def reset_scene():
    """Empty scene, metric units with scale 1 (1 unit = 1 stud)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    return scene


def material(name, color, emission=0.0, metallic=0.0, roughness=0.55, alpha=1.0):
    """Principled material; input names differ a little between versions."""
    mat = bpy.data.materials.get(name)
    if mat:
        return mat
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.diffuse_color = color  # Workbench / viewport colour
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        def set_input(names, value):
            for n in names:
                if n in bsdf.inputs:
                    bsdf.inputs[n].default_value = value
                    return

        set_input(["Base Color"], color)
        set_input(["Metallic"], metallic)
        set_input(["Roughness"], roughness)
        set_input(["Alpha"], alpha)
        if emission > 0:
            set_input(["Emission Color", "Emission"], color)
            set_input(["Emission Strength"], emission)
    if alpha < 1.0:
        try:
            mat.surface_render_method = "BLENDED"
        except AttributeError:
            try:
                mat.blend_method = "BLEND"
            except AttributeError:
                pass
    return mat


def _finish(obj, name, mat, flat=True):
    obj.name = name
    if obj.data:
        obj.data.name = name
    if mat:
        obj.data.materials.clear()
        obj.data.materials.append(mat)
    if flat and obj.type == "MESH":
        for poly in obj.data.polygons:
            poly.use_smooth = False
    return obj


def _active():
    return bpy.context.view_layer.objects.active


def cylinder(name, radius, depth, verts=8, loc=(0, 0, 0), rot=(0, 0, 0), mat=None, radius_top=None):
    if radius_top is None:
        bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth, location=loc, rotation=rot)
    else:
        bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=radius, radius2=radius_top, depth=depth, location=loc, rotation=rot)
    return _finish(_active(), name, mat)


def cone(name, radius, depth, verts=8, loc=(0, 0, 0), rot=(0, 0, 0), mat=None):
    bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=radius, radius2=0.0, depth=depth, location=loc, rotation=rot)
    return _finish(_active(), name, mat)


def torus(name, major, minor, major_seg=16, minor_seg=6, loc=(0, 0, 0), rot=(0, 0, 0), mat=None):
    bpy.ops.mesh.primitive_torus_add(
        major_radius=major, minor_radius=minor, major_segments=major_seg, minor_segments=minor_seg,
        location=loc, rotation=rot,
    )
    return _finish(_active(), name, mat)


def ico(name, radius, subdiv=1, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), mat=None):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=subdiv, radius=radius, location=loc, rotation=rot)
    obj = _active()
    obj.scale = scale
    return _finish(obj, name, mat)


def uv_sphere(name, radius, segments=12, rings=8, loc=(0, 0, 0), scale=(1, 1, 1), mat=None):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=radius, location=loc)
    obj = _active()
    obj.scale = scale
    return _finish(obj, name, mat)


def box(name, size, loc=(0, 0, 0), rot=(0, 0, 0), mat=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    obj = _active()
    obj.scale = size
    return _finish(obj, name, mat)


def star_mesh(name, outer=1.0, inner=0.45, points=5, thickness=0.25, loc=(0, 0, 0), rot=(0, 0, 0), mat=None):
    """Faceted 3D star: centre ridge front & back, flat-shaded."""
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    rim = []
    for i in range(points * 2):
        a = math.pi / 2 + i * math.pi / points
        r = outer if i % 2 == 0 else inner
        rim.append(bm.verts.new((math.cos(a) * r, 0.0, math.sin(a) * r)))
    front = bm.verts.new((0.0, -thickness, 0.0))
    back = bm.verts.new((0.0, thickness, 0.0))
    n = len(rim)
    for i in range(n):
        a, b = rim[i], rim[(i + 1) % n]
        bm.faces.new((front, a, b))
        bm.faces.new((back, b, a))
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.location = loc
    obj.rotation_euler = rot
    return _finish(obj, name, mat)


def wireframe(obj, thickness=0.03):
    """Turns a mesh into a cord lattice (applied)."""
    mod = obj.modifiers.new("Wire", "WIREFRAME")
    mod.thickness = thickness
    mod.use_replace = True
    mod.use_even_offset = True
    apply_modifiers(obj)
    return obj


def apply_modifiers(obj):
    bpy.context.view_layer.objects.active = obj
    for mod in list(obj.modifiers):
        try:
            bpy.ops.object.modifier_apply(modifier=mod.name)
        except RuntimeError as err:
            print(f"[ASTREIA] modifier {mod.name} on {obj.name}: {err}")


def join(objects, name):
    """Joins objects (same material) into one mesh object."""
    objects = [o for o in objects if o is not None]
    if not objects:
        return None
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    if len(objects) > 1:
        bpy.ops.object.join()
    obj = _active()
    obj.name = name
    obj.data.name = name
    return obj


def apply_transforms(objects):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    if objects:
        bpy.context.view_layer.objects.active = objects[0]
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def mesh_objects():
    return [o for o in bpy.context.scene.objects if o.type == "MESH"]


def triangle_count(objects=None):
    total = 0
    for o in objects or mesh_objects():
        for p in o.data.polygons:
            total += len(p.vertices) - 2
    return total


# ---------------------------------------------------------------------------
# Export + preview
# ---------------------------------------------------------------------------

def export_fbx(filename):
    """Exports every mesh of the scene to export/<filename>.fbx for Roblox."""
    os.makedirs(EXPORT_DIR, exist_ok=True)
    path = os.path.join(EXPORT_DIR, filename + ".fbx")
    objects = mesh_objects()
    apply_transforms(objects)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    kwargs = dict(
        filepath=path,
        use_selection=True,
        object_types={"MESH"},
        apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_ALL",
        axis_forward="-Z",
        axis_up="Y",
        use_mesh_modifiers=True,
        mesh_smooth_type="FACE",
        bake_anim=False,
        add_leaf_bones=False,
        path_mode="COPY",
    )
    try:
        bpy.ops.export_scene.fbx(**kwargs)
    except AttributeError:
        # Fallback for builds where only the C++ exporter is registered.
        bpy.ops.wm.fbx_export(filepath=path, export_selected_objects=True)
    print(f"[ASTREIA] Exported {path} ({len(objects)} meshes, {triangle_count(objects)} tris)")
    return path


def render_preview(filename, distance_factor=2.9, elevation=0.35, azimuth=0.75, resolution=640):
    """Quick Workbench render (material colours) to export/previews/<filename>.png."""
    scene = bpy.context.scene
    objects = mesh_objects()
    if not objects:
        return None
    # Bounding sphere of the whole model
    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    for o in objects:
        for corner in o.bound_box:
            w = o.matrix_world @ Vector(corner)
            mins = Vector((min(mins.x, w.x), min(mins.y, w.y), min(mins.z, w.z)))
            maxs = Vector((max(maxs.x, w.x), max(maxs.y, w.y), max(maxs.z, w.z)))
    center = (mins + maxs) / 2
    radius = (maxs - mins).length / 2

    cam_data = bpy.data.cameras.new("PreviewCam")
    cam_data.lens = 50
    cam = bpy.data.objects.new("PreviewCam", cam_data)
    scene.collection.objects.link(cam)
    d = radius * distance_factor + 0.5
    cam.location = center + Vector((
        math.cos(azimuth) * math.cos(elevation) * d,
        -math.sin(azimuth) * math.cos(elevation) * d,
        math.sin(elevation) * d,
    ))
    direction = center - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    scene.render.engine = "BLENDER_WORKBENCH"
    shading = scene.display.shading
    shading.light = "STUDIO"
    shading.color_type = "MATERIAL"
    shading.show_shadows = True
    shading.show_cavity = True
    try:
        scene.world = bpy.data.worlds.new("PreviewWorld") if scene.world is None else scene.world
        scene.world.color = (0.08, 0.07, 0.16)
    except AttributeError:
        pass
    shading.background_type = "WORLD"
    scene.render.resolution_x = resolution
    scene.render.resolution_y = resolution
    scene.render.film_transparent = False

    out_dir = os.path.join(EXPORT_DIR, "previews")
    os.makedirs(out_dir, exist_ok=True)
    scene.render.filepath = os.path.join(out_dir, filename + ".png")
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)
    print(f"[ASTREIA] Preview {scene.render.filepath}")
    return scene.render.filepath


def ring_points(radius, count, z=0.0, phase=0.0):
    return [(math.cos(phase + i * 2 * math.pi / count) * radius,
             math.sin(phase + i * 2 * math.pi / count) * radius, z) for i in range(count)]


def segment(name, p0, p1, radius, verts=6, mat=None):
    """Cylinder from p0 to p1."""
    p0, p1 = Vector(p0), Vector(p1)
    mid = (p0 + p1) / 2
    vec = p1 - p0
    obj = cylinder(name, radius, vec.length, verts=verts, loc=mid, mat=mat)
    obj.rotation_euler = vec.to_track_quat("Z", "Y").to_euler()
    return obj
