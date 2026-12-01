"""Baleine des Aurores: her sea. Real ripples that roll out, the crown of a splash, and the shimmer of the water.

Run with:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 --python assets/blender/auras/aurora_whale_water.py

Writes AuroraWhaleSwell(+Foam).fbx and AuroraWhaleSplash(+Foam).fbx (rings of radius 1 around +Z here, +Y in game:
the game scales them as the swell rolls out and the splash rises), assets/textures/auras/AuroraWhaleCaustics.png, and a
preview of the sea as the game lays it out (three swells at different ages over the shimmer).
"""

from math import cos, exp, pi, sin
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
exec((HERE / "aurora_whale.py").read_text().rsplit("\nmain()", 1)[0], globals())
MODELS = ROOT / "assets" / "models" / "auras"
TEXTURES = ROOT / "assets" / "textures" / "auras"
AROUND = 120
TAU = 2 * pi


def height(angle):
    """A swell is not the same all the way round: it rises and sinks, never twice alike."""
    return .5 + .5 * (.5 + .3 * sin(5 * angle + .8 * sin(2 * angle)) + .2 * sin(11 * angle + 1.3)) ** 1.2


def section(angle):
    """The profile of real ripples: a round swell, a smaller one behind it, long gentle slopes."""
    a = height(angle)
    wobble = 1 + .02 * sin(3 * angle + 1) + .008 * sin(13 * angle)
    points = []
    for k in range(17):
        r = -.3 + .4 * k / 16
        z = a * (.085 * exp(-((r - .02) / .045) ** 2) + .035 * exp(-((r + .16) / .05) ** 2))
        points.append(Vector(((wobble + r) * cos(angle), (wobble + r) * sin(angle), z)))
    # Closed underneath, just below the water.
    return points + [Vector(((wobble + .1) * cos(angle), (wobble + .1) * sin(angle), -.004)),
                     Vector(((wobble - .3) * cos(angle), (wobble - .3) * sin(angle), -.004))], a


def swell():
    g = Geo()
    rings = [section(TAU * i / AROUND)[0] for i in range(AROUND)]
    g.loft(rings + [[p.copy() for p in rings[0]]], close=False)
    return g.build("AuroraWhaleSwell", Vector())


def foam():
    """A thin broken line of white where the swell is highest, as on real water."""
    g = Geo()
    run = []
    for i in range(AROUND * 2 + 1):
        angle = TAU * i / (AROUND * 2)
        points, a = section(angle)
        if a > .74 and sin(23 * angle) > -.55:
            run.append(points[13] + Vector((0, 0, .002)))
        else:
            if len(run) > 4:
                g.tube(run, [Vector((0, 0, 1))] * len(run), width=.009, height=.004)
            run = []
    return g.build("AuroraWhaleSwellFoam", Vector())


SPLASH_AROUND = 112


# The crown is two sheets of water, one inside the other: (reach of its rim, how tall, turn, thickness at the foot).
SHEETS = ((1.0, 1.0, 0.0, .075), (.6, 1.4, 1.1, .06))


def rim(angle, sheet):
    """How high the sheet of water rises at this angle: it tears into uneven tongues."""
    angle += sheet[2]
    return sheet[1] * (.52 + .2 * (.5 + .5 * sin(7 * angle + 1.5 * sin(3 * angle))) ** 1.6 + .08 * (.5 + .5 * sin(13 * angle + 2)) ** 2)


def wall(angle, h, sheet, inner=0.0):
    radius = sheet[0] * (.52 + .46 * (h / (.84 * sheet[1])) ** .7) - inner * (1 - .6 * h / rim(angle, sheet))
    return Vector((radius * cos(angle), radius * sin(angle), h))


def splash():
    """The crown thrown up where she breaks the surface: thick sheets that flare and tear. Radius 1 at the outer rim."""
    g = Geo()
    for sheet in SHEETS:
        rings = []
        for i in range(SPLASH_AROUND):
            angle = TAU * i / SPLASH_AROUND
            top = rim(angle, sheet)
            up = [wall(angle, top * k / 7, sheet) for k in range(8)]
            rings.append(up + [wall(angle, top * k / 7, sheet, sheet[3]) for k in range(7, -1, -1)])
        g.loft(rings + [[p.copy() for p in rings[0]]], close=False)
    return g.build("AuroraWhaleSplash", Vector())


def splash_foam():
    """The white of the crown: the edge of each sheet, the streaks that run up its tongues, the drops that leave them."""
    g = Geo()
    steps = SPLASH_AROUND * 2
    for sheet in SHEETS:
        edge = [wall(TAU * i / steps, rim(TAU * i / steps, sheet), sheet) for i in range(steps)]
        g.tube(edge, [Vector((0, 0, 1))] * len(edge), width=.03, height=.02, closed=True)
        for i in range(steps):
            angle = TAU * i / steps
            here, before, after = rim(angle, sheet), rim(angle - .04, sheet), rim(angle + .04, sheet)
            if here > .66 * sheet[1] and here >= before and here >= after:
                out = Vector((cos(angle), sin(angle), 0))
                streak = [wall(angle, here * (.45 + .55 * k / 9), sheet) + out * .012 for k in range(10)]
                g.tube(streak, [out] * len(streak), width=.014, height=.01)
                for reach, lift, size in ((.06, .08, .042), (.14, .17, .03), (.23, .23, .02), (.3, .2, .013)):
                    g.knob(wall(angle, here, sheet) + out * reach * sheet[0] + Vector((0, 0, lift * (.6 + here))), size)
    return g.build("AuroraWhaleSplashFoam", Vector())


