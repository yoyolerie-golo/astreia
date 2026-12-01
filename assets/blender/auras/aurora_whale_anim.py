"""Baleine des Aurores: the animation, authored and previewed here, then baked for the game.

Run with:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 --python assets/blender/auras/aurora_whale_anim.py

The body FOLLOWS A DRAWN PATH: every joint of the spine sits on the curve the snout has travelled, so she pours
over the top of her dive and up through her leap like one animal. Fins, jaw, flukes and the swimming stroke are
layered on top. Writes src/client/Modules/AuroraWhaleClips.luau (sampled poses) and preview film strips
(tiles assets/models/auras/_anim_*.png, assembled by the caller).

Blender (X, Y, Z) -> game (X, Z, -Y). Lengths in body lengths (16 studs in game). Angles in degrees, body axes:
+X pitches the nose up (and a rear bone's tail down), +Z turns the nose left, +Y rolls the back to the right.
"""

from math import cos, pi, radians, sin
from pathlib import Path

import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
exec((HERE / "aurora_whale.py").read_text().rsplit("\nmain()", 1)[0], globals())
PREVIEWS = ROOT / "assets" / "models" / "auras"
RATE = 15
# Arc length from the snout to each pivot of the spine, along the body.
SPINE_AT = {"Head": .27, "Chest": .37, "Loin": .40, "Loin2": .52, "Peduncle": .64, "Stock": .76, "Stock2": .87, "Fluke": .955}
REAR = ["Loin", "Loin2", "Peduncle", "Stock", "Stock2", "Fluke"]
TAU = 2 * pi


def env(t, attack, hold, finish):
    """0 before 0, 1 from attack to hold, 0 after finish."""
    return smooth(t / attack) * smooth((finish - t) / (finish - hold))


def basis(forward, up):
    f = forward.normalized()
    x = f.cross(up).normalized()
    return Matrix((x, f, x.cross(f))).transposed()


class Trail:
    """A curve through the given points, and which way her back faces along it."""

    def __init__(self, points):
        pts = [Vector(p) for p in points]
        pts = [pts[0] * 2 - pts[1]] + pts + [pts[-1] * 2 - pts[-2]]
        self.pos = []
        for i in range(1, len(pts) - 2):
            for k in range(40):
                u = k / 40
                a, b, c, d = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
                self.pos.append(.5 * ((2 * b) + (c - a) * u + (2 * a - 5 * b + 4 * c - d) * u * u + (3 * b - a - 3 * c + d) * u**3))
        self.pos.append(pts[-2])
        self.at_length = [0.0]
        for a, b in zip(self.pos, self.pos[1:]):
            self.at_length.append(self.at_length[-1] + (b - a).length)
        # Her back stays toward the sky, as far as the path allows: no twist is carried along a turning path.
        self.up = []
        for i in range(len(self.pos)):
            along = (self.pos[min(i + 1, len(self.pos) - 1)] - self.pos[max(i - 1, 0)]).normalized()
            up = Vector((0, 0, 1)) - along * along.z
            self.up.append(up.normalized() if up.length > 1e-3 else self.up[-1])
        self.length = self.at_length[-1]
        self.knots = [self.at_length[i * 40] for i in range(len(points))]

    def at(self, s):
        s = min(max(s, 0), self.length - 1e-6)
        i = bisect_right(self.at_length, s) - 1
        u = (s - self.at_length[i]) / max(self.at_length[i + 1] - self.at_length[i], 1e-9)
        return self.pos[i].lerp(self.pos[i + 1], u), self.up[i].lerp(self.up[i + 1], u)


def stroke(phase, power=1.0):
    """One beat of the flukes: the wave runs down the spine, wider and later at each bone; the blades lag behind."""
    p = phase + .35 * sin(phase)  # the power stroke is quicker than the recovery
    out = {"Loin": (3 * sin(p - .5), 0, 0), "Loin2": (5 * sin(p - .9), 0, 0), "Peduncle": (7 * sin(p - 1.3), 0, 0),
           "Stock": (8 * sin(p - 1.7), 0, 0), "Stock2": (8 * sin(p - 2.1), 0, 0), "Fluke": (18 * sin(p - 3.3), 0, 0),
           "FlukeRight": (9 * sin(p - 4.0), 0, 0), "FlukeLeft": (9 * sin(p - 4.0), 0, 0), "Head": (-3.5 * sin(p + .4), 0, 0)}
    return {name: tuple(a * power for a in angles) for name, angles in out.items()}


