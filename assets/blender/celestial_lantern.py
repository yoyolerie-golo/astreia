"""
ASTREIA - La Lanterne Céleste (World Phase 3)

Export: export/AstreiaLantern.fbx
Size: ~2.6 studs tall, ring handle on top (attach point at the top of the
handle, z ≈ 2.55). Hexagonal brass cage, frosted glass panels, a captive
star floating inside, crescent finial, little hanging charms.

Meshes: Frame_Metal (brass cage), Cap_Metal, Glass_Glass (set Transparency
~0.5 in Roblox), Star_Neon (inner light, add a PointLight to it),
Trim_Neon (glow lines), Base_Wood.

Run alone:  blender --background --factory-startup --python assets/blender/celestial_lantern.py
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy  # noqa: E402,F401

import astreia_common as A  # noqa: E402

SIDES = 6
BODY_R = 0.55
BODY_BOTTOM = 0.35
BODY_TOP = 1.55


def build():
    A.reset_scene()
    brass = A.material("Brass", A.PALETTE["brass"], metallic=0.85, roughness=0.3)
    brass_dark = A.material("BrassDark", A.PALETTE["brass_dark"], metallic=0.8, roughness=0.4)
    glass = A.material("Glass", A.PALETTE["glass"], roughness=0.1, alpha=0.35)
    star = A.material("StarCore", A.PALETTE["gold"], emission=6.0)
    trim = A.material("Trim", A.PALETTE["teal"], emission=3.0)
    wood = A.material("Wood", A.PALETTE["wood_dark"])

    height = BODY_TOP - BODY_BOTTOM
    mid_z = (BODY_TOP + BODY_BOTTOM) / 2

    # --- Base: stepped hexagonal foot
    base = [
        A.cylinder("Foot", BODY_R + 0.12, 0.12, verts=SIDES, loc=(0, 0, 0.06), mat=wood),
        A.cylinder("FootStep", BODY_R + 0.04, 0.12, verts=SIDES, loc=(0, 0, 0.18), mat=wood),
        A.cylinder("Plinth", BODY_R + 0.06, 0.1, verts=SIDES, loc=(0, 0, BODY_BOTTOM - 0.05), mat=wood),
    ]
    feet = [A.ico(f"Toe{i}", 0.07, subdiv=0, loc=(x * 1.25, y * 1.25, 0.03), mat=brass_dark)
            for i, (x, y, _) in enumerate(A.ring_points(BODY_R, 3, phase=math.pi / 6))]

    # --- Cage: vertical posts at the hexagon corners + rings
    frame = []
    corners = A.ring_points(BODY_R, SIDES)
    for i, (x, y, _) in enumerate(corners):
        frame.append(A.segment(f"Post{i}", (x, y, BODY_BOTTOM), (x, y, BODY_TOP), 0.035, verts=6, mat=brass))
    for z in (BODY_BOTTOM, mid_z, BODY_TOP):
        for i in range(SIDES):
            x0, y0, _ = corners[i]
            x1, y1, _ = corners[(i + 1) % SIDES]
            frame.append(A.segment(f"Rail{z:.2f}_{i}", (x0, y0, z), (x1, y1, z), 0.025, verts=6, mat=brass))

    # --- Glass panels: a slightly smaller hexagonal prism
    glass_body = A.cylinder("GlassBody", BODY_R - 0.03, height - 0.04, verts=SIDES, loc=(0, 0, mid_z), mat=glass)

    # --- Inner captive star + glow core
    star_obj = A.star_mesh("InnerStar", outer=0.28, inner=0.12, thickness=0.09, loc=(0, 0, mid_z + 0.05), rot=(0, 0, 0.3), mat=star)
    core = A.ico("InnerGlow", 0.11, subdiv=1, loc=(0, 0, mid_z + 0.05), mat=star)
    sparks = [A.ico(f"Spark{i}", 0.035, subdiv=0, loc=(x, y, mid_z + 0.05 + (0.15 if i % 2 else -0.15)), mat=star)
              for i, (x, y, _) in enumerate(A.ring_points(0.3, 4, phase=0.4))]

    # --- Glow trim lines on the cage (aurora teal)
    trims = [A.torus("TrimLow", BODY_R + 0.02, 0.018, major_seg=SIDES, minor_seg=4, loc=(0, 0, BODY_BOTTOM + 0.06), mat=trim),
             A.torus("TrimHigh", BODY_R + 0.02, 0.018, major_seg=SIDES, minor_seg=4, loc=(0, 0, BODY_TOP - 0.06), mat=trim)]

    # --- Cap: hexagonal roof + ring handle + crescent finial
    cap = [
        A.cylinder("CapRim", BODY_R + 0.1, 0.08, verts=SIDES, loc=(0, 0, BODY_TOP + 0.04), mat=brass),
        A.cone("Roof", BODY_R + 0.08, 0.45, verts=SIDES, loc=(0, 0, BODY_TOP + 0.3), mat=brass),
        A.cylinder("Chimney", 0.08, 0.12, verts=SIDES, loc=(0, 0, BODY_TOP + 0.55), mat=brass_dark),
        A.torus("HandleRing", 0.2, 0.035, major_seg=14, minor_seg=5, loc=(0, 0, BODY_TOP + 0.82), rot=(math.pi / 2, 0, 0), mat=brass_dark),
    ]
    # Eaves: little upturned tips at each roof corner
    for i, (x, y, _) in enumerate(A.ring_points(BODY_R + 0.12, SIDES)):
        cap.append(A.ico(f"Eave{i}", 0.045, subdiv=1, loc=(x, y, BODY_TOP + 0.1), mat=brass))

    # --- Hanging charms (two tiny stars on chains)
    charms = []
    chains = []
    for side in (-1, 1):
        top = (side * (BODY_R + 0.08), 0, BODY_TOP)
        bottom = (side * (BODY_R + 0.12), 0, BODY_TOP - 0.3)
        chains.append(A.segment(f"Chain{side}", top, bottom, 0.008, verts=4, mat=brass_dark))
        charms.append(A.star_mesh(f"Charm{side}", outer=0.07, inner=0.03, thickness=0.02,
                                  loc=(bottom[0], 0, bottom[2] - 0.06), mat=trim))

    A.join(base, "Base_Wood")
    A.join(frame + feet + chains, "Frame_Metal")
    A.join(cap, "Cap_Metal")
    A.join([glass_body], "Glass_Glass")
    A.join([star_obj, core] + sparks, "Star_Neon")
    A.join(trims + charms, "Trim_Neon")
    A.render_preview("AstreiaLantern")
    A.export_fbx("AstreiaLantern")


if __name__ == "__main__":
    build()
