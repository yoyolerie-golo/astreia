"""
ASTREIA - Esprit Compagnon "Lumi" (World Phase 3)

Export: export/AstreiaCompanion.fbx
Size: ~1.4 studs (body Ø1.1), same scale as AssetModels.CreateCompanion so it
can replace the procedural body. The face looks toward Blender -Y; after
import, check it faces the model's front (-Z) and rotate 180° if needed.

A round, slightly pear-shaped glowing spirit: big shiny eyes, blush, little
leaf ears, a curled antenna holding a star bud, a wispy curled tail and two
tiny stubby arms.

Meshes: Body_Neon (main glow, tint per aura), Belly_Neon, Eyes_SmoothPlastic,
Shine_Neon (eye highlights), Blush_Neon, Ears_Neon, Antenna_Neon,
Bud_Neon (star bud, accent colour), Tail_Neon.

Run alone:  blender --background --factory-startup --python assets/blender/companion_spirit.py
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import astreia_common as A  # noqa: E402


def pear_body(name, mat):
    """Icosphere squashed into a soft pear: wider bottom, rounder top."""
    obj = A.ico(name, 0.55, subdiv=3, mat=mat)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    for v in bm.verts:
        z = v.co.z
        widen = 1.0 + max(0.0, -z) * 0.25
        v.co.x *= widen
        v.co.y *= widen
        v.co.z *= 0.95
    bm.to_mesh(obj.data)
    bm.free()
    return obj


def tail(name, mat, segments=7):
    """Tapered curl behind the body (chain of shrinking icospheres)."""
    parts = []
    for i in range(segments):
        t = i / (segments - 1)
        angle = t * math.pi * 1.2
        r = 0.16 * (1 - t * 0.75)
        pos = (math.sin(angle) * 0.25, 0.5 + t * 0.45, -0.25 + math.sin(angle * 0.9) * 0.35 + t * 0.3)
        parts.append(A.ico(f"{name}{i}", r, subdiv=1, loc=pos, mat=mat))
    return parts


def build():
    A.reset_scene()
    body_mat = A.material("Body", A.PALETTE["aurora"], emission=1.6, roughness=0.4)
    belly_mat = A.material("Belly", A.PALETTE["cream"], emission=1.0)
    eye_mat = A.material("Eye", A.PALETTE["eye"], roughness=0.2)
    shine_mat = A.material("Shine", (1, 1, 1, 1), emission=4.0)
    blush_mat = A.material("Blush", A.PALETTE["rose"], emission=1.2)
    bud_mat = A.material("Bud", A.PALETTE["gold"], emission=5.0)

    body = pear_body("Body", body_mat)
    belly = A.uv_sphere("Belly", 0.2, segments=12, rings=8, loc=(0, -0.47, -0.24), scale=(1.1, 0.25, 0.75), mat=belly_mat)
    mouth = A.uv_sphere("Mouth", 0.045, segments=8, rings=4, loc=(0, -0.545, -0.02), scale=(1.4, 0.4, 0.7), mat=eye_mat)

    eyes, shines, blush = [], [], []
    for side in (-1, 1):
        eyes.append(A.uv_sphere(f"Eye{side}", 0.11, segments=10, rings=6, loc=(side * 0.19, -0.45, 0.12), scale=(0.85, 0.55, 1.15), mat=eye_mat))
        shines.append(A.ico(f"Shine{side}", 0.035, subdiv=1, loc=(side * 0.19 + 0.035, -0.52, 0.18), mat=shine_mat))
        shines.append(A.ico(f"ShineSmall{side}", 0.018, subdiv=0, loc=(side * 0.19 - 0.03, -0.52, 0.07), mat=shine_mat))
        blush.append(A.uv_sphere(f"Blush{side}", 0.07, segments=8, rings=4, loc=(side * 0.33, -0.4, -0.02), scale=(1.2, 0.4, 0.7), mat=blush_mat))

    # Leaf-shaped ears (flattened 4-sided cones)
    ears = []
    for side in (-1, 1):
        # Soft rounded leaf: a squashed icosphere tilted outward.
        ear = A.ico(f"Ear{side}", 0.13, subdiv=2, loc=(side * 0.32, 0.03, 0.52), rot=(0, side * math.radians(-35), 0), mat=body_mat)
        ear.scale = (0.75, 0.4, 1.35)
        ears.append(ear)

    # Stubby arms
    arms = [A.ico(f"Arm{side}", 0.09, subdiv=1, loc=(side * 0.5, -0.12, -0.18), scale=(1, 1, 1.4), mat=body_mat) for side in (-1, 1)]

    # Curled antenna (chain of thin segments) + star bud
    antenna = []
    pts = [Vector((0, 0.02, 0.5)), Vector((0, 0.06, 0.72)), Vector((0, 0.16, 0.88)), Vector((0, 0.08, 1.0))]
    for i in range(len(pts) - 1):
        antenna.append(A.segment(f"Antenna{i}", pts[i], pts[i + 1], 0.025, verts=5, mat=body_mat))
    bud = A.star_mesh("Bud", outer=0.13, inner=0.06, thickness=0.05, loc=pts[-1] + Vector((0, 0, 0.08)), mat=bud_mat)

    tail_parts = tail("Tail", body_mat)

    A.join([body] + arms, "Body_Neon")
    A.join([belly], "Belly_Neon")
    A.join(eyes + [mouth], "Eyes_SmoothPlastic")
    A.join(shines, "Shine_Neon")
    A.join(blush, "Blush_Neon")
    A.join(ears, "Ears_Neon")
    A.join(antenna, "Antenna_Neon")
    A.join([bud], "Bud_Neon")
    A.join(tail_parts, "Tail_Neon")
    A.render_preview("AstreiaCompanion", azimuth=1.25, elevation=0.25, distance_factor=2.6)
    A.export_fbx("AstreiaCompanion")


if __name__ == "__main__":
    build()