def fins(phase, lift=0.0, back=0.0, spread=0.0):
    """Slow sculling. lift raises the fins, back sweeps them along the body, spread flings them wide and high."""
    out = {}
    for side, hand, lag in ((1, "Right", 0), (-1, "Left", .25)):
        p = phase - lag
        droop = -4 + 14 * sin(p - 1.0) - 34 * lift - 58 * spread + 16 * back
        sweep = 7 * sin(p - 1.6) - 42 * back + 18 * spread
        out[f"Fin{hand}"] = (9 * sin(p - 2.2) * (1 - back), side * droop, side * sweep)
        out[f"Fin{hand}Tip"] = (0, side * (10 * sin(p - 1.9) * (1 - back) - 12 * spread + 10 * back), side * -14 * back)
    return out


def swim(t):
    phase = TAU * t / 4
    angles = {**stroke(phase), **fins(phase), "Jaw": (-(2 + 1.5 * sin(phase)), 0, 0)}
    root = Matrix.Translation((0, 0, .012 * sin(phase + .3))) @ Euler((radians(2.5 * sin(phase + .9)), radians(2.5 * sin(phase + 2)), 0)).to_matrix().to_4x4()
    return root, angles


def follow(trail, lead, roll, angles):
    """Lay the spine on the trail, the snout at arc length `lead`; `angles` are added on top, `roll` twists her."""

    def frame_at(a, b):
        pa, up = trail.at(lead - a)
        pb, _ = trail.at(lead - b)
        return basis(pa - pb, up) @ Matrix.Rotation(radians(roll), 3, "Y")

    world = {"Chest": frame_at(SPINE_AT["Head"], SPINE_AT["Loin"]), "Head": frame_at(0, SPINE_AT["Head"])}
    for name, after in zip(REAR, [SPINE_AT[n] for n in REAR[1:]] + [1.03]):
        world[name] = frame_at(SPINE_AT[name], after)
    out = dict(angles)
    parents = {"Head": "Chest", "Loin": "Chest", "Loin2": "Loin", "Peduncle": "Loin2", "Stock": "Peduncle", "Stock2": "Stock", "Fluke": "Stock2"}
    turns = {}
    for name, parent in parents.items():
        local = (world[parent].inverted() @ world[name]).to_quaternion()
        extra = Euler([radians(a) for a in angles.get(name, (0, 0, 0))]).to_quaternion()
        turns[name] = local @ extra
        out.pop(name, None)
    at, _ = trail.at(lead - SPINE_AT["Chest"])
    root = Matrix.Translation(at) @ world["Chest"].to_4x4() @ Matrix.Translation((0, 0, -.015))
    return root, out, turns


# --- the dive. Origin: where the snout enters the water, on the surface; she travels toward +Y.
DIVE = Trail([(0, -3.2, .625), (0, -1.2, .625), (0, -.75, .64), (0, -.45, .72), (0, -.22, .70), (0, -.06, .42),
              (0, 0, 0), (0, .06, -.6), (0, .16, -1.5), (0, .3, -2.6), (0, .45, -4)])
DIVE_START = DIVE.knots[2]
DIVE_ENTRY = DIVE.knots[6] - DIVE_START  # how far the snout travels before it touches the water
DIVE_LENGTH = 3.0
# (time, how far the snout has travelled): she slows to rear, pours over, hangs her flukes in the air, slips under.
DIVE_PACE = curve([(0, 0), (.7, .25), (1.43, DIVE_ENTRY), (2.0, DIVE_ENTRY + .67), (2.55, DIVE_ENTRY + .94),
                   (3.0, DIVE_ENTRY + 1.47), (3.3, DIVE_ENTRY + 2.0)])


