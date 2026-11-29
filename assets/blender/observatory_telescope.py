"""
ASTREIA - Le Télescope de l'Observatoire (World Phase 3)

Export: export/AstreiaTelescope.fbx
Size: ~11 studs tall on its tripod, tube ~9 studs. Fits the Observatory
plaza (MapBuilder puts the procedural telescope at Sanctuary centre + (0, 1.4, -12);
replace it with this mesh, origin = between the tripod feet on the ground).
The tube points toward Blender -Y and up 38°. After import, rotate the
model around Y if the tube does not face north (-Z) on the plaza.

Meshes: Tube_Metal (brass), Bands_Metal (violet-steel rings), Tripod_Wood,
Mount_Metal, Lens_Neon (objective glow), Stars_Neon (constellation
ornaments), Dial_Metal (star-chart disc on the mount).

Run alone:  blender --background --factory-startup --python assets/blender/observatory_telescope.py
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import astreia_common as A  # noqa: E402

MOUNT = Vector((0, 0, 6.2))
TILT = math.radians(38)
TUBE_LEN = 9.0


def along_tube(distance, radial=(0, 0)):
    """Point at `distance` along the tube axis from the mount (+ toward the objective)."""
    axis = Vector((0, -math.cos(TILT), math.sin(TILT)))
    side = Vector((1, 0, 0))
    up = axis.cross(side).normalized()
    return MOUNT + axis * distance + side * radial[0] + up * radial[1]


def tube_section(name, start, end, r0, r1, mat, verts=12):
    p0 = along_tube(start)
    p1 = along_tube(end)
    obj = A.cylinder(name, r0, (p1 - p0).length, verts=verts, loc=(p0 + p1) / 2, mat=mat, radius_top=r1)
    obj.rotation_euler = (p1 - p0).to_track_quat("Z", "Y").to_euler()
    return obj


def build():
    A.reset_scene()
    brass = A.material("Brass", A.PALETTE["brass"], metallic=0.9, roughness=0.25)
    steel = A.material("VioletSteel", A.PALETTE["violet"], metallic=0.7, roughness=0.35)
    wood = A.material("Wood", A.PALETTE["wood"])
    lens = A.material("Lens", A.PALETTE["teal"], emission=6.0)
    stars = A.material("Stars", A.PALETTE["gold"], emission=4.0)
    dial = A.material("Dial", A.PALETTE["night"], metallic=0.4)

    # --- Tripod: three legs with feet + a spreader ring
    tripod = []
    feet_pts = A.ring_points(3.0, 3, z=0.0, phase=math.pi / 2)
    hub = MOUNT - Vector((0, 0, 0.6))
    for i, foot in enumerate(feet_pts):
        tripod.append(A.segment(f"Leg{i}", foot, hub, 0.16, verts=6, mat=wood))
        tripod.append(A.cylinder(f"Foot{i}", 0.28, 0.18, verts=6, loc=(foot[0], foot[1], 0.09), mat=wood))
    spreader_z = 2.4
    spread_r = 3.0 * (1 - spreader_z / hub.z)
    spreader = [A.torus("Spreader", spread_r, 0.06, major_seg=12, minor_seg=4, loc=(0, 0, spreader_z), mat=steel)]

    # --- Mount: hub, yoke, star-chart dial
    mount = [
        A.cylinder("Hub", 0.4, 0.6, verts=8, loc=hub + Vector((0, 0, 0.1)), mat=brass),
        A.ico("Pivot", 0.45, subdiv=1, loc=MOUNT, mat=brass),
    ]
    for side in (-1, 1):
        mount.append(A.box(f"Yoke{side}", (0.12, 0.5, 0.9), loc=MOUNT + Vector((side * 0.55, 0, 0.1)), mat=brass))
    dial_disc = A.cylinder("StarChart", 0.75, 0.06, verts=16, loc=MOUNT + Vector((0.72, 0, 0)), rot=(0, math.pi / 2, 0), mat=dial)

    # --- Tube: tapered brass sections + flared dew shield
    tube = [
        tube_section("Eyepiece", -3.4, -2.6, 0.18, 0.22, brass, verts=10),
        tube_section("Focuser", -2.6, -1.9, 0.32, 0.35, brass),
        tube_section("TubeRear", -1.9, 1.5, 0.48, 0.55, brass),
        tube_section("TubeFront", 1.5, 4.6, 0.55, 0.62, brass),
        tube_section("DewShield", 4.6, 5.6, 0.62, 0.78, brass),
    ]
    bands = []
    for i, d in enumerate((-1.9, -0.2, 1.5, 3.1, 4.6)):
        p = along_tube(d)
        b = A.torus(f"Band{i}", 0.6 if d > 0 else 0.54, 0.07, major_seg=16, minor_seg=4, loc=p, mat=steel)
        b.rotation_euler = (along_tube(d + 1) - p).to_track_quat("Z", "Y").to_euler()
        bands.append(b)
    knob_p = along_tube(-2.25, (0.42, 0))
    bands.append(A.cylinder("FocusKnob", 0.12, 0.18, verts=8, loc=knob_p, rot=(0, math.pi / 2, 0), mat=steel))
    # Finder scope on top
    finder = tube_section("Finder", -1.0, 1.0, 0.12, 0.14, brass, verts=8)
    finder.location = finder.location + (along_tube(0, (0, 0.75)) - along_tube(0))
    tube.append(finder)

    # --- Lens glow at the objective
    # Just in front of the dew shield's end cap so the glow is visible.
    lens_obj = A.cylinder("Objective", 0.7, 0.05, verts=16, loc=along_tube(5.63), mat=lens)
    lens_obj.rotation_euler = (along_tube(6) - along_tube(5)).to_track_quat("Z", "Y").to_euler()

    # --- Constellation ornaments: stars on the tube and the dial
    ornaments = []
    for i, d in enumerate((0.3, 0.9, 2.2, 3.6)):
        p = along_tube(d, (0.57 * math.cos(i * 1.7), 0.57 * math.sin(i * 1.7)))
        ornaments.append(A.star_mesh(f"TubeStar{i}", outer=0.12, inner=0.05, thickness=0.03, loc=p, mat=stars))
    for i, (x, y, _) in enumerate(A.ring_points(0.5, 5, phase=0.3)):
        ornaments.append(A.ico(f"DialStar{i}", 0.04, subdiv=0, loc=MOUNT + Vector((0.76, x, y)), mat=stars))

    A.join(tripod, "Tripod_Wood")
    A.join(mount + spreader, "Mount_Metal")
    A.join([dial_disc], "Dial_Metal")
    A.join(tube, "Tube_Metal")
    A.join(bands, "Bands_Metal")
    A.join([lens_obj], "Lens_Neon")
    A.join(ornaments, "Stars_Neon")
    A.render_preview("AstreiaTelescope", azimuth=1.9, elevation=0.3)
    A.export_fbx("AstreiaTelescope")


if __name__ == "__main__":
    build()