def caustics(size=512, cells=170, seed=11):
    """The net of light on moving water: bright where two cells of a scattering meet."""
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:size, 0:size] / size
    x = x + .025 * np.sin(TAU * (2 * y + .3)) + .012 * np.sin(TAU * 5 * y)
    y = y + .025 * np.sin(TAU * (2 * x + .1)) + .012 * np.sin(TAU * 4 * x)
    points = rng.random((cells, 2))
    first = np.full((size, size), 9.0)
    second = np.full((size, size), 9.0)
    for px, py in points:
        d = np.hypot(x - px, y - py)
        second = np.where(d < first, first, np.minimum(second, d))
        first = np.minimum(first, d)
    line = np.exp(-((second - first) / .007) ** 2)
    glow = np.exp(-((second - first) / .03) ** 2) * .18
    radius = np.hypot(x - .5, y - .5)
    edge = np.clip((.5 - radius) / .14, 0, 1)
    alpha = np.clip(line + glow, 0, 1) * edge * edge * (3 - 2 * edge)
    pixels = np.dstack([np.ones_like(alpha)] * 3 + [alpha]).astype(np.float32)
    image = bpy.data.images.new("AuroraWhaleCaustics", size, size, alpha=True)
    image.pixels = pixels[::-1].ravel()
    image.filepath_raw = str(TEXTURES / "AuroraWhaleCaustics.png")
    image.file_format = "PNG"
    image.save()
    return image


def export(ob):
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.fbx(
        filepath=str(MODELS / f"{ob.name}.fbx"), use_selection=True, object_types={"MESH"}, apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_ALL", axis_forward="-Z", axis_up="Y", mesh_smooth_type="FACE", use_triangles=True,
        bake_anim=False, add_leaf_bones=False,
    )
    lo = Vector((min(v.co[i] for v in ob.data.vertices) for i in range(3)))
    hi = Vector((max(v.co[i] for v in ob.data.vertices) for i in range(3)))
    size, mid = hi - lo, (hi + lo) / 2
    print("MESH", ob.name, len(ob.data.polygons), "size", [round(size.x, 4), round(size.z, 4), round(size.y, 4)],
          "center", [round(mid.x, 4), round(mid.z, 4), round(-mid.y, 4)])


def glow(name, color, strength, alpha=1.0):
    mat = material(name, color, strength, alpha)
    return mat


def preview(wave, spray, crown, beads, image):
    scene = bpy.context.scene
    for engine in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        try:
            scene.render.engine = engine
            break
        except TypeError:
            pass
    scene.view_settings.view_transform = "Standard"
    scene.world = bpy.data.worlds.new("Sky")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (.012, .03, .12, 1)
    water, white = glow("Water", (.2, .6, 1), 1.1, .3), glow("Foam", (1, .97, .88), 2.2)
    wave.data.materials.append(water)
    spray.data.materials.append(white)
    # Three swells of one set: young and tall near the middle, wide and low as it reaches the shore.
    for radius, tall in ((4.2, .8), (8.2, 1.0), (12.2, .55)):
        for ob in (wave, spray):
            copy = bpy.data.objects.new(f"{ob.name}{radius}", ob.data)
            copy.scale = (radius, radius, 13 * tall)
            copy.rotation_euler = (0, 0, radius)
            scene.collection.objects.link(copy)
    wave.hide_render = spray.hide_render = True
    crown.data.materials.append(water)
    beads.data.materials.append(white)
    for ob in (crown, beads):
        ob.location, ob.scale = (6.5, -4, 0), (3.2, 3.2, 4.2)
    bpy.ops.mesh.primitive_circle_add(vertices=64, radius=15, fill_type="NGON", location=(0, 0, -.05))
    bpy.context.object.data.materials.append(glow("Ground", (.004, .008, .03), 1))
    for turn, radius in ((0, 14.5), (1.9, 11)):
        bpy.ops.mesh.primitive_plane_add(size=radius * 2, location=(0, 0, .02 + turn * .01), rotation=(0, 0, turn))
        sheet = bpy.context.object
        mat = bpy.data.materials.new(f"Shimmer{turn}")
        mat.use_nodes = True
        mat.surface_render_method = "BLENDED"
        nodes, links = mat.node_tree.nodes, mat.node_tree.links
        shader = nodes["Principled BSDF"]
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = image
        shader.inputs["Base Color"].default_value = (0, 0, 0, 1)
        shader.inputs["Emission Color"].default_value = (.45, .9, 1, 1)
        shader.inputs["Emission Strength"].default_value = .32
        links.new(texture.outputs["Alpha"], shader.inputs["Alpha"])
        sheet.data.materials.append(mat)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, 2.5), scale=(2, 1, 5))
    bpy.context.object.data.materials.append(glow("Player", (.05, .05, .08), 1))
    camera = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    scene.collection.objects.link(camera)
    scene.camera = camera
    for name, eye, target, lens in (("Wide", (0, -30, 15), (0, 0, 1), 32), ("Close", (9, -15, 3.2), (3, 0, 1.2), 45)):
        camera.location = Vector(eye)
        camera.data.lens = lens
        camera.rotation_euler = (Vector(target) - Vector(eye)).to_track_quat("-Z", "Y").to_euler()
        scene.render.resolution_x, scene.render.resolution_y = 1400, 760
        scene.render.filepath = str(MODELS / f"AuroraWhaleSea{name}_preview.png")
        bpy.ops.render.render(write_still=True)


def main():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob)
    wave, spray, crown, beads = swell(), foam(), splash(), splash_foam()
    for ob in (wave, spray, crown, beads):
        export(ob)
    preview(wave, spray, crown, beads, caustics())


main()