def dive(t):
    lead = DIVE_START + DIVE_PACE(t)
    rear = env(t, .35, .6, 1.1)  # she gathers: nose up, fins braking wide
    tuck = smooth((t - .9) / .6)  # fins laid back along the body for the plunge
    salute = env(t - 1.85, .3, .7, 1.0)  # the flukes stand up, blades spread
    beat = stroke(TAU * t / 4, .45 * (1 - smooth(t / .5)))
    angles = {**beat, **fins(TAU * t / 4, lift=.5 * rear, spread=.55 * rear, back=tuck)}
    angles["Head"] = (9 * rear - 7 * tuck, 0, 0)
    angles["Jaw"] = (-(2 + 5 * rear), 0, 0)
    angles["Fluke"] = (beat["Fluke"][0] - 26 * salute + 10 * rear, 0, 0)
    for hand, side in (("Right", 1), ("Left", -1)):
        angles[f"Fluke{hand}"] = (-14 * salute + 8 * rear, side * -10 * salute, 0)
    for name, share in (("Stock", .5), ("Stock2", .5)):
        angles[name] = (beat[name][0] - 12 * salute * share + 8 * rear * share, 0, 0)
    return follow(DIVE, lead, 10 * env(t - .6, .5, .9, 1.7), angles)


# --- the leap. Origin: the centre of her lap, on the water. She bursts out inside the circle, leaps along its
# curve and comes down ON her lap (radius LAP, height .64), heading the way she always swims: no jump back to it.
LAP = 11 / 16


def around(degrees, radius, height):
    return (radius * sin(radians(degrees)), radius * cos(radians(degrees)), height)


LEAP = Trail([around(-160, .46, -3.0), around(-156, .47, -1.6), around(-153, .47, -.7), around(-150, .48, 0),
              around(-143, .49, .55), around(-133, .51, .92), around(-118, .55, 1.12), around(-100, .60, 1.08),
              around(-80, .65, .92), around(-60, .68, .78), around(-38, LAP, .69), around(-15, LAP, .65),
              around(0, LAP, .64), around(25, LAP, .64), around(55, LAP, .64), around(90, LAP, .64), around(130, LAP, .64)])
LEAP_EXIT = around(-150, .48, 0)
LEAP_START = LEAP.knots[3] - 1.05
LEAP_APEX = 1.05 + LEAP.knots[6] - LEAP.knots[3]  # the snout at the top of the arc
LEAP_END = 1.05 + LEAP.knots[12] - LEAP.knots[3] + .5  # the middle of her body on the lap, at its place
# She bursts out fast, hangs over the top, and eases down to the speed of her lap.
LEAP_PACE = curve([(0, 0), (.34, 1.05), (.8, 1.9), (1.45, LEAP_APEX), (2.4, lerp(LEAP_APEX, LEAP_END, .66)),
                   (3.0, LEAP_END - .16), (3.39, LEAP_END)])
LEAP_LENGTH = 3.39


def leap(t):
    lead = LEAP_START + LEAP_PACE(t)
    burst = env(t - .2, .25, .9, 1.5)  # fins flung wide as she clears the water
    gape = env(t - .15, .3, .7, 1.3)
    settle = smooth((t - 1.7) / 1.0)
    spin = 360 * smooth((t - .25) / 1.45)  # one full turn on the way up
    kick = stroke(TAU * (t - 1.9) / 1.6, 1.25 * env(t - 1.8, .4, 1.2, 1.59))  # two strong beats as she swims off
    angles = {**kick, **fins(TAU * t / 4, spread=burst, lift=.2 * settle)}
    angles["Head"] = (10 * burst - 4 * settle + kick["Head"][0], 0, 0)
    angles["Jaw"] = (-(2 + 20 * gape), 0, 0)
    angles["Fluke"] = (kick["Fluke"][0] + 16 * env(t, .2, .3, .7) - 12 * burst, 0, 0)
    return follow(LEAP, lead, spin, angles)


