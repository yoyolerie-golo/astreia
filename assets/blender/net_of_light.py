"""
ASTREIA - Filet à Lumière, 3 upgrade tiers (World Phase 3)

Exports (export/):
  AstreiaNet_T1_Osier.fbx     StarterNet   "Filet d'Osier Stellaire"   wood + wicker, star charm
  AstreiaNet_T2_Soie.fbx      SilkweaveNet "Filet de Soie Lunaire"     silver hoop, silk mesh, crescent moon
  AstreiaNet_T3_Aurore.fbx    AuroraNet    "Filet Tissé d'Aurore"      brass hoop with crystals, aurora mesh

Size: ~5 studs long (handle 3.2 + hoop Ø1.7). Grip at the origin, so a
Tool's Handle / grip attachment sits at (0, 0, 0). Mesh names end with the
Roblox material to use (_Wood, _Metal, _Neon, _Fabric, _Glass).

Run alone:  blender --background --factory-startup --python assets/blender/net_of_light.py
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bmesh  # noqa: E402
import bpy  # noqa: E402

import astreia_common as A  # noqa: E402

HANDLE_LEN = 3.2
HOOP_R = 0.85
HOOP_CENTER = (0.0, 0.0, HANDLE_LEN + HOOP_R)


def net_bag(name, radius, depth, center, cord, mat, segments=14, rings=10):
    """Half sphere behind the hoop (toward -Y) turned into a cord lattice."""
    obj = A.uv_sphere(name, radius, segments=segments, rings=rings, mat=mat)
    obj.rotation_euler = (math.pi / 2, 0, 0)  # poles along Y
    A.apply_transforms([obj])
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    doomed = [v for v in bm.verts if v.co.y > 0.001]
    bmesh.ops.delete(bm, geom=doomed, context="VERTS")
    for v in bm.verts:
        v.co.y *= depth / radius
        # Soft sag: the bag droops a little at the bottom.
        v.co.z -= (abs(v.co.y) / depth) ** 2 * 0.25
    bm.to_mesh(obj.data)
    bm.free()
    obj.location = center
    A.wireframe(obj, cord)
    return obj


def arc(name, major, minor, start_deg, end_deg, loc, rot, mat, segments=10, minor_seg=6):
    """Partial torus (used for the crescent moon)."""
    obj = A.torus(name, major, minor, major_seg=segments * 2, minor_seg=minor_seg, mat=mat)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    doomed = []
    for v in bm.verts:
        a = math.degrees(math.atan2(v.co.y, v.co.x)) % 360
        if not (start_deg <= a <= end_deg):
            doomed.append(v)
    bmesh.ops.delete(bm, geom=doomed, context="VERTS")
    bm.to_mesh(obj.data)
    bm.free()
    obj.location = loc
    obj.rotation_euler = rot
    return obj


def handle(prefix, wood_mat, band_mat, grip_mat):
    parts_wood = [
        A.cylinder(f"{prefix}Shaft", 0.09, HANDLE_LEN, verts=8, loc=(0, 0, HANDLE_LEN / 2), mat=wood_mat),
        A.ico(f"{prefix}Pommel", 0.16, subdiv=1, loc=(0, 0, -0.05), mat=wood_mat),
    ]
    bands = [
        A.torus(f"{prefix}Band{i}", 0.1, 0.03, major_seg=10, minor_seg=4, loc=(0, 0, z), mat=band_mat)
        for i, z in enumerate((0.15, HANDLE_LEN - 0.12))
    ]
    grip = [
        A.torus(f"{prefix}Grip{i}", 0.1, 0.025, major_seg=10, minor_seg=4, loc=(0, 0, 0.45 + i * 0.12), mat=grip_mat)
        for i in range(6)
    ]
    collar = A.cylinder(f"{prefix}Collar", 0.13, 0.25, verts=8, loc=(0, 0, HANDLE_LEN), mat=band_mat, radius_top=0.08)
    return parts_wood, bands + [collar], grip


def build_tier1():
    A.reset_scene()
    wood = A.material("Wood", A.PALETTE["wood"])
    wicker = A.material("Wicker", A.PALETTE["wood_dark"])
    cord = A.material("Cord", A.PALETTE["net_cord"], roughness=0.9)
    glow = A.material("Glow", A.PALETTE["gold"], emission=4.0)

    woods, bands, grip = handle("T1_", wood, wicker, cord)
    hoop = A.torus("Hoop", HOOP_R, 0.07, major_seg=20, minor_seg=6, loc=HOOP_CENTER,
                   rot=(math.pi / 2, 0, 0), mat=wicker)
    # Wicker wraps around the hoop
    wraps = []
    for i in range(10):
        a = i * 2 * math.pi / 10
        x = math.cos(a) * HOOP_R
        z = HOOP_CENTER[2] + math.sin(a) * HOOP_R
        wraps.append(A.torus(f"Wrap{i}", 0.085, 0.022, major_seg=8, minor_seg=4, loc=(x, 0, z),
                             rot=(0, -a, 0), mat=wicker))
    bag = net_bag("Bag", HOOP_R * 0.97, 1.5, HOOP_CENTER, 0.022, cord)
    charm = A.star_mesh("Charm", outer=0.18, inner=0.08, thickness=0.05,
                        loc=(HOOP_R * 0.7, 0.05, HOOP_CENTER[2] - HOOP_R * 0.75), mat=glow)
    string = A.segment("CharmString", (HOOP_R * 0.62, 0, HOOP_CENTER[2] - HOOP_R * 0.55),
                       (HOOP_R * 0.7, 0.05, HOOP_CENTER[2] - HOOP_R * 0.62), 0.01, mat=cord)

    A.join(woods, "Handle_Wood")
    A.join(bands + [hoop] + wraps, "Hoop_Wood")
    A.join(grip + [bag, string], "Net_Fabric")
    A.join([charm], "Charm_Neon")
    A.render_preview("AstreiaNet_T1_Osier")
    A.export_fbx("AstreiaNet_T1_Osier")


def build_tier2():
    A.reset_scene()
    silver = A.material("Silver", A.PALETTE["silver"], metallic=0.8, roughness=0.3)
    wood = A.material("WoodDark", A.PALETTE["wood_dark"])
    silk = A.material("Silk", A.PALETTE["silk"], emission=0.6, roughness=0.4)
    moon = A.material("Moon", A.PALETTE["ice"], emission=4.0)

    woods, bands, grip = handle("T2_", wood, silver, silk)
    hoop = A.torus("Hoop", HOOP_R, 0.075, major_seg=24, minor_seg=6, loc=HOOP_CENTER, rot=(math.pi / 2, 0, 0), mat=silver)
    inner = A.torus("HoopInner", HOOP_R - 0.11, 0.025, major_seg=24, minor_seg=4, loc=HOOP_CENTER, rot=(math.pi / 2, 0, 0), mat=silver)
    bag = net_bag("Bag", HOOP_R * 0.95, 1.7, HOOP_CENTER, 0.018, silk, segments=18, rings=12)
    crescent = arc("Crescent", 0.26, 0.07, 40, 320, (0, 0.02, HOOP_CENTER[2] + HOOP_R + 0.28), (math.pi / 2, 0, math.pi / 2), moon)
    # Two silk ribbons fluttering from the collar
    ribbons = []
    for side in (-1, 1):
        for k in range(5):
            ribbons.append(A.box(f"Ribbon{side}_{k}", (0.12, 0.015, 0.22),
                                 loc=(side * (0.12 + k * 0.05), -0.05 - k * 0.04, HANDLE_LEN - 0.15 - k * 0.2),
                                 rot=(0.3, side * 0.2 * k, side * 0.4), mat=silk))

    A.join(woods, "Handle_Wood")
    A.join(bands + [hoop, inner], "Hoop_Metal")
    A.join(grip + [bag] + ribbons, "Net_Fabric")
    A.join([crescent], "Crescent_Neon")
    A.render_preview("AstreiaNet_T2_Soie")
    A.export_fbx("AstreiaNet_T2_Soie")


def build_tier3():
    A.reset_scene()
    brass = A.material("Brass", A.PALETTE["brass"], metallic=0.85, roughness=0.3)
    night = A.material("NightWood", A.PALETTE["night"])
    aurora = A.material("Aurora", A.PALETTE["aurora"], emission=3.0)
    crystal = A.material("Crystal", A.PALETTE["teal"], emission=5.0)
    violet = A.material("Violet", A.PALETTE["violet"], emission=2.0)

    woods, bands, grip = handle("T3_", night, brass, violet)
    hoop = A.torus("Hoop", HOOP_R, 0.08, major_seg=28, minor_seg=6, loc=HOOP_CENTER, rot=(math.pi / 2, 0, 0), mat=brass)
    # Filigree spokes on the hoop (decorative)
    spokes = []
    for i in range(12):
        a = i * 2 * math.pi / 12
        p0 = (math.cos(a) * (HOOP_R - 0.02), 0.0, HOOP_CENTER[2] + math.sin(a) * (HOOP_R - 0.02))
        p1 = (math.cos(a) * (HOOP_R + 0.14), 0.0, HOOP_CENTER[2] + math.sin(a) * (HOOP_R + 0.14))
        spokes.append(A.segment(f"Spoke{i}", p0, p1, 0.02, mat=brass))
    crystals = []
    for i in range(6):
        a = math.pi / 2 + i * 2 * math.pi / 6
        crystals.append(A.ico(f"Gem{i}", 0.07, subdiv=0, loc=(math.cos(a) * (HOOP_R + 0.16), 0, HOOP_CENTER[2] + math.sin(a) * (HOOP_R + 0.16)),
                              scale=(1, 1, 1.6), mat=crystal))
    top = A.ico("TopCrystal", 0.14, subdiv=0, loc=(0, 0, HOOP_CENTER[2] + HOOP_R + 0.4), scale=(1, 1, 2.2), mat=crystal)
    bag = net_bag("Bag", HOOP_R * 0.96, 1.9, HOOP_CENTER, 0.02, aurora, segments=20, rings=14)
    # Aurora ribbon trailing behind the bag
    ribbon = []
    for k in range(9):
        t = k / 8
        # Overlapping strips along -Y, twisting slowly: reads as one ribbon.
        ribbon.append(A.box(f"AuroraRibbon{k}", (0.42 - t * 0.25, 0.34, 0.025),
                            loc=(math.sin(t * 3) * 0.2, -1.45 - t * 1.25, HOOP_CENTER[2] - 0.35 + math.sin(t * 4) * 0.18),
                            rot=(0.25 + math.sin(t * 5) * 0.2, t * 1.4, 0.0), mat=aurora))

    A.join(woods, "Handle_Wood")
    A.join(bands + [hoop] + spokes, "Hoop_Metal")
    A.join(grip, "Grip_Fabric")
    A.join([bag] + ribbon, "Net_Neon")
    A.join(crystals + [top], "Crystals_Neon")
    A.render_preview("AstreiaNet_T3_Aurore")
    A.export_fbx("AstreiaNet_T3_Aurore")


def main():
    build_tier1()
    build_tier2()
    build_tier3()


if __name__ == "__main__":
    main()