def bake(rig, clip, t):
    """Pose the rig; return the chest transform and each bone's rotation (body axes), in ANATOMY order."""
    made = clip(t)
    root, angles, turns = made if len(made) == 3 else (*made, {})
    quats = {}
    for name, _, _ in BONES[1:]:
        quats[name] = turns.get(name) or Euler([radians(a) for a in angles.get(name, (0, 0, 0))]).to_quaternion()
    chest = BONES[0][2]
    rig.matrix_world = root @ Matrix.Translation(-chest) if len(made) == 3 else Matrix.Translation(chest) @ root @ Matrix.Translation(-chest)
    bpy.context.view_layer.update()
    for name, _, _ in BONES[1:]:
        bone = rig.pose.bones[name]
        rest = rig.data.bones[name].matrix_local
        frame0 = rest.to_3x3().to_4x4()
        parent = bone.parent
        bone.matrix = parent.matrix @ parent.bone.matrix_local.inverted() @ rest @ (frame0.inverted() @ quats[name].to_matrix().to_4x4() @ frame0)
        bpy.context.view_layer.update()
    # The chest pivot in the clip's frame (for the swim clip: its offset from rest).
    return root, [quats[name] for name, _, _ in BONES[1:]]


def luau(pivot, quats):
    at, turn = pivot.translation, pivot.to_quaternion()

    def q(v):
        return "%.3f,%.3f,%.3f,%.3f" % (v.x, v.z, -v.y, v.w)

    return "{%.4f,%.4f,%.4f,%s,%s}" % (at.x, at.z, -at.y, q(turn), ",".join(q(v) for v in quats))


def main():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob)
    body_ob = skin()
    rig = skeleton([body_ob])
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
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (.04, .06, .12, 1)
    scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.4
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.data.energy = 3.2
    sun.rotation_euler = Euler((radians(38), radians(12), radians(-35)))
    scene.collection.objects.link(sun)
    camera = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    camera.data.type = "ORTHO"
    scene.collection.objects.link(camera)
    scene.camera = camera
    body_ob.data.materials.append(material("Clay", (.30, .40, .62), 0))
    bpy.ops.mesh.primitive_plane_add(size=30)
    water = bpy.context.object
    water.data.materials.append(material("Water", (.1, .5, .9), .6, .45))

    clips = (("Swim", swim, 4, (0, 0, 0), 1.5, .5), ("Dive", dive, DIVE_LENGTH, (0, -.45, .15), 2.3, .25), ("Leap", leap, LEAP_LENGTH, (0, .1, .45), 3.4, .28))
    lines = ["--!strict", "-- Baked by assets/blender/auras/aurora_whale_anim.py: do not edit by hand.",
             "-- One row per frame: the chest pivot (x, y, z, then its rotation qx, qy, qz, qw), then one rotation per bone",
             "-- after the first, in the order of the skeleton. Body lengths, game axes, nose toward -Z.",
             "return {", f"\trate = {RATE},",
             "\t-- Where she bursts out of the water, from the centre of her lap, when she rejoins it at angle 0.",
             "\tleapExit = { %.4f, %.4f }," % (LEAP_EXIT[0], -LEAP_EXIT[1])]
    for name, clip, length, target, span, step in clips:
        water.hide_render = name == "Swim"
        count = round(length * RATE)
        rows = [luau(*bake(rig, clip, i / RATE)) for i in range(count + (0 if name == "Swim" else 1))]
        lines += [f"\t{name} = {{"] + [f"\t\t{row}," for row in rows] + ["\t},"]
        for view, eye, stride in (("side", (6, 0, 0), 1), ("front", (3.2, 4.2, 1.6), 2)):
            if name == "Swim" and view == "front":
                continue
            for i in range(int(length / (step * stride) + 1e-6) + 1):
                bake(rig, clip, i * step * stride)
                camera.location = Vector(target) + Vector(eye)
                camera.rotation_euler = (-Vector(eye)).to_track_quat("-Z", "Y").to_euler()
                camera.data.ortho_scale = span
                scene.render.resolution_x, scene.render.resolution_y = 380, 330
                scene.render.filepath = str(PREVIEWS / f"_anim_{name}_{view}_{i:02d}.png")
                bpy.ops.render.render(write_still=True)
    lines += ["}", ""]
    (ROOT / "src" / "client" / "Modules" / "AuroraWhaleClips.luau").write_text("\n".join(lines))
    print("CLIPS", {name: round(length * RATE) for name, _, length, _, _, _ in clips})


main()
