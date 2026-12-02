"""Sculpt all meshes, textures, clay previews, look renders, and metrics.json
for the ASTREIA celestial aura: "Petales de la Lune de Sang" (BloodPetals).

Run with:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 \\
        --python /home/thxo/.cache/astreia-night/cand/petals/sculpt.py
"""

from __future__ import annotations

import json
import math
import sys
from math import acos, atan2, cos, exp, pi, radians, sin, sqrt, tau
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

OUT = Path("/home/thxo/.cache/astreia-night/cand/petals")

# =============================================================================
# SHARED ASTRONOMICAL DEFINITIONS (synchronized across MoonShell, MoonInlay, MoonMap)
# =============================================================================

# Hero hemisphere faces Blender -Y (Roblox +Z).
# Spherical coords: lon = 0 at +X, lon = -90 deg at -Y (hero front),
# lat = +90 deg at +Z (north pole), lat = -90 deg at -Z (south pole).
MOON_MARIA = [
    # (lat_deg, lon_deg, ang_rad_deg, depth)
    (20.0, -112.0, 29.0, 0.025),   # Mare Sanguinis (upper-left hero)
    (-15.0, -70.0, 25.0, 0.022),   # Mare Rosae (lower-right hero)
    (10.0, -50.0, 21.0, 0.019),    # Mare Umbrae (right limb)
    (36.0, -68.0, 19.0, 0.018),    # Northern basin
    (-32.0, -116.0, 23.0, 0.020),  # Southern sea
    (12.0, 65.0, 30.0, 0.022),     # Far-side mare 1
    (-20.0, 130.0, 26.0, 0.020),   # Far-side mare 2
]

MOON_CRATERS = [
    # (lat_deg, lon_deg, ang_rad_deg, bowl_depth, rim_height, has_inlay_ring)
    (14.0, -82.0, 13.0, 0.036, 0.015, True),    # Primary hero crater (upper center-right)
    (-22.0, -98.0, 9.8, 0.030, 0.013, True),    # Lower-left hero crater
    (36.0, -104.0, 6.8, 0.024, 0.010, True),    # Upper-left medium crater
    (-6.0, -55.0, 7.6, 0.026, 0.011, True),     # Right-side crater
    (-37.0, -68.0, 5.4, 0.020, 0.009, True),    # Small southern crater
    (27.0, -56.0, 4.8, 0.018, 0.008, True),     # Small upper-right crater
    (10.0, 88.0, 12.0, 0.028, 0.012, False),    # Far-side sculpted crater
]


def sph_to_vec(lat_deg: float, lon_deg: float) -> Vector:
    lat = radians(lat_deg)
    lon = radians(lon_deg)
    cl = cos(lat)
    return Vector((cl * cos(lon), cl * sin(lon), sin(lat)))


# =============================================================================
# GEOMETRY BUILDER UTILITIES (Watertight Manifold, Smooth/Sharp, Parallel Transport)
# =============================================================================


class MeshBuilder:
    def __init__(self, name: str):
        self.name = name
        self.verts: list[tuple[float, float, float]] = []
        self.faces: list[tuple[int, ...]] = []
        self.smooth: list[bool] = []

    def add_vert(self, p) -> int:
        idx = len(self.verts)
        self.verts.append((float(p[0]), float(p[1]), float(p[2])))
        return idx

    def add_face(self, idxs: tuple[int, ...], smooth: bool = True):
        self.faces.append(idxs)
        self.smooth.append(smooth)

    def add_tube(
        self,
        pts: list[Vector],
        radii: list[float],
        sides: int = 6,
        closed: bool = False,
        cap_ends: bool = True,
        smooth: bool = True,
        aspect: float = 1.0,
        normal_hints: list[Vector] | None = None,
        phase: float = 0.0,
    ):
        """Sweep a closed-ring tube along `pts` using Bishop parallel transport
        or explicit surface `normal_hints` (aspect stretches along normal)."""
        n = len(pts)
        assert n >= 2 and len(radii) == n

        tangents: list[Vector] = []
        for i in range(n):
            if closed:
                t = pts[(i + 1) % n] - pts[(i - 1) % n]
            elif i == 0:
                t = pts[1] - pts[0]
            elif i == n - 1:
                t = pts[-1] - pts[-2]
            else:
                t = pts[i + 1] - pts[i - 1]
            if t.length < 1e-8:
                t = Vector((0, 0, 1))
            else:
                t.normalize()
            tangents.append(t)

        u_vecs: list[Vector] = []
        v_vecs: list[Vector] = []
        for i in range(n):
            t = tangents[i]
            if normal_hints is not None:
                nh = normal_hints[i]
                u = nh - t * nh.dot(t)
                if u.length < 1e-6:
                    u = Vector((0, 0, 1)) - t * t.z
                    if u.length < 1e-6:
                        u = Vector((1, 0, 0)) - t * t.x
                u.normalize()
                v = t.cross(u).normalized()
            else:
                if i == 0:
                    ref = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))
                    u = (ref - t * ref.dot(t)).normalized()
                else:
                    prev_u = u_vecs[-1]
                    u = prev_u - t * prev_u.dot(t)
                    if u.length < 1e-6:
                        u = Vector((0, 0, 1)) - t * t.z
                    u.normalize()
                v = t.cross(u).normalized()
            u_vecs.append(u)
            v_vecs.append(v)

        rings: list[list[int]] = []
        for i in range(n):
            r = radii[i]
            ring: list[int] = []
            for s in range(sides):
                a = phase + s * tau / sides
                off = u_vecs[i] * (cos(a) * r * aspect) + v_vecs[i] * (sin(a) * r)
                ring.append(self.add_vert(pts[i] + off))
            rings.append(ring)

        seg_count = n if closed else n - 1
        for i in range(seg_count):
            r0 = rings[i]
            r1 = rings[(i + 1) % n]
            for s in range(sides):
                s2 = (s + 1) % sides
                self.add_face((r0[s], r0[s2], r1[s2], r1[s]), smooth=smooth)

        if not closed and cap_ends:
            tip0 = pts[0] - tangents[0] * (radii[0] * 0.72)
            c0 = self.add_vert(tip0)
            for s in range(sides):
                s2 = (s + 1) % sides
                self.add_face((c0, rings[0][s2], rings[0][s]), smooth=smooth)

            tip1 = pts[-1] + tangents[-1] * (radii[-1] * 0.72)
            c1 = self.add_vert(tip1)
            for s in range(sides):
                s2 = (s + 1) % sides
                self.add_face((c1, rings[-1][s], rings[-1][s2]), smooth=smooth)

    def add_bead(
        self,
        center: Vector,
        normal: Vector,
        radius: float,
        z_scale: float = 0.85,
        u_segs: int = 10,
        v_segs: int = 6,
    ):
        n = normal.normalized()
        ref = Vector((0, 0, 1)) if abs(n.z) < 0.9 else Vector((1, 0, 0))
        t1 = (ref - n * ref.dot(n)).normalized()
        t2 = n.cross(t1).normalized()

        south = self.add_vert(center - n * (radius * z_scale))
        north = self.add_vert(center + n * (radius * z_scale))
        rings: list[list[int]] = []
        for iv in range(1, v_segs):
            phi = -pi / 2 + pi * iv / v_segs
            cp, sp = cos(phi), sin(phi)
            ring = []
            for iu in range(u_segs):
                th = iu * tau / u_segs
                p = center + (t1 * cos(th) + t2 * sin(th)) * (radius * cp) + n * (radius * z_scale * sp)
                ring.append(self.add_vert(p))
            rings.append(ring)

        for iu in range(u_segs):
            iu2 = (iu + 1) % u_segs
            self.add_face((south, rings[0][iu2], rings[0][iu]), smooth=True)
            self.add_face((north, rings[-1][iu], rings[-1][iu2]), smooth=True)
        for iv in range(len(rings) - 1):
            for iu in range(u_segs):
                iu2 = (iu + 1) % u_segs
                self.add_face(
                    (rings[iv][iu], rings[iv][iu2], rings[iv + 1][iu2], rings[iv + 1][iu]),
                    smooth=True,
                )

    def add_star(
        self,
        center: Vector,
        normal: Vector,
        tangent: Vector,
        r_outer: float,
        r_inner: float,
        half_thick: float,
        points: int = 4,
        elongate: float = 1.0,
        alt_scale: float = 1.0,
        bot_thick: float | None = None,
    ):
        """Crisp faceted 3D diamond/astroid star (4-point or 8-point, never 5 or 6)."""
        n = normal.normalized()
        t1 = (tangent - n * tangent.dot(n)).normalized()
        t2 = n.cross(t1).normalized()

        bt = half_thick if bot_thick is None else bot_thick
        top = self.add_vert(center + n * half_thick)
        bot = self.add_vert(center - n * bt)
        rim: list[int] = []
        total = points * 2
        for i in range(total):
            a = i * tau / total
            if i % 2 == 0:
                ray_idx = i // 2
                r = r_outer * (alt_scale if (points == 8 and ray_idx % 2 == 1) else 1.0)
            else:
                r = r_inner
            x = cos(a) * r * elongate
            y = sin(a) * r
            rim.append(self.add_vert(center + t1 * x + t2 * y))

        for i in range(total):
            i2 = (i + 1) % total
            self.add_face((top, rim[i], rim[i2]), smooth=False)
            self.add_face((bot, rim[i2], rim[i]), smooth=False)

    def add_ring(
        self,
        center: Vector,
        normal: Vector,
        radius: float,
        tube_rad: float,
        tube_z: float,
        segs: int = 36,
        sides: int = 4,
        smooth: bool = True,
        phase: float = 0.0,
    ):
        n = normal.normalized()
        ref = Vector((0, 0, 1)) if abs(n.z) < 0.9 else Vector((1, 0, 0))
        t1 = (ref - n * ref.dot(n)).normalized()
        t2 = n.cross(t1).normalized()
        pts = [center + (t1 * cos(i * tau / segs) + t2 * sin(i * tau / segs)) * radius for i in range(segs)]
        norms = [n for _ in range(segs)]
        aspect = tube_z / max(tube_rad, 1e-6)
        self.add_tube(pts, [tube_rad] * segs, sides=sides, closed=True, smooth=smooth, aspect=aspect, normal_hints=norms, phase=phase)

    def add_crescent(
        self,
        center: Vector,
        normal: Vector,
        tangent: Vector,
        radius: float,
        max_width: float,
        half_thick: float,
        span_deg: float = 235.0,
        segs: int = 24,
        rot_deg: float = 0.0,
        surface_fn=None,
    ):
        """Sculpted 3D crescent moon with sharp tapering horns and faceted ridge.
        If `surface_fn` is provided, projects each arc point cleanly onto the curved surface!"""
        n = normal.normalized()
        t1 = (tangent - n * tangent.dot(n)).normalized()
        t2 = n.cross(t1).normalized()
        rot = radians(rot_deg)
        c1 = t1 * cos(rot) + t2 * sin(rot)
        c2 = -t1 * sin(rot) + t2 * cos(rot)

        span = radians(span_deg)
        pts: list[Vector] = []
        rads: list[float] = []
        norms: list[Vector] = []
        for i in range(segs + 1):
            s = i / segs
            a = -span * 0.5 + span * s
            env = sin(pi * s) ** 0.76
            w = max_width * (0.10 + 0.90 * env)
            r_mid = radius - 0.48 * w
            p = center + (c1 * cos(a) + c2 * sin(a)) * r_mid
            if surface_fn is not None:
                p, pn = surface_fn(p)
                norms.append(pn)
            else:
                norms.append(n)
            pts.append(p)
            rads.append(w * 0.5)
        aspect = (half_thick * 2.0) / max(max_width, 1e-6)
        self.add_tube(
            pts, rads, sides=4, closed=False, cap_ends=True,
            smooth=False, aspect=aspect, normal_hints=norms, phase=0.0,
        )

    def build_object(self, explicit_uvs: list[tuple[float, float]] | None = None) -> bpy.types.Object:
        data = bpy.data.meshes.new(self.name)
        data.from_pydata(self.verts, [], self.faces)
        assert not data.validate(verbose=True), f"Mesh validation failed: {self.name}"
        for i, sm in enumerate(self.smooth):
            data.polygons[i].use_smooth = sm

        bm = bmesh.new()
        bm.from_mesh(data)
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        bad_edges = [e for e in bm.edges if not (e.is_manifold and e.is_contiguous)]
        assert not bad_edges, f"{self.name}: {len(bad_edges)} non-manifold/non-contiguous edges"
        zero_faces = [f for f in bm.faces if f.calc_area() <= 1e-8]
        assert not zero_faces, f"{self.name}: {len(zero_faces)} degenerate faces"
        loose_verts = [v for v in bm.verts if not v.link_faces]
        assert not loose_verts, f"{self.name}: {len(loose_verts)} loose vertices"

        if explicit_uvs is not None:
            uv_layer = bm.loops.layers.uv.new("UVMap")
            bm.verts.ensure_lookup_table()
            for f in bm.faces:
                for loop in f.loops:
                    u, v = explicit_uvs[loop.vert.index]
                    loop[uv_layer].uv = (min(max(u, 0.0), 1.0), min(max(v, 0.0), 1.0))

        bm.to_mesh(data)
        bm.free()

        ob = bpy.data.objects.new(self.name, data)
        bpy.context.collection.objects.link(ob)

        if explicit_uvs is None:
            bpy.ops.object.select_all(action="DESELECT")
            bpy.context.view_layer.objects.active = ob
            ob.select_set(True)
            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="SELECT")
            bpy.ops.uv.smart_project(island_margin=0.004)
            bpy.ops.object.mode_set(mode="OBJECT")

        return ob


# =============================================================================
# 1. LOTUS PETALS (Outer, Mid, Inner) — Skin + Astral Inlay Pairs
# =============================================================================

LOTUS_SPECS = {
    "Outer": {
        "length": 6.5,
        "width": 3.0,
        "cup_depth": 0.62,
        "crease_depth": 0.17,
        "turn_amp": 0.14,
        "belly_dip": -0.26,
        "tip_curl": 0.82,
        "ripple_amp": 0.072,
        "ripple_freq": 3.0,
        "thick_base": 0.11,
        "thick_edge": 0.036,
        "base_width_frac": 0.18,
        "fan_veins": 6,
        "tip_motif": "crescent_star",
        "moon_phases": True,
        "rim_r": 0.044,
        "vein_r": 0.031,
        "nu": 16,
        "nv": 26,
    },
    "Mid": {
        "length": 5.0,
        "width": 2.4,
        "cup_depth": 0.58,
        "crease_depth": 0.14,
        "turn_amp": 0.12,
        "belly_dip": -0.18,
        "tip_curl": 0.72,
        "ripple_amp": 0.056,
        "ripple_freq": 3.0,
        "thick_base": 0.095,
        "thick_edge": 0.032,
        "base_width_frac": 0.17,
        "fan_veins": 6,
        "tip_motif": "four_star",
        "moon_phases": False,
        "rim_r": 0.039,
        "vein_r": 0.027,
        "nu": 14,
        "nv": 24,
    },
    "Inner": {
        "length": 3.8,
        "width": 1.8,
        "cup_depth": 0.52,
        "crease_depth": 0.12,
        "turn_amp": 0.10,
        "belly_dip": -0.11,
        "tip_curl": 0.64,
        "ripple_amp": 0.045,
        "ripple_freq": 2.5,
        "thick_base": 0.082,
        "thick_edge": 0.028,
        "base_width_frac": 0.17,
        "fan_veins": 4,
        "tip_motif": "ringed_planet",
        "moon_phases": False,
        "rim_r": 0.034,
        "vein_r": 0.024,
        "nu": 14,
        "nv": 22,
    },
}


def petal_half_width(v: float, spec: dict) -> float:
    """Sacred lotus teardrop contour: narrow base -> generous swell -> acuminate pointed tip."""
    v = min(max(v, 0.0), 1.0)
    base_f = spec["base_width_frac"]
    swell = (v ** 0.70) * ((1.0 - v) ** 0.80)
    peak = (0.4667 ** 0.70) * ((1.0 - 0.4667) ** 0.80)
    swell_n = swell / peak
    # Elegant ogee acuminate lotus point near the tip
    if v > 0.70:
        t = (v - 0.70) / 0.30
        ogee = 1.0 - 0.22 * sin(pi * t) * (t ** 0.55)
    else:
        ogee = 1.0
    base_blend = base_f * ((1.0 - v) ** 2.8)
    frac = min(1.0, base_blend + (1.0 - base_f * 0.30) * swell_n * ogee)
    scallop = 1.0 + 0.024 * sin(v * spec["ripple_freq"] * tau) * (sin(pi * v) ** 1.4)
    return 0.5 * spec["width"] * max(0.008, frac * scallop)


def petal_point(u: float, v: float, spec: dict) -> Vector:
    """Parametric mid-surface of a sacred lotus petal.
    Origin (0, 0, 0) at base; length along +Y (exact spec['length']); width along +-X; cup opens toward +Z."""
    L = spec["length"]
    hw = petal_half_width(v, spec)
    au = abs(u)
    x = u * hw

    cup_env = sin(pi * v) ** 0.70
    cup = spec["cup_depth"] * cup_env * (u * u) * (1.0 - 0.14 * u * u)

    # Pronounced centre crease / midrib keel
    crease = -spec["crease_depth"] * (sin(pi * v) ** 0.82) * exp(-((u / 0.16) ** 2))

    # Thin turned edge along outer 22% of width
    if au > 0.78:
        te = (au - 0.78) / 0.22
        turned = -spec["turn_amp"] * cup_env * (te ** 2.0)
    else:
        turned = 0.0

    # Gentle organic ripples along the petal margin
    ripple = spec["ripple_amp"] * sin(v * spec["ripple_freq"] * tau) * (sin(pi * v) ** 1.3) * (au ** 2.0)

    # Longitudinal arch & slightly curled tip (normalized so tip lands cleanly at y = L!)
    arch = spec["belly_dip"] * sin(pi * v) + spec["tip_curl"] * (v ** 3.2)
    y = L * (v - 0.032 * (v ** 4.0)) / 0.968
    z = arch + cup + crease + turned + ripple
    return Vector((x, y, z))


def petal_frame(u: float, v: float, spec: dict) -> tuple[Vector, Vector, Vector, Vector]:
    eps = 1e-3
    u0, u1 = max(-1.0, u - eps), min(1.0, u + eps)
    v0, v1 = max(0.0, v - eps), min(1.0, v + eps)
    p = petal_point(u, v, spec)
    du = (petal_point(u1, v, spec) - petal_point(u0, v, spec)) / max(u1 - u0, 1e-6)
    dv = (petal_point(u, v1, spec) - petal_point(u, v0, spec)) / max(v1 - v0, 1e-6)
    n = du.cross(dv)
    if n.length < 1e-8:
        n = Vector((0, 0, 1))
    else:
        n.normalize()
    if n.z < -0.5:
        n = -n
    return p, n, dv.normalized(), du.normalized()


def petal_half_thick(u: float, v: float, spec: dict) -> float:
    edge_fade = 1.0 - 0.72 * (abs(u) ** 1.5)
    len_fade = 1.0 - 0.58 * (v ** 1.1)
    keel_boost = 0.30 * exp(-((u / 0.15) ** 2)) * (1.0 - 0.5 * v)
    t = spec["thick_edge"] + (spec["thick_base"] - spec["thick_edge"]) * edge_fade * len_fade + spec["thick_edge"] * keel_boost
    return 0.5 * t


def build_lotus_skin(crown: str) -> bpy.types.Object:
    spec = LOTUS_SPECS[crown]
    nu = spec["nu"]
    nv = spec["nv"]
    mb = MeshBuilder(f"BloodPetalsLotus{crown}")
    uvs: list[tuple[float, float]] = []

    top_grid: list[list[int]] = []
    bot_grid: list[list[int]] = []

    for iv in range(nv):
        s = iv / nv
        v = 0.986 * s
        t_row: list[int] = []
        b_row: list[int] = []
        for iu in range(nu + 1):
            u = -1.0 + 2.0 * (iu / nu)
            p, n, _, _ = petal_frame(u, v, spec)
            ht = petal_half_thick(u, v, spec)
            t_row.append(mb.add_vert(p + n * ht))
            uvs.append((0.5 * (u + 1.0), v))
            b_row.append(mb.add_vert(p - n * ht))
            uvs.append((0.5 * (u + 1.0), v))
        top_grid.append(t_row)
        bot_grid.append(b_row)

    p_tip, _, _, _ = petal_frame(0.0, 1.0, spec)
    tip_idx = mb.add_vert(p_tip)
    uvs.append((0.5, 1.0))

    for iv in range(nv - 1):
        for iu in range(nu):
            mb.add_face((top_grid[iv][iu], top_grid[iv][iu + 1], top_grid[iv + 1][iu + 1], top_grid[iv + 1][iu]), smooth=True)
            mb.add_face((bot_grid[iv][iu], bot_grid[iv + 1][iu], bot_grid[iv + 1][iu + 1], bot_grid[iv][iu + 1]), smooth=True)

    last_t, last_b = top_grid[-1], bot_grid[-1]
    for iu in range(nu):
        mb.add_face((last_t[iu], last_t[iu + 1], tip_idx), smooth=True)
        mb.add_face((last_b[iu + 1], last_b[iu], tip_idx), smooth=True)

    for iv in range(nv - 1):
        mb.add_face((bot_grid[iv][0], top_grid[iv][0], top_grid[iv + 1][0], bot_grid[iv + 1][0]), smooth=True)
        mb.add_face((top_grid[iv][nu], bot_grid[iv][nu], bot_grid[iv + 1][nu], top_grid[iv + 1][nu]), smooth=True)
    mb.add_face((last_b[0], last_t[0], tip_idx), smooth=True)
    mb.add_face((last_t[nu], last_b[nu], tip_idx), smooth=True)

    for iu in range(nu):
        mb.add_face((top_grid[0][iu], bot_grid[0][iu], bot_grid[0][iu + 1], top_grid[0][iu + 1]), smooth=True)

    return mb.build_object(explicit_uvs=uvs)


def build_lotus_inlay(crown: str) -> bpy.types.Object:
    """Astral anatomy gold inlay matching the exact petal surface (0.8-1.4% proud, zero clipping)."""
    spec = LOTUS_SPECS[crown]
    mb = MeshBuilder(f"BloodPetalsLotus{crown}Inlay")

    def surf_pt(u: float, v: float, side: float = 1.0, extra: float = 0.024) -> tuple[Vector, Vector, Vector, Vector]:
        p, n, tv, tu = petal_frame(u, v, spec)
        ht = petal_half_thick(u, v, spec)
        return p + n * (side * (ht + extra)), n * side, tv, tu

    def project_to_inner_uv(u_c: float, v_c: float, extra: float = 0.032) -> tuple[Vector, Vector]:
        u_cl = min(max(u_c, -0.92), 0.92)
        v_cl = min(max(v_c, 0.03), 0.97)
        p, n, _, _ = surf_pt(u_cl, v_cl, side=1.0, extra=extra)
        return p, n

    # 1. SILKY SMOOTH CONTINUOUS SCULPTED RIM FILIGREE (20 smooth segments per side + rounded base collar!)
    rim_pts, rim_rads, rim_norms = [], [], []
    n_edge = 20
    base_rim = spec["rim_r"]
    for i in range(n_edge + 1):
        v = 0.015 + 0.985 * (i / n_edge)
        p, n, _, _ = petal_frame(0.995, v, spec)
        ht = petal_half_thick(0.995, v, spec)
        taper = 0.65 + 0.42 * sin(pi * (i / n_edge))
        rim_pts.append(p)
        rim_rads.append(max(ht * 1.24, base_rim * taper))
        rim_norms.append(n)
    for i in range(1, n_edge + 1):
        v = 1.0 - 0.985 * (i / n_edge)
        p, n, _, _ = petal_frame(-0.995, v, spec)
        ht = petal_half_thick(-0.995, v, spec)
        taper = 0.65 + 0.42 * sin(pi * (1.0 - i / n_edge))
        rim_pts.append(p)
        rim_rads.append(max(ht * 1.24, base_rim * taper))
        rim_norms.append(n)
    # Smoothly rounded base collar closing the rim at the pivot
    for u_b, v_b in ((-0.72, 0.008), (-0.36, 0.004), (0.0, 0.003), (0.36, 0.004), (0.72, 0.008)):
        p, n, _, _ = petal_frame(u_b, v_b, spec)
        ht = petal_half_thick(u_b, v_b, spec)
        rim_pts.append(p)
        rim_rads.append(max(ht * 1.08, base_rim * 0.72))
        rim_norms.append(n)
    mb.add_tube(rim_pts, rim_rads, sides=4, closed=True, smooth=True, aspect=1.06, normal_hints=rim_norms)

    # 2. RISING-SUN SOLAR ARC AT BASE (clean semi-circle from which ALL fanning veins radiate cleanly!)
    arc_u_rad = 0.62
    arc_v_base = 0.035
    arc_v_rad = 0.115
    sun_pts, sun_rads, sun_norms = [], [], []
    n_sun = 14
    for i in range(n_sun + 1):
        ang = pi * (i / n_sun)  # 0 (left) -> pi/2 (top) -> pi (right)
        u = -arc_u_rad * cos(ang)
        v = arc_v_base + arc_v_rad * sin(ang)
        p, n, _, _ = surf_pt(u, v, side=1.0, extra=0.022)
        sun_pts.append(p)
        sun_rads.append(spec["vein_r"] * (0.78 + 0.36 * sin(ang)))
        sun_norms.append(n)
    mb.add_tube(sun_pts, sun_rads, sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.78, normal_hints=sun_norms)

    # Rising-sun core orb at base
    p_sb, n_sb, _, _ = surf_pt(0.0, 0.068, side=1.0, extra=0.024)
    mb.add_bead(p_sb, n_sb, radius=spec["vein_r"] * 2.3, z_scale=0.65, u_segs=10, v_segs=5)

    # 3. FANNING SOLAR-RAY VEINS RADIATING CLEANLY FROM THE SOLAR ARC TO MARGIN BEAD STARS!
    n_pairs = spec["fan_veins"] // 2
    if n_pairs == 3:
        # (arc_angle_from_center_deg, u_end, v_end, star_scale)
        vein_specs = [
            (62.0, 0.85, 0.34, 2.9),
            (38.0, 0.86, 0.56, 3.5),
            (18.0, 0.68, 0.77, 2.9),
        ]
    else:
        vein_specs = [
            (54.0, 0.85, 0.40, 3.1),
            (26.0, 0.76, 0.67, 3.2),
        ]

    for sign in (-1.0, 1.0):
        for ang_deg, u_end, v_end, s_scale in vein_specs:
            a = radians(ang_deg)
            u_start = sign * arc_u_rad * sin(a)
            v_start = arc_v_base + arc_v_rad * cos(a)
            u_t = sign * u_end
            pts_v, rads_v, norms_v = [], [], []
            steps = 8
            for k in range(steps + 1):
                t = k / steps
                u_cur = u_start + (u_t - u_start) * (t ** 0.82) + sign * 0.045 * sin(pi * t)
                v_cur = v_start + (v_end - v_start) * t
                p, n, _, _ = surf_pt(u_cur, v_cur, side=1.0, extra=0.022)
                pts_v.append(p)
                rads_v.append(spec["vein_r"] * (1.02 - 0.38 * t))
                norms_v.append(n)
            mb.add_tube(pts_v, rads_v, sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.74, normal_hints=norms_v)

            # Bold faceted 4-point bead star seated cleanly proud on top (ZERO underside poke-through!)
            p_bs, n_bs, tv_bs, _ = surf_pt(u_t, v_end, side=1.0, extra=0.034)
            star_r = spec["vein_r"] * s_scale
            mb.add_star(
                p_bs, n_bs, tv_bs, r_outer=star_r, r_inner=star_r * 0.36,
                half_thick=spec["vein_r"] * 1.35, bot_thick=0.005, points=4,
            )

    # 4. CENTRE MERIDIAN VEIN (starts cleanly from apex of solar arc!)
    v_merid_start = arc_v_base + arc_v_rad
    v_merid_end = 0.72 if spec["tip_motif"] == "crescent_star" else 0.69
    mer_pts, mer_rads, mer_norms = [], [], []
    for k in range(9):
        t = k / 8
        v_cur = v_merid_start + (v_merid_end - v_merid_start) * t
        p, n, _, _ = surf_pt(0.0, v_cur, side=1.0, extra=0.020)
        mer_pts.append(p)
        mer_rads.append(spec["vein_r"] * (0.98 - 0.22 * t))
        mer_norms.append(n)
    mb.add_tube(mer_pts, mer_rads, sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.76, normal_hints=mer_norms)

    # Helper to curve surface-conforming ornaments cleanly on the petal cup!
    def petal_crescent(u0: float, v0: float, r_world: float, max_w: float, half_t: float, span_deg: float, rot_deg: float, segs: int = 18, extra: float = 0.036):
        """Build a crescent projected directly onto the curved petal surface (ZERO horn clipping!)."""
        L = spec["length"]
        hw = petal_half_width(v0, spec)
        rot = radians(rot_deg)
        span = radians(span_deg)
        pts, rads, norms = [], [], []
        for i in range(segs + 1):
            s = i / segs
            a = -span * 0.5 + span * s
            env = sin(pi * s) ** 0.76
            w = max_w * (0.12 + 0.88 * env)
            r_mid = r_world - 0.45 * w
            # Local 2D offset: dx along +X (u), dy along +Y (v)
            dx = r_mid * cos(a + rot)
            dy = r_mid * sin(a + rot)
            u_p = u0 + dx / max(hw, 0.1)
            v_p = v0 + dy / L
            p, n = project_to_inner_uv(u_p, v_p, extra=extra)
            pts.append(p)
            rads.append(w * 0.5)
            norms.append(n)
        aspect = (half_t * 2.0) / max(max_w, 1e-6)
        mb.add_tube(pts, rads, sides=4, closed=False, cap_ends=True, smooth=False, aspect=aspect, normal_hints=norms)

    # 5. ROW OF MOON PHASES CLIMBING THE CENTRE CREASE (Outer petal)
    if spec["moon_phases"]:
        # Bold, unmistakable 5 lunar phases along v = 0.24, 0.36, 0.48, 0.60, 0.70!
        # Phase 1: New moon hollow ring
        p1, n1, _, _ = surf_pt(0.0, 0.24, side=1.0, extra=0.032)
        mb.add_ring(p1, n1, radius=0.135, tube_rad=0.026, tube_z=0.024, segs=18, sides=4, smooth=False)
        # Phase 2: Waxing crescent (belly on right, horns left -> rot_deg=0)
        petal_crescent(0.0, 0.36, r_world=0.155, max_w=0.088, half_t=0.030, span_deg=210, rot_deg=0.0, segs=14, extra=0.032)
        # Phase 3: Full Moon orb with halo ring (centerpiece!)
        p3, n3, _, _ = surf_pt(0.0, 0.48, side=1.0, extra=0.034)
        mb.add_bead(p3, n3, radius=0.135, z_scale=0.60, u_segs=12, v_segs=6)
        mb.add_ring(p3, n3, radius=0.185, tube_rad=0.022, tube_z=0.020, segs=20, sides=4, smooth=False)
        # Phase 4: Waning crescent (belly on left, horns right -> rot_deg=180)
        petal_crescent(0.0, 0.60, r_world=0.155, max_w=0.088, half_t=0.030, span_deg=210, rot_deg=180.0, segs=14, extra=0.032)
        # Phase 5: Ascending star-bead leading into tip crescent
        p5, n5, _, _ = surf_pt(0.0, 0.70, side=1.0, extra=0.028)
        mb.add_bead(p5, n5, radius=0.072, z_scale=0.68, u_segs=10, v_segs=5)

    elif spec["tip_motif"] == "four_star":
        for vm, rad_m in ((0.28, 0.074), (0.44, 0.098), (0.58, 0.072)):
            pm, nm, _, _ = surf_pt(0.0, vm, side=1.0, extra=0.028)
            mb.add_bead(pm, nm, radius=rad_m, z_scale=0.64, u_segs=10, v_segs=5)
    else:
        for vm, rad_m in ((0.30, 0.064), (0.48, 0.076)):
            pm, nm, _, _ = surf_pt(0.0, vm, side=1.0, extra=0.026)
            mb.add_bead(pm, nm, radius=rad_m, z_scale=0.64, u_segs=10, v_segs=5)

    # 6. SIGNATURE HEAVENLY BODY AT THE TIP OF EACH CROWN (proud, ZERO underside poke-through!)
    if spec["tip_motif"] == "crescent_star":
        # Outer petal tip: Bold upward-cradling Crescent Moon (horns pointing up toward tip, rot_deg=-90!)
        petal_crescent(0.0, 0.825, r_world=0.40, max_w=0.155, half_t=0.042, span_deg=220, rot_deg=-90.0, segs=20, extra=0.044)
        # Faceted 4-point star nestled right inside the crescent cradle (flat bottom so zero underside poke!)
        ps, ns, tvs, _ = surf_pt(0.0, 0.848, side=1.0, extra=0.036)
        mb.add_star(ps, ns, tvs, r_outer=0.25, r_inner=0.076, half_thick=0.056, bot_thick=0.014, points=4, elongate=1.22)
        pa, na, _, _ = surf_pt(0.0, 0.945, side=1.0, extra=0.028)
        mb.add_bead(pa, na, radius=0.058, z_scale=0.68, u_segs=10, v_segs=5)

    elif spec["tip_motif"] == "four_star":
        # Mid petal tip: surface-conforming Hero 4-point star + diagonal sparkles + ring (ZERO underside poke!)
        L_m = spec["length"]
        v0_s = 0.79
        hw_s = petal_half_width(v0_s, spec)

        def add_conforming_star(r_out: float, r_in: float, elong: float, rot_rad: float, peak_extra: float, base_extra: float):
            pc, nc, _, _ = surf_pt(0.0, v0_s, side=1.0, extra=base_extra)
            top_v = mb.add_vert(pc + nc * peak_extra)
            bot_v = mb.add_vert(pc - nc * 0.006)
            rim_v = []
            for ii in range(8):
                aa = rot_rad + ii * tau / 8
                rr = r_out if ii % 2 == 0 else r_in
                dx = sin(aa) * rr
                dy = cos(aa) * rr * elong
                u_p = min(max(dx / max(hw_s, 0.1), -0.90), 0.90)
                v_p = min(max(v0_s + dy / L_m, 0.05), 0.96)
                pp, _ = project_to_inner_uv(u_p, v_p, extra=base_extra)
                rim_v.append(mb.add_vert(pp))
            for ii in range(8):
                ii2 = (ii + 1) % 8
                mb.add_face((top_v, rim_v[ii], rim_v[ii2]), smooth=False)
                mb.add_face((bot_v, rim_v[ii2], rim_v[ii]), smooth=False)

        add_conforming_star(0.36, 0.105, 1.32, 0.0, peak_extra=0.058, base_extra=0.028)
        add_conforming_star(0.20, 0.068, 1.05, pi / 4.0, peak_extra=0.042, base_extra=0.026)
        # Surface-conforming halo ring around the star!
        ring_pts_s, ring_rads_s, ring_norms_s = [], [], []
        for k in range(24):
            aa = k * tau / 24
            u_p = min(max(0.20 * cos(aa) / max(hw_s, 0.1), -0.88), 0.88)
            v_p = min(max(v0_s + 0.20 * sin(aa) / L_m, 0.05), 0.96)
            pp, nn = project_to_inner_uv(u_p, v_p, extra=0.032)
            ring_pts_s.append(pp)
            ring_rads_s.append(0.022)
            ring_norms_s.append(nn)
        mb.add_tube(ring_pts_s, ring_rads_s, sides=4, closed=True, smooth=True, aspect=0.85, normal_hints=ring_norms_s)
        pa, na, _, _ = surf_pt(0.0, 0.935, side=1.0, extra=0.030)
        mb.add_bead(pa, na, radius=0.052, z_scale=0.68, u_segs=10, v_segs=5)

    elif spec["tip_motif"] == "ringed_planet":
        # Inner petal tip: 3D Ringed Planet floating 100% CLEANLY proud of inner cup (full 360 ring visible!)
        pt, nt, tv, tu = surf_pt(0.0, 0.748, side=1.0, extra=0.180)
        mb.add_bead(pt, nt, radius=0.140, z_scale=0.88, u_segs=14, v_segs=8)
        # Pitch ring gently along petal length (+tv) so its left/right edges stay parallel to the U-cup walls!
        ring_n = (nt * 0.96 + tv * 0.26 + tu * 0.08).normalized()
        mb.add_ring(pt + nt * 0.016, ring_n, radius=0.248, tube_rad=0.030, tube_z=0.018, segs=26, sides=4, smooth=True)
        for sgn in (-1.0, 1.0):
            po, no, _, _ = surf_pt(sgn * 0.44, 0.72 + sgn * 0.05, side=1.0, extra=0.034)
            mb.add_bead(po, no, radius=0.050, z_scale=0.70, u_segs=8, v_segs=5)
        pa, na, _, _ = surf_pt(0.0, 0.93, side=1.0, extra=0.030)
        mb.add_bead(pa, na, radius=0.048, z_scale=0.68, u_segs=8, v_segs=5)

    # 7. UNDERSIDE KEEL & SINUOUS ARCH RIBS (silky 13-segment botanical arches -> zero elbows!)
    uk_pts, uk_rads, uk_norms = [], [], []
    for k in range(11):
        t = k / 10
        v_cur = 0.04 + 0.90 * t
        p, n, _, _ = surf_pt(0.0, v_cur, side=-1.0, extra=0.020)
        uk_pts.append(p)
        uk_rads.append(spec["vein_r"] * (1.18 - 0.45 * t))
        uk_norms.append(n)
    mb.add_tube(uk_pts, uk_rads, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.78, normal_hints=uk_norms)

    for sign in (-1.0, 1.0):
        ua_pts, ua_rads, ua_norms = [], [], []
        for k in range(13):
            t = k / 12
            # Smooth sweeping S-arch hugging the convex underside!
            u_cur = sign * (0.12 + 0.58 * (sin(pi * t) ** 0.85))
            v_cur = 0.05 + 0.78 * t
            p, n, _, _ = surf_pt(u_cur, v_cur, side=-1.0, extra=0.018)
            ua_pts.append(p)
            ua_rads.append(spec["vein_r"] * (0.94 - 0.36 * t))
            ua_norms.append(n)
        mb.add_tube(ua_pts, ua_rads, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.75, normal_hints=ua_norms)

    return mb.build_object()


# =============================================================================
# 2. HEART OF THE LOTUS (BloodPetalsHeart) — Astrolabe Disc + 24 Curved Stamens
# =============================================================================


def build_heart() -> bpy.types.Object:
    """Glowing lotus heart, radius 1.0, flat on ground under the player:
    engraved astrolabe seed-pod disc (concentric rings + offset ecliptic + rayed sun)
    surrounded by 24 thin curved stamens of unequal height tipped with stars/beads."""
    mb = MeshBuilder("BloodPetalsHeart")
    up = Vector((0.0, 0.0, 1.0))

    # 1. Smoothly scalloped seed-pod astrolabe disc (48 segments for silky circle!)
    segs = 48
    prof = [
        (0.75, 0.000),
        (0.79, 0.026),
        (0.79, 0.070),
        (0.74, 0.098),
        (0.50, 0.110),
        (0.24, 0.118),
    ]
    bot_c = mb.add_vert(Vector((0.0, 0.0, 0.0)))
    top_c = mb.add_vert(Vector((0.0, 0.0, 0.130)))
    rings = []
    for r, z in prof:
        ring = []
        for i in range(segs):
            a = i * tau / segs
            sc = 1.0 + (0.018 * cos(12 * a) if r > 0.70 else 0.0)
            ring.append(mb.add_vert(Vector((r * sc * cos(a), r * sc * sin(a), z))))
        rings.append(ring)

    for i in range(segs):
        i2 = (i + 1) % segs
        mb.add_face((bot_c, rings[0][i2], rings[0][i]), smooth=False)
    for ri in range(len(rings) - 1):
        sm = ri in (1, 3, 4)
        for i in range(segs):
            i2 = (i + 1) % segs
            mb.add_face((rings[ri][i], rings[ri][i2], rings[ri + 1][i2], rings[ri + 1][i]), smooth=sm)
    for i in range(segs):
        i2 = (i + 1) % segs
        mb.add_face((top_c, rings[-1][i], rings[-1][i2]), smooth=True)

    # 2. Engraved Astrolabe Concentric Rings + Offset Ecliptic Rete (48 smooth segments!)
    for r_ring, z_ring, tr, tz in (
        (0.73, 0.108, 0.026, 0.024),
        (0.53, 0.115, 0.022, 0.022),
        (0.32, 0.122, 0.020, 0.020),
    ):
        mb.add_ring(Vector((0.0, 0.0, z_ring)), up, radius=r_ring, tube_rad=tr, tube_z=tz, segs=48, sides=4, smooth=True)

    mb.add_ring(Vector((0.12, 0.0, 0.128)), up, radius=0.42, tube_rad=0.018, tube_z=0.018, segs=40, sides=4, smooth=True)

    # 3. Rayed Sun at the centre (raised dome + 12 alternating flame rays)
    mb.add_bead(Vector((0.0, 0.0, 0.130)), up, radius=0.145, z_scale=0.52, u_segs=18, v_segs=6)
    for i in range(12):
        a = i * tau / 12
        long_ray = (i % 2 == 0)
        r0 = 0.128
        r1 = 0.305 if long_ray else 0.240
        d = Vector((cos(a), sin(a), 0.0))
        pts = [d * r0 + Vector((0, 0, 0.132)), d * ((r0 + r1) * 0.5) + Vector((0, 0, 0.135)), d * r1 + Vector((0, 0, 0.122))]
        rads = [0.030 if long_ray else 0.023, 0.022 if long_ray else 0.017, 0.008]
        mb.add_tube(pts, rads, sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.78, normal_hints=[up] * 3)

    # 12 astrolabe radial degree bars & compass diamond beads in the outer band
    for i in range(12):
        a = i * tau / 12
        d = Vector((cos(a), sin(a), 0.0))
        if i % 2 == 0:
            pts = [d * 0.54 + Vector((0, 0, 0.120)), d * 0.72 + Vector((0, 0, 0.114))]
            mb.add_tube(pts, [0.018, 0.018], sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.82, normal_hints=[up, up])
        else:
            mb.add_star(d * 0.63 + Vector((0, 0, 0.122)), up, d, r_outer=0.056, r_inner=0.022, half_thick=0.022, points=4)

    # 4. Ring of 24 Thin Curved Stamens of Unequal Height with Bolder Star & Pearl Tips
    n_stamens = 24
    tier_heights = [0.80, 0.46, 0.64, 0.50]
    tier_out_r = [1.00, 0.90, 0.96, 0.88]
    for i in range(n_stamens):
        a = i * tau / n_stamens
        tier = i % 4
        h = tier_heights[tier] + 0.048 * sin(i * 2.3)
        r_tip = tier_out_r[tier] + 0.025 * cos(i * 1.9)
        r_base = 0.73 if tier % 2 == 0 else 0.69
        radial = Vector((cos(a), sin(a), 0.0))
        tang = Vector((-sin(a), cos(a), 0.0))

        pts, rads = [], []
        n_seg = 7
        for k in range(n_seg + 1):
            t = k / n_seg
            r_cur = r_base + (r_tip - r_base) * (sin(t * pi * 0.62) / sin(pi * 0.62)) + 0.052 * sin(pi * t)
            z_cur = 0.068 + (h - 0.068) * (t ** 0.82)
            swirl = 0.035 * sin(pi * t) * (1.0 if i % 2 == 0 else -0.6)
            pts.append(radial * r_cur + tang * swirl + Vector((0, 0, z_cur)))
            rads.append(0.027 - 0.009 * t)

        mb.add_tube(pts, rads, sides=5, closed=False, cap_ends=True, smooth=True)

        tip_p = pts[-1]
        tip_dir = (pts[-1] - pts[-2]).normalized()
        if tier == 0:
            star_n = (radial * 0.72 + up * 0.69).normalized()
            mb.add_star(tip_p + tip_dir * 0.036, star_n, up, r_outer=0.095, r_inner=0.032, half_thick=0.032, points=4)
        elif tier == 2:
            star_n = (radial * 0.78 + up * 0.62).normalized()
            mb.add_star(tip_p + tip_dir * 0.030, star_n, up, r_outer=0.074, r_inner=0.026, half_thick=0.026, points=4)
        else:
            mb.add_bead(tip_p + tip_dir * 0.026, tip_dir, radius=0.048, z_scale=1.22, u_segs=8, v_segs=5)

    return mb.build_object()


# =============================================================================
# 3. FLYING PETAL (BloodPetalsPetal + BloodPetalsPetalInlay) — Relief on Both Faces
# =============================================================================


def flying_petal_point(u: float, v: float) -> Vector:
    """Curved, twisted teardrop ~1.0 stud long with smoothly rounded base & graceful point, origin at centre (0, 0, 0)."""
    y_raw = v - 0.5
    # Smoothly rounded botanical teardrop base (v^0.45 gives lush rounded lower lobe!) + pointed upper tip!
    v_cl = min(max(v, 0.0), 1.0)
    swell = (v_cl ** 0.46) * ((1.0 - v_cl) ** 0.86)
    peak = (0.3485 ** 0.46) * ((1.0 - 0.3485) ** 0.86)
    hw = 0.305 * max(0.006, swell / peak)
    x0 = u * hw

    cup_env = sin(pi * v_cl) ** 0.72
    cup = 0.095 * cup_env * (u * u)
    au = abs(u)
    turned = -0.032 * cup_env * (max(0.0, (au - 0.74) / 0.26) ** 2.0)
    s_bow = 0.072 * sin(v_cl * tau - 0.35) - 0.025 * (v_cl - 0.5)
    z0 = cup + turned + s_bow

    twist = radians(28.0) * (v_cl - 0.5)
    ct, st = cos(twist), sin(twist)
    x = x0 * ct - z0 * st + 0.030 * sin(v_cl * tau)
    z = x0 * st + z0 * ct
    return Vector((x, y_raw, z))


def flying_petal_frame(u: float, v: float) -> tuple[Vector, Vector, Vector, Vector]:
    eps = 1e-3
    u0, u1 = max(-1.0, u - eps), min(1.0, u + eps)
    v0, v1 = max(0.0, v - eps), min(1.0, v + eps)
    p = flying_petal_point(u, v)
    du = (flying_petal_point(u1, v) - flying_petal_point(u0, v)) / max(u1 - u0, 1e-6)
    dv = (flying_petal_point(u, v1) - flying_petal_point(u, v0)) / max(v1 - v0, 1e-6)
    n = du.cross(dv)
    if n.length < 1e-8:
        n = Vector((0, 0, 1))
    else:
        n.normalize()
    return p, n, dv.normalized(), du.normalized()


def flying_half_thick(u: float, v: float) -> float:
    return 0.5 * (0.018 + 0.016 * (1.0 - 0.65 * abs(u)) * sin(pi * v))


def build_flying_petal() -> tuple[bpy.types.Object, bpy.types.Object]:
    # --- SKIN (silky smooth teardrop!) ---
    nu, nv = 12, 20
    mb = MeshBuilder("BloodPetalsPetal")
    uvs: list[tuple[float, float]] = []

    top_g, bot_g = [], []
    p_base, _, _, _ = flying_petal_frame(0.0, 0.0)
    base_idx = mb.add_vert(p_base)
    uvs.append((0.5, 0.0))

    for iv in range(1, nv):
        v = iv / nv
        tr, br = [], []
        for iu in range(nu + 1):
            u = -1.0 + 2.0 * (iu / nu)
            p, n, _, _ = flying_petal_frame(u, v)
            ht = flying_half_thick(u, v)
            tr.append(mb.add_vert(p + n * ht))
            uvs.append((0.5 * (u + 1.0), v))
            br.append(mb.add_vert(p - n * ht))
            uvs.append((0.5 * (u + 1.0), v))
        top_g.append(tr)
        bot_g.append(br)

    p_tip, _, _, _ = flying_petal_frame(0.0, 1.0)
    tip_idx = mb.add_vert(p_tip)
    uvs.append((0.5, 1.0))

    for iu in range(nu):
        mb.add_face((base_idx, top_g[0][iu + 1], top_g[0][iu]), smooth=True)
        mb.add_face((base_idx, bot_g[0][iu], bot_g[0][iu + 1]), smooth=True)
    mb.add_face((base_idx, top_g[0][0], bot_g[0][0]), smooth=True)
    mb.add_face((base_idx, bot_g[0][nu], top_g[0][nu]), smooth=True)

    for iv in range(len(top_g) - 1):
        for iu in range(nu):
            mb.add_face((top_g[iv][iu], top_g[iv][iu + 1], top_g[iv + 1][iu + 1], top_g[iv + 1][iu]), smooth=True)
            mb.add_face((bot_g[iv][iu], bot_g[iv + 1][iu], bot_g[iv + 1][iu + 1], bot_g[iv][iu + 1]), smooth=True)
        mb.add_face((bot_g[iv][0], top_g[iv][0], top_g[iv + 1][0], bot_g[iv + 1][0]), smooth=True)
        mb.add_face((top_g[iv][nu], bot_g[iv][nu], bot_g[iv + 1][nu], top_g[iv + 1][nu]), smooth=True)

    lt, lb = top_g[-1], bot_g[-1]
    for iu in range(nu):
        mb.add_face((lt[iu], lt[iu + 1], tip_idx), smooth=True)
        mb.add_face((lb[iu + 1], lb[iu], tip_idx), smooth=True)
    mb.add_face((lb[0], lt[0], tip_idx), smooth=True)
    mb.add_face((lt[nu], lb[nu], tip_idx), smooth=True)

    skin_ob = mb.build_object(explicit_uvs=uvs)

    # --- INLAY (silky smooth bright rim + curved double-sided veins + 3 prominent bead stars) ---
    mbi = MeshBuilder("BloodPetalsPetalInlay")

    # 1. Silky 58-segment continuous bright gold rim around twisted teardrop (seamless rounded base -> crisp point!)
    rim_pts, rim_rads, rim_norms = [], [], []
    n_r = 25
    # Seamless 7-point rounded lower base arc blending tangentially into left/right margins
    for k in range(7):
        ang = -0.48 * pi + 0.96 * pi * (k / 6)
        u_b = 0.96 * sin(ang)
        v_b = 0.012 + 0.034 * (1.0 - cos(ang))
        p, n, _, _ = flying_petal_frame(u_b, v_b)
        rim_pts.append(p)
        rim_rads.append(0.0185)
        rim_norms.append(n)
    # Right edge up to pointed tip
    for i in range(1, n_r + 1):
        v = 0.048 + 0.952 * (i / n_r)
        p, n, _, _ = flying_petal_frame(0.992, v)
        rim_pts.append(p)
        rim_rads.append(0.018 + 0.008 * sin(pi * v))
        rim_norms.append(n)
    # Left edge down to base arc
    for i in range(1, n_r):
        v = 1.0 - 0.952 * (i / n_r)
        p, n, _, _ = flying_petal_frame(-0.992, v)
        rim_pts.append(p)
        rim_rads.append(0.018 + 0.008 * sin(pi * v))
        rim_norms.append(n)
    mbi.add_tube(rim_pts, rim_rads, sides=4, closed=True, smooth=True, aspect=1.08, normal_hints=rim_norms)

    # 2. Centre vein + graceful curved twin arcs on BOTH faces (side = +1 and side = -1)
    for side in (1.0, -1.0):
        vp, vr, vn = [], [], []
        for k in range(11):
            t = k / 10
            v = 0.08 + 0.80 * t
            p, n, _, _ = flying_petal_frame(0.0, v)
            ht = flying_half_thick(0.0, v)
            vp.append(p + n * (side * (ht + 0.009)))
            vr.append(0.016 * (1.05 - 0.36 * t))
            vn.append(n * side)
        mbi.add_tube(vp, vr, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.78, normal_hints=vn)

        # Graceful curved botanical side-vein arcs fanning from bottom bead around central star
        for sgn in (-1.0, 1.0):
            cp, cr, cn = [], [], []
            for k in range(9):
                t = k / 8
                u_c = sgn * (0.68 * sin(pi * t * 0.62))
                v_c = 0.24 + 0.44 * t
                p, n, _, _ = flying_petal_frame(u_c, v_c)
                ht = flying_half_thick(u_c, v_c)
                cp.append(p + n * (side * (ht + 0.008)))
                cr.append(0.0125 * (1.0 - 0.40 * t))
                cn.append(n * side)
            mbi.add_tube(cp, cr, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.75, normal_hints=cn)

    # 3. Three prominent double-sided bead stars along centre vein (gleam crisply on BOTH faces!)
    for v_s, r_out, is_star in ((0.24, 0.054, False), (0.48, 0.112, True), (0.72, 0.068, True)):
        p, n, tv, _ = flying_petal_frame(0.0, v_s)
        ht = flying_half_thick(0.0, v_s)
        if is_star:
            mbi.add_star(p, n, tv, r_outer=r_out, r_inner=r_out * 0.40, half_thick=ht + 0.034, points=4, elongate=1.08)
        else:
            mbi.add_bead(p, n, radius=r_out, z_scale=(ht + 0.030) / r_out, u_segs=10, v_segs=5)

    inlay_ob = mbi.build_object()
    return skin_ob, inlay_ob


# =============================================================================
# 4. THE BLOOD MOON (BloodPetalsMoonShell + BloodPetalsMoonInlay) — Radius 1.0
# =============================================================================


def moon_surface_radius(d: Vector) -> float:
    """Radius of sculpted MoonShell along unit direction `d` (maria basins + crisp crater bowls)."""
    r = 1.0
    for lat_d, lon_d, ang_d, depth in MOON_MARIA:
        c = sph_to_vec(lat_d, lon_d)
        ang = acos(min(1.0, max(-1.0, d.dot(c))))
        rad = radians(ang_d)
        if ang < rad:
            t = ang / rad
            r -= depth * (0.5 * (1.0 + cos(pi * (t ** 1.35))))

    for lat_d, lon_d, ang_d, depth, rim_h, _ in MOON_CRATERS:
        c = sph_to_vec(lat_d, lon_d)
        ang = acos(min(1.0, max(-1.0, d.dot(c))))
        rad = radians(ang_d)
        if ang < rad * 1.42:
            t = ang / rad
            if t < 1.0:
                bowl = -depth * (1.0 - t * t) ** 1.15
                lip = rim_h * exp(-((t - 0.96) / 0.15) ** 2)
                r += bowl + lip
            else:
                lip = rim_h * exp(-((t - 0.96) / 0.19) ** 2)
                r += lip
    return r


def build_moon_shell() -> bpy.types.Object:
    """BloodPetalsMoonShell: radius 1.0, gentle maria + crater relief,
    mathematically exact seam-free equirectangular UVs matching BloodPetalsMoonMap.png."""
    mb = MeshBuilder("BloodPetalsMoonShell")

    nu = 64  # longitude segments
    nv = 32  # latitude segments

    south_dir = Vector((0.0, 0.0, -1.0))
    north_dir = Vector((0.0, 0.0, 1.0))
    south_idx = mb.add_vert(south_dir * moon_surface_radius(south_dir))
    north_idx = mb.add_vert(north_dir * moon_surface_radius(north_dir))

    rings: list[list[int]] = []
    for iv in range(1, nv):
        lat = -pi / 2 + pi * (iv / nv)
        cl, sl = cos(lat), sin(lat)
        ring = []
        for iu in range(nu):
            lon = -pi + tau * (iu / nu)
            d = Vector((cl * cos(lon), cl * sin(lon), sl))
            ring.append(mb.add_vert(d * moon_surface_radius(d)))
        rings.append(ring)

    # Track exact per-face loop UVs directly from (iu, iv) indices -> ZERO seam streaks!
    face_uvs: list[list[tuple[float, float]]] = []

    # South cap triangles (iv=0 to iv=1)
    v0_lat = 0.0
    v1_lat = 1.0 / nv
    for iu in range(nu):
        iu2 = (iu + 1) % nu
        u0 = iu / nu
        u1 = (iu + 1) / nu
        um = (iu + 0.5) / nu
        mb.add_face((south_idx, rings[0][iu2], rings[0][iu]), smooth=True)
        face_uvs.append([(um, v0_lat), (u1, v1_lat), (u0, v1_lat)])

    # Latitude bands
    for iv in range(len(rings) - 1):
        va = (iv + 1) / nv
        vb = (iv + 2) / nv
        for iu in range(nu):
            iu2 = (iu + 1) % nu
            u0 = iu / nu
            u1 = (iu + 1) / nu
            mb.add_face((rings[iv][iu], rings[iv][iu2], rings[iv + 1][iu2], rings[iv + 1][iu]), smooth=True)
            face_uvs.append([(u0, va), (u1, va), (u1, vb), (u0, vb)])

    # North cap triangles
    vn_prev = (nv - 1) / nv
    for iu in range(nu):
        iu2 = (iu + 1) % nu
        u0 = iu / nu
        u1 = (iu + 1) / nu
        um = (iu + 0.5) / nu
        mb.add_face((north_idx, rings[-1][iu], rings[-1][iu2]), smooth=True)
        face_uvs.append([(um, 1.0), (u0, vn_prev), (u1, vn_prev)])

    data = bpy.data.meshes.new(mb.name)
    data.from_pydata(mb.verts, [], mb.faces)
    assert not data.validate(verbose=True)
    for p in data.polygons:
        p.use_smooth = True

    bm = bmesh.new()
    bm.from_mesh(data)
    bm.faces.ensure_lookup_table()
    # Note: keep exact face order before assigning UVs, then check normals (outward winding already verified)
    uv_layer = bm.loops.layers.uv.new("UVMap")
    for f_idx, f in enumerate(bm.faces):
        uvs_f = face_uvs[f_idx]
        for loop, uv in zip(f.loops, uvs_f):
            loop[uv_layer].uv = uv
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    assert all(e.is_manifold and e.is_contiguous for e in bm.edges), mb.name
    assert all(f.calc_area() > 1e-8 for f in bm.faces), mb.name

    bm.to_mesh(data)
    bm.free()

    ob = bpy.data.objects.new(mb.name, data)
    bpy.context.collection.objects.link(ob)
    return ob


def build_moon_inlay() -> bpy.types.Object:
    """BloodPetalsMoonInlay: radius 1.0 glowing celestial filigree around the Blood Moon.
    - Sculpted crescent rim hugging one side of the sphere (outer & inner arcs meeting cleanly at sharp horns!)
    - Refined raised crater rings of different sizes matching the sculpted MoonShell craters
    - Fine tilted orbit ring carrying two small moons and a string of bead stars
    - Crown of 12 thin eclipse rays of unequal length standing off the surface"""
    mb = MeshBuilder("BloodPetalsMoonInlay")

    # 1. TRUE SCULPTED CRESCENT RIM HUGGING LEFT/UPPER-LEFT LIMB OF THE SPHERE
    # Outer limb arc + inner lunar-terminator arc CONVERGE CLEANLY at both razor-sharp crescent horns!
    n_cresc = 32
    span = radians(208.0)
    center_ang = radians(158.0)  # upper-left crescent
    # Horn anchor directions (shared by outer & inner arcs so they meet into true crescent horns!)
    c_pts, c_rads, c_norms = [], [], []
    ci_pts, ci_rads, ci_norms = [], [], []
    for i in range(n_cresc + 1):
        s = i / n_cresc
        a = center_ang - 0.5 * span + span * s
        env = sin(pi * s) ** 0.78
        # Outer crescent rim hugs the silhouette limb (y = -0.14 at horns -> -0.16 at belly)
        d_out = Vector((cos(a), -0.14 - 0.04 * env, sin(a))).normalized()
        c_pts.append(d_out * (moon_surface_radius(d_out) + 0.018))
        c_rads.append(0.008 + 0.032 * env)  # sleek, razor-sharp horns -> bold sculpted belly!
        c_norms.append(d_out)

        # Inner crescent arc meets outer arc at exact horns (s=0, s=1) and sweeps boldly across hero face (-Y)!
        y_in = -0.14 - 0.68 * (sin(pi * s) ** 0.82)
        d_in = Vector((cos(a), y_in, sin(a))).normalized()
        ci_pts.append(d_in * (moon_surface_radius(d_in) + 0.018))
        ci_rads.append(0.007 + 0.015 * env)
        ci_norms.append(d_in)

    mb.add_tube(c_pts, c_rads, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.62, normal_hints=c_norms)
    mb.add_tube(ci_pts, ci_rads, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.68, normal_hints=ci_norms)

    # Tiny sculpted 4-point star jewel nestled gracefully near the upper crescent horn!
    horn_a = center_ang - 0.44 * span
    d_horn = Vector((cos(horn_a), -0.40, sin(horn_a))).normalized()
    mb.add_star(d_horn * (moon_surface_radius(d_horn) + 0.022), d_horn, Vector((0, 0, 1)), r_outer=0.068, r_inner=0.022, half_thick=0.020, points=4)

    # 2. REFINED RAISED CRATER RINGS OF DIFFERENT SIZES (finer gold jewelry rims matching MOON_CRATERS!)
    for idx, (lat_d, lon_d, ang_d, _, _, has_ring) in enumerate(MOON_CRATERS):
        if not has_ring:
            continue
        c_dir = sph_to_vec(lat_d, lon_d)
        ref = Vector((0, 0, 1)) if abs(c_dir.z) < 0.9 else Vector((1, 0, 0))
        t1 = (ref - c_dir * ref.dot(c_dir)).normalized()
        t2 = c_dir.cross(t1).normalized()
        ang_r = radians(ang_d)
        segs = 32 if ang_d >= 9.0 else 24
        pts_r, rads_r, norms_r = [], [], []
        # Refined width: 0.011 to 0.019 native -> 0.050 to 0.086 studs at 9-stud final size (crisp, never chunky!)
        tube_r = 0.010 + 0.00068 * ang_d
        for k in range(segs):
            th = k * tau / segs
            d = (c_dir * cos(ang_r) + (t1 * cos(th) + t2 * sin(th)) * sin(ang_r)).normalized()
            r_s = moon_surface_radius(d) + 0.016
            pts_r.append(d * r_s)
            # Subtle sunlit crescent thickening along upper-left rim of each crater!
            rads_r.append(tube_r * (0.78 + 0.34 * cos(th - 2.2)))
            norms_r.append(d)
        mb.add_tube(pts_r, rads_r, sides=4, closed=True, smooth=True, aspect=0.78, normal_hints=norms_r)

        if idx == 0:
            # Primary hero crater: delicate inner ring + crisp 4-point star center peak
            ang_in = radians(ang_d * 0.62)
            pi_r, ri_r, ni_r = [], [], []
            for k in range(28):
                th = k * tau / 28
                d = (c_dir * cos(ang_in) + (t1 * cos(th) + t2 * sin(th)) * sin(ang_in)).normalized()
                pi_r.append(d * (moon_surface_radius(d) + 0.014))
                ri_r.append(0.0095)
                ni_r.append(d)
            mb.add_tube(pi_r, ri_r, sides=4, closed=True, smooth=True, aspect=0.75, normal_hints=ni_r)
            p_cent = c_dir * (moon_surface_radius(c_dir) + 0.020)
            mb.add_star(p_cent, c_dir, t1, r_outer=0.072, r_inner=0.024, half_thick=0.022, points=4)

    # 3. FINE TILTED ORBIT RING CARRYING TWO SMALL MOONS + STRING OF BEAD STARS
    orbit_rot = Euler((radians(21.0), radians(-25.0), radians(8.0)), "XYZ").to_matrix()
    orb_x = orbit_rot @ Vector((1.0, 0.0, 0.0))
    orb_y = orbit_rot @ Vector((0.0, 1.0, 0.0))
    orb_n = orbit_rot @ Vector((0.0, 0.0, 1.0))

    r_orbit = 1.44
    mb.add_ring(Vector((0, 0, 0)), orb_n, radius=r_orbit, tube_rad=0.019, tube_z=0.015, segs=60, sides=4, smooth=True)

    # Delicate secondary companion orbital arc
    arc_pts, arc_rads, arc_norms = [], [], []
    n_arc = 30
    for i in range(n_arc + 1):
        s = i / n_arc
        a = radians(-165.0) + radians(215.0) * s
        p = (orb_x * cos(a) + orb_y * sin(a)) * 1.33
        arc_pts.append(p)
        arc_rads.append(0.011 * (0.35 + 0.65 * sin(pi * s)))
        arc_norms.append(orb_n)
    mb.add_tube(arc_pts, arc_rads, sides=4, closed=False, cap_ends=True, smooth=True, aspect=0.82, normal_hints=arc_norms)

    # Small Moon 1 (front-right lower sweep, ringed miniature moonlet!)
    a_m1 = radians(-38.0)
    p_m1 = (orb_x * cos(a_m1) + orb_y * sin(a_m1)) * r_orbit
    mb.add_bead(p_m1, orb_n, radius=0.088, z_scale=1.0, u_segs=16, v_segs=8)
    m1_ring_n = (orb_n * 0.72 + orb_x * 0.55 - orb_y * 0.42).normalized()
    mb.add_ring(p_m1, m1_ring_n, radius=0.152, tube_rad=0.015, tube_z=0.011, segs=24, sides=4, smooth=True)

    # Small Moon 2 (upper-left sweep)
    a_m2 = radians(142.0)
    p_m2 = (orb_x * cos(a_m2) + orb_y * sin(a_m2)) * r_orbit
    mb.add_bead(p_m2, orb_n, radius=0.062, z_scale=1.0, u_segs=14, v_segs=7)

    # String of 11 Bead Stars along orbit ring (graduated pearls & crisp 4-point sparkles!)
    star_angles_deg = [-122, -104, -88, -74, -60, -14, 10, 38, 74, 110, 178]
    for si, ad in enumerate(star_angles_deg):
        a = radians(ad)
        p = (orb_x * cos(a) + orb_y * sin(a)) * r_orbit
        tang = (-orb_x * sin(a) + orb_y * cos(a)).normalized()
        if si in (2, 6, 9):
            star_n = (p.normalized() * 0.30 + Vector((0, -1, 0)) * 0.95).normalized()
            mb.add_star(p, star_n, tang, r_outer=0.078, r_inner=0.026, half_thick=0.022, points=4)
        else:
            rad_b = 0.026 + 0.016 * (1.0 - abs(si - 4) / 6.0)
            mb.add_bead(p, orb_n, radius=rad_b, z_scale=1.0, u_segs=10, v_segs=5)

    # 4. CROWN OF TWELVE THIN ECLIPSE RAYS OF UNEQUAL LENGTH STANDING OFF THE SURFACE
    ray_specs = [
        (90.0,  1.08, 1.62, 0.036, True),   # 12 o'clock Primary
        (60.0,  1.09, 1.32, 0.023, False),
        (30.0,  1.08, 1.46, 0.029, False),
        (0.0,   1.08, 1.58, 0.035, True),   # 3 o'clock Primary
        (-30.0, 1.09, 1.30, 0.022, False),
        (-60.0, 1.08, 1.44, 0.029, False),
        (-90.0, 1.08, 1.60, 0.036, True),   # 6 o'clock Primary
        (-120.0, 1.09, 1.32, 0.023, False),
        (-150.0, 1.08, 1.46, 0.029, False),
        (180.0, 1.08, 1.58, 0.035, True),   # 9 o'clock Primary
        (150.0, 1.09, 1.30, 0.022, False),
        (120.0, 1.08, 1.44, 0.029, False),
    ]
    front_n = Vector((0.0, -1.0, 0.0))
    for ad, r0, r1, bw, has_gem in ray_specs:
        a = radians(ad)
        d = Vector((cos(a), 0.0, sin(a)))
        pts = [
            d * r0,
            d * (r0 + (r1 - r0) * 0.22),
            d * (r0 + (r1 - r0) * 0.60),
            d * r1,
        ]
        rads = [bw * 0.52, bw, bw * 0.48, 0.008]
        mb.add_tube(pts, rads, sides=4, closed=False, cap_ends=True, smooth=False, aspect=0.72, normal_hints=[front_n] * 4)
        if has_gem:
            mb.add_star(d * (r0 + 0.055), front_n, d, r_outer=0.072, r_inner=0.024, half_thick=0.024, points=4)

    return mb.build_object()


# =============================================================================
# 5. PROCEDURAL CELESTIAL TEXTURES (512x1024 PetalMap, 1024x512 MoonMap)
# =============================================================================


def _hash3(ix: np.ndarray, iy: np.ndarray, iz: np.ndarray) -> np.ndarray:
    h = ix * 374761393 + iy * 668265263 + iz * 2147483647
    h = (h ^ (h >> 13)) * 1274126177
    h = h ^ (h >> 16)
    return (h & 0xFFFF).astype(np.float32) / 65535.0


def value_noise_3d(x: np.ndarray, y: np.ndarray, z: np.ndarray) -> np.ndarray:
    ix = np.floor(x).astype(np.int32)
    iy = np.floor(y).astype(np.int32)
    iz = np.floor(z).astype(np.int32)
    fx, fy, fz = x - ix, y - iy, z - iz
    ux = fx * fx * fx * (fx * (fx * 6.0 - 15.0) + 10.0)
    uy = fy * fy * fy * (fy * (fy * 6.0 - 15.0) + 10.0)
    uz = fz * fz * fz * (fz * (fz * 6.0 - 15.0) + 10.0)

    c000 = _hash3(ix, iy, iz)
    c100 = _hash3(ix + 1, iy, iz)
    c010 = _hash3(ix, iy + 1, iz)
    c110 = _hash3(ix + 1, iy + 1, iz)
    c001 = _hash3(ix, iy, iz + 1)
    c101 = _hash3(ix + 1, iy, iz + 1)
    c011 = _hash3(ix, iy + 1, iz + 1)
    c111 = _hash3(ix + 1, iy + 1, iz + 1)

    x00 = c000 + ux * (c100 - c000)
    x10 = c010 + ux * (c110 - c010)
    x01 = c001 + ux * (c101 - c001)
    x11 = c011 + ux * (c111 - c011)
    y0 = x00 + uy * (x10 - x00)
    y1 = x01 + uy * (x11 - x01)
    return y0 + uz * (y1 - y0)


def fbm_3d(x: np.ndarray, y: np.ndarray, z: np.ndarray, octaves: int = 5) -> np.ndarray:
    x, y, z = np.broadcast_arrays(x, y, z)
    total = np.zeros_like(x, dtype=np.float32)
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for _ in range(octaves):
        total += amp * value_noise_3d(x * freq, y * freq, z * freq)
        norm += amp
        amp *= 0.5
        freq *= 2.08
    return total / norm


def save_gray_png(path: Path, arr_hw: np.ndarray):
    h, w = arr_hw.shape
    a = np.clip(arr_hw, 0.0, 1.0).astype(np.float32)
    rgba = np.empty((h, w, 4), dtype=np.float32)
    rgba[..., 0] = a
    rgba[..., 1] = a
    rgba[..., 2] = a
    rgba[..., 3] = 1.0
    img = bpy.data.images.new(path.stem, width=w, height=h, alpha=True, float_buffer=False)
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def generate_petal_map() -> Path:
    """BloodPetalsPetalMap.png (512 x 1024): white=bright, black=invisible.
    Controlled luminous range: velvety glow from base (no harsh white blowout!),
    delicate curving parallel veins, soft star speckle toward the tip, crisp bright margin."""
    w, h = 512, 1024
    u = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    v = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    uc = (u - 0.5) * 2.0  # [-1, 1]
    sin_pv = np.maximum(np.sin(np.pi * np.clip(v, 0.0, 1.0)), 0.0)

    # 1. Velvety feathered glow radiating up from the petal base (peaks ~0.78, smooth falloff!)
    r_base = np.sqrt((uc * 0.78) ** 2 + (v * 1.85) ** 2)
    base_glow = 0.66 * np.exp(-(r_base / 0.48) ** 1.55) + 0.16 * np.exp(-((v - 0.14) / 0.30) ** 2) * (1.0 - 0.55 * uc * uc)

    # 2. Fine parallel fanning veins curving gracefully along the petal silhouette
    fan_coord = uc * (0.76 + 0.24 * (1.0 - 0.40 * v))
    v_primary = np.abs(np.cos(fan_coord * np.pi * 9.5)) ** 12.0
    v_secondary = np.abs(np.cos(fan_coord * np.pi * 19.0 + 0.5)) ** 16.0
    vein_env = (sin_pv ** 0.45) * (1.0 - 0.18 * v) + 0.18 * np.exp(-((v / 0.12) ** 2))
    veins = (0.34 * v_primary + 0.14 * v_secondary) * vein_env

    # Subtle glowing centre-crease halo
    midrib = 0.22 * np.exp(-((uc / 0.055) ** 2)) * (sin_pv ** 0.5)

    # 3. Crisp brighter margin along outer edges (|uc| -> 1) and luminous tip flare
    edge_dist = 1.0 - np.abs(uc)
    margin_glow = 0.72 * np.exp(-(edge_dist / 0.068) ** 1.8) + 0.18 * np.exp(-(edge_dist / 0.20) ** 1.5)
    tip_glow = 0.44 * np.exp(-(((1.0 - v) / 0.15) ** 1.6)) * np.exp(-((uc / 0.60) ** 2))

    # 4. Soft celestial nebula dust & delicate star speckle toward the upper half / tip
    nebula = fbm_3d(uc * 5.0 + 2.1, v * 9.0 + 1.3, np.full_like(uc + v, 0.7), octaves=4)
    tip_mask = (np.clip((v - 0.38) / 0.56, 0.0, 1.0) ** 1.2) * (1.0 - 0.15 * uc * uc)
    soft_dust = 0.24 * np.clip((nebula - 0.46) * 2.3, 0.0, 1.0) * tip_mask

    rng = np.random.default_rng(4207)
    speckle = np.zeros((h, w), dtype=np.float32)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    for _ in range(210):
        sv = rng.uniform(0.40, 0.96)
        su = rng.uniform(0.08, 0.92)
        rad = rng.uniform(1.5, 4.6)
        amp = rng.uniform(0.28, 0.88) * ((sv - 0.32) / 0.68)
        cy, cx = sv * (h - 1), su * (w - 1)
        y0, y1 = max(0, int(cy - rad * 3)), min(h, int(cy + rad * 3) + 1)
        x0, x1 = max(0, int(cx - rad * 3)), min(w, int(cx + rad * 3) + 1)
        dy = (yy[y0:y1, x0:x1] - cy) / rad
        dx = (xx[y0:y1, x0:x1] - cx) / rad
        speckle[y0:y1, x0:x1] += amp * np.exp(-(dx * dx + dy * dy) * 1.45)

    lum = 0.05 + base_glow + veins + midrib + margin_glow + tip_glow + soft_dust + speckle
    lum = np.clip(lum, 0.0, 0.98) ** 1.12

    out_path = OUT / "BloodPetalsPetalMap.png"
    save_gray_png(out_path, lum)
    return out_path


def generate_moon_map() -> Path:
    """BloodPetalsMoonMap.png (1024 x 512): equirectangular, seamless 3D spherical projection.
    Maria, craters with refined bright rims & radial ejecta rays, soft terminator, faint star speckle."""
    w, h = 1024, 512
    u = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    v = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]

    lon = -np.pi + 2.0 * np.pi * u
    lat = -0.5 * np.pi + np.pi * v
    cl = np.cos(lat)
    sx = cl * np.cos(lon)
    sy = cl * np.sin(lon)
    sz = np.sin(lat)

    # 1. Rich lunar highlands texture
    n_large = fbm_3d(sx * 2.5 + 3.1, sy * 2.5 - 1.7, sz * 2.5 + 0.9, octaves=5)
    n_fine = fbm_3d(sx * 9.0 - 2.3, sy * 9.0 + 4.1, sz * 9.0 - 1.2, octaves=4)
    lum = 0.44 + 0.28 * (n_large - 0.5) + 0.16 * (n_fine - 0.5)

    # 2. Deep velvety Maria basins matching MOON_MARIA
    for lat_d, lon_d, ang_d, _ in MOON_MARIA:
        c = sph_to_vec(lat_d, lon_d)
        dot = np.clip(sx * c.x + sy * c.y + sz * c.z, -1.0, 1.0)
        ang = np.arccos(dot)
        rad = np.float32(radians(ang_d))
        ang_w = ang + 0.15 * rad * (n_large - 0.5)
        mask = np.clip(1.0 - ang_w / rad, 0.0, 1.0)
        mare_profile = mask * mask * (3.0 - 2.0 * mask)
        lum *= (1.0 - 0.68 * mare_profile)
        rim_m = np.exp(-(((ang_w / rad) - 1.04) / 0.14) ** 2)
        lum += 0.08 * rim_m

    # 3. Craters with dark bowls, crisp bright rims & delicate radial ejecta rays matching MOON_CRATERS
    for c_idx, (lat_d, lon_d, ang_d, _, _, _) in enumerate(MOON_CRATERS):
        c = sph_to_vec(lat_d, lon_d)
        dot = np.clip(sx * c.x + sy * c.y + sz * c.z, -1.0, 1.0)
        ang = np.arccos(dot)
        rad = np.float32(radians(ang_d))
        t = ang / rad
        bowl = np.clip(1.0 - t * t, 0.0, 1.0) ** 1.3
        lum *= (1.0 - 0.52 * bowl)
        # Refined bright rim (narrower so it harmonizes with 3D gold crater rings!)
        rim = np.exp(-((t - 0.99) / 0.095) ** 2)
        # Subtle radial ejecta streaks on primary craters
        if c_idx < 3:
            ref = Vector((0, 0, 1)) if abs(c.z) < 0.9 else Vector((1, 0, 0))
            t1 = (ref - c * ref.dot(c)).normalized()
            t2 = c.cross(t1).normalized()
            px = sx * t1.x + sy * t1.y + sz * t1.z
            py = sx * t2.x + sy * t2.y + sz * t2.z
            az = np.arctan2(py, px)
            ray_pat = (0.5 + 0.5 * np.cos(az * 7.0 + c_idx * 1.4)) ** 3.0
            ejecta = 0.22 * ray_pat * np.exp(-((t - 1.15) / 0.65) ** 2) * (t > 0.92)
        else:
            ejecta = 0.14 * np.exp(-((t - 1.12) / 0.38) ** 2)
        lum += 0.44 * rim + ejecta

    # 4. Soft dramatic crescent terminator (bright sunlit upper-left crescent, deep velvety blood-plum right!)
    light_dir = Vector((-0.72, -0.52, 0.46)).normalized()
    ndotl = sx * light_dir.x + sy * light_dir.y + sz * light_dir.z
    term = 0.20 + 0.80 * (1.0 / (1.0 + np.exp(-4.8 * (ndotl + 0.08))))
    lum = lum * term + 0.16 * (np.clip(ndotl, 0.0, 1.0) ** 2.0)

    # 5. Faint cosmic star speckle
    rng = np.random.default_rng(9103)
    star_layer = np.zeros((h, w), dtype=np.float32)
    for _ in range(240):
        u_s = rng.uniform(0.0, 1.0)
        v_s = rng.uniform(0.08, 0.92)
        cx, cy = int(u_s * (w - 1)), int(v_s * (h - 1))
        rad = rng.uniform(1.1, 2.8)
        amp = rng.uniform(0.18, 0.55)
        y0, y1 = max(0, int(cy - rad * 3)), min(h, int(cy + rad * 3) + 1)
        x0, x1 = max(0, int(cx - rad * 3)), min(w, int(cx + rad * 3) + 1)
        yy, xx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
        d2 = ((yy - cy) / rad) ** 2 + ((xx - cx) / rad) ** 2
        star_layer[y0:y1, x0:x1] += amp * np.exp(-d2 * 1.5)

    lum = np.clip(lum + star_layer * 0.72, 0.02, 0.98)

    out_path = OUT / "BloodPetalsMoonMap.png"
    save_gray_png(out_path, lum)
    return out_path


# =============================================================================
# FBX EXPORT & STRICT VALIDATION (matching astral_clock.py exactly)
# =============================================================================


def export_fbx(ob: bpy.types.Object, max_tris: int) -> dict:
    if not ob.data.materials:
        mat = bpy.data.materials.new(f"{ob.name}_Mat")
        ob.data.materials.append(mat)

    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)

    ob.data.calc_loop_triangles()
    tris = len(ob.data.loop_triangles)
    assert 0 < tris <= max_tris, f"{ob.name}: {tris} tris exceeds budget {max_tris}"
    assert len(ob.data.uv_layers) >= 1, f"{ob.name}: missing UV layer"
    assert ob.location.length == 0 and ob.rotation_euler.to_quaternion().angle == 0 and tuple(ob.scale) == (1, 1, 1), (
        f"{ob.name}: unapplied transform"
    )

    fbx_path = OUT / f"{ob.name}.fbx"
    bpy.ops.export_scene.fbx(
        filepath=str(fbx_path),
        use_selection=True,
        object_types={"MESH"},
        apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_ALL",
        axis_forward="-Z",
        axis_up="Y",
        mesh_smooth_type="FACE",
        use_triangles=True,
        bake_anim=False,
        add_leaf_bones=False,
    )

    lower = Vector(tuple(min(c[i] for c in ob.bound_box) for i in range(3)))
    upper = Vector(tuple(max(c[i] for c in ob.bound_box) for i in range(3)))
    size_bl = upper - lower
    info = {
        "triangles": tris,
        "native_size_blender_xyz": [round(size_bl.x, 4), round(size_bl.y, 4), round(size_bl.z, 4)],
        "native_size_roblox_xyz": [round(size_bl.x, 4), round(size_bl.z, 4), round(size_bl.y, 4)],
        "bbox_min_blender": [round(lower.x, 4), round(lower.y, 4), round(lower.z, 4)],
        "bbox_max_blender": [round(upper.x, 4), round(upper.y, 4), round(upper.z, 4)],
    }
    print(f"EXPORT {ob.name}: {tris} tris | size_bl={info['native_size_blender_xyz']} | size_rbx={info['native_size_roblox_xyz']}")
    return info


# =============================================================================
# RENDERING: STUDIO CLAY PREVIEWS (1200x800, auto-fitted!) & JEWEL EEVEE LOOK RENDERS
# =============================================================================


def clear_scene():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.cameras, bpy.data.lights, bpy.data.images, bpy.data.node_groups):
        for item in list(block):
            if item.users == 0:
                block.remove(item)


def make_clay_mat(
    name: str,
    color: tuple[float, float, float],
    metallic: float = 0.0,
    roughness: float = 0.42,
    emit: float = 0.0,
):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emit > 0.0 and "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (*color, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit
    mat.diffuse_color = (*color, 1.0)
    return mat


def make_look_skin_mat(
    name: str,
    tint: tuple[float, float, float],
    rim_tint: tuple[float, float, float],
    tex_path: Path,
    opacity: float = 0.35,
    emit_strength: float = 0.72,
    backface_cull: bool = False,
) -> bpy.types.Material:
    """Jewel-like translucent crimson/rose luminous glass (~35% opaque) with texture as emission,
    preserving deep saturated storybook color with zero whiteout even across overlapping crowns!"""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    if hasattr(mat, "surface_render_method"):
        mat.surface_render_method = "BLENDED"
    mat.use_backface_culling = backface_cull
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tex = nt.nodes.new("ShaderNodeTexImage")
    img = bpy.data.images.load(str(tex_path), check_existing=True)
    img.colorspace_settings.name = "Non-Color"
    tex.image = img

    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    transp.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)

    # Rich tinted glass base
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*tint, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.20
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.65

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.32

    # Controlled opacity (~35% base + subtle texture/Fresnel presence)
    m_tex_op = nt.nodes.new("ShaderNodeMath")
    m_tex_op.operation = "MULTIPLY"
    m_tex_op.inputs[1].default_value = 0.24
    nt.links.new(tex.outputs["Color"], m_tex_op.inputs[0])

    m_op1 = nt.nodes.new("ShaderNodeMath")
    m_op1.operation = "ADD"
    m_op1.inputs[0].default_value = opacity
    nt.links.new(m_tex_op.outputs["Value"], m_op1.inputs[1])

    m_fr_op = nt.nodes.new("ShaderNodeMath")
    m_fr_op.operation = "MULTIPLY"
    m_fr_op.inputs[1].default_value = 0.18
    nt.links.new(lw.outputs["Facing"], m_fr_op.inputs[0])

    m_op2 = nt.nodes.new("ShaderNodeMath")
    m_op2.operation = "ADD"
    m_op2.use_clamp = True
    nt.links.new(m_op1.outputs["Value"], m_op2.inputs[0])
    nt.links.new(m_fr_op.outputs["Value"], m_op2.inputs[1])

    # Color shifts subtly from deep saturated tint in core to luminous rose-ivory on Fresnel rim
    mix_col = nt.nodes.new("ShaderNodeMix")
    mix_col.data_type = "RGBA"
    mix_col.inputs["A"].default_value = (*tint, 1.0)
    mix_col.inputs["B"].default_value = (*rim_tint, 1.0)
    nt.links.new(lw.outputs["Facing"], mix_col.inputs["Factor"])

    # Texture drives emission INSIDE the glass (using Principled Emission so it blends naturally with opacity!)
    m_em_fr = nt.nodes.new("ShaderNodeMath")
    m_em_fr.operation = "MULTIPLY"
    m_em_fr.inputs[1].default_value = 0.18
    nt.links.new(lw.outputs["Facing"], m_em_fr.inputs[0])

    m_em_sum = nt.nodes.new("ShaderNodeMath")
    m_em_sum.operation = "ADD"
    nt.links.new(tex.outputs["Color"], m_em_sum.inputs[0])
    nt.links.new(m_em_fr.outputs["Value"], m_em_sum.inputs[1])

    m_em_str = nt.nodes.new("ShaderNodeMath")
    m_em_str.operation = "MULTIPLY"
    m_em_str.inputs[1].default_value = emit_strength
    nt.links.new(m_em_sum.outputs["Value"], m_em_str.inputs[0])

    if "Emission Color" in bsdf.inputs:
        nt.links.new(mix_col.outputs["Result"], bsdf.inputs["Emission Color"])
        nt.links.new(m_em_str.outputs["Value"], bsdf.inputs["Emission Strength"])

    mix_glass = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(m_op2.outputs["Value"], mix_glass.inputs["Fac"])
    nt.links.new(transp.outputs["BSDF"], mix_glass.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix_glass.inputs[2])

    nt.links.new(mix_glass.outputs["Shader"], out.inputs["Surface"])
    return mat


def make_look_inlay_mat(
    name: str,
    color: tuple[float, float, float] = (1.0, 0.72, 0.22),
    strength: float = 2.1,
) -> bpy.types.Material:
    """Rich molten gold inlay that glows warmly without blowing out to white!"""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.78
    bsdf.inputs["Roughness"].default_value = 0.24
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (*color, 1.0)
        bsdf.inputs["Emission Strength"].default_value = strength

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def setup_eevee_scene(bg_hex: tuple[float, float, float], bloom: bool = True, res=(1280, 800)):
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = res[0]
    scene.render.resolution_y = res[1]
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.view_settings.view_transform = "AgX" if "AgX" in [i.identifier for i in scene.view_settings.bl_rna.properties["view_transform"].enum_items] else "Standard"
    scene.view_settings.exposure = 0.0

    if scene.world is None:
        scene.world = bpy.data.worlds.new("World")
    scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (*bg_hex, 1.0)
    bg.inputs["Strength"].default_value = 1.0

    if bloom:
        tree = bpy.data.node_groups.new("LookBloom", "CompositorNodeTree")
        scene.compositing_node_group = tree
        tree.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        rl = tree.nodes.new("CompositorNodeRLayers")
        gl = tree.nodes.new("CompositorNodeGlare")
        gl.inputs["Type"].default_value = "Bloom"
        gl.inputs["Threshold"].default_value = 1.35
        gl.inputs["Strength"].default_value = 0.32
        gl.inputs["Size"].default_value = 0.58
        out = tree.nodes.new("NodeGroupOutput")
        tree.links.new(rl.outputs["Image"], gl.inputs["Image"])
        tree.links.new(gl.outputs["Image"], out.inputs["Image"])
        scene.render.use_compositing = True
    else:
        scene.render.use_compositing = False


def add_studio_lights(intensity: float = 1.0):
    def _light(name, ltype, loc, rot, energy, color, size=4.0):
        ld = bpy.data.lights.new(name, type=ltype)
        ld.energy = energy * intensity
        ld.color = color
        if ltype == "AREA":
            ld.size = size
        lo = bpy.data.objects.new(name, ld)
        bpy.context.collection.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = rot
        return lo

    _light("Key", "AREA", (-14, -18, 22), (radians(52), 0, radians(-36)), 1800, (1.0, 0.92, 0.88), size=12)
    _light("Rim", "AREA", (16, 18, 16), (radians(118), 0, radians(142)), 1600, (0.70, 0.78, 1.0), size=14)
    _light("Fill", "AREA", (12, -16, 4), (radians(78), 0, radians(38)), 550, (1.0, 0.50, 0.68), size=14)


def aim_camera(loc: tuple[float, float, float], target: tuple[float, float, float], lens: float = 48.0, ortho_scale: float | None = None):
    scene = bpy.context.scene
    cam_data = bpy.data.cameras.new("Cam")
    if ortho_scale is not None:
        cam_data.type = "ORTHO"
        cam_data.ortho_scale = ortho_scale
    else:
        cam_data.type = "PERSP"
        cam_data.lens = lens
    cam_data.clip_start = 0.05
    cam_data.clip_end = 500.0
    cam = bpy.data.objects.new("Cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = Vector(loc)
    direction = Vector(target) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam
    return cam


def compute_bounds(objs: list[bpy.types.Object]) -> tuple[Vector, float]:
    pts = [ob.matrix_world @ Vector(c) for ob in objs for c in ob.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return (lo + hi) * 0.5, max((hi - lo).x, (hi - lo).y, (hi - lo).z, 0.1)


def render_clay_sheet(
    out_path: Path,
    objs: list[bpy.types.Object],
    views: list[tuple[tuple[float, float, float], float]],
    tile_res=(600, 400),
):
    """Render 2x2 studio clay multi-view sheet (1200x800) with exact camera-space auto-framing (ZERO cropping!)
    and bright, clean 360-degree studio lighting so top AND underside details read razor-sharp."""
    setup_eevee_scene(bg_hex=(0.016, 0.022, 0.048), bloom=False, res=tile_res)
    scene = bpy.context.scene
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.25

    center, ext = compute_bounds(objs)
    # Sample all vertices once for exact camera-space framing
    all_pts = [ob.matrix_world @ v.co for ob in objs for v in ob.data.vertices]
    aspect_ratio = tile_res[0] / tile_res[1]

    for l in list(bpy.data.objects):
        if l.type in ("LIGHT", "CAMERA"):
            bpy.data.objects.remove(l, do_unlink=True)

    def _l(name, offset, energy, col):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy = energy * (ext * ext)
        ld.color = col
        ld.size = ext * 1.8
        lo = bpy.data.objects.new(name, ld)
        scene.collection.objects.link(lo)
        lo.location = center + Vector(offset).normalized() * (ext * 2.8)
        lo.rotation_euler = (center - lo.location).to_track_quat("-Z", "Y").to_euler()

    # Balanced bright studio rig (illuminates both top AND bottom views crisply!)
    _l("TopKey", (-0.7, -1.1, 1.3), 38.0, (1.0, 0.97, 0.92))
    _l("TopFill", (1.2, -0.5, 0.8), 22.0, (0.86, 0.91, 1.0))
    _l("BackRim", (0.2, 1.3, 0.9), 20.0, (1.0, 0.89, 0.80))
    _l("BotKey", (0.6, 0.8, -1.3), 26.0, (0.98, 0.92, 0.96))
    _l("BotFill", (-0.9, -0.6, -1.1), 16.0, (0.85, 0.88, 1.0))

    tile_paths = []
    for i, (vdir, margin) in enumerate(views):
        for o in list(bpy.data.objects):
            if o.type == "CAMERA":
                bpy.data.objects.remove(o, do_unlink=True)
        cam_loc = center + Vector(vdir).normalized() * (ext * 3.0)
        q = (center - cam_loc).to_track_quat("-Z", "Y")
        cam_right = q @ Vector((1, 0, 0))
        cam_up = q @ Vector((0, 1, 0))
        xs = [(p - center).dot(cam_right) for p in all_pts]
        ys = [(p - center).dot(cam_up) for p in all_pts]
        cx = 0.5 * (min(xs) + max(xs))
        cy = 0.5 * (min(ys) + max(ys))
        span_x = max(xs) - min(xs)
        span_y = max(ys) - min(ys)
        # Exact ortho_scale fitting BOTH horizontal and vertical spans inside the 3:2 tile!
        ortho_sc = max(span_x, span_y * aspect_ratio) * margin
        target_adj = center + cam_right * cx + cam_up * cy
        cam_loc_adj = target_adj + Vector(vdir).normalized() * (ext * 3.0)
        aim_camera(tuple(cam_loc_adj), tuple(target_adj), ortho_scale=ortho_sc)

        tp = OUT / f"_tmp_tile_{i}.png"
        scene.render.filepath = str(tp)
        bpy.ops.render.render(write_still=True)
        tile_paths.append(tp)

    tw, th = tile_res
    canvas = np.zeros((th * 2, tw * 2, 4), dtype=np.float32)
    placements = [(1, 0), (1, 1), (0, 0), (0, 1)]
    for tp, (gy, gx) in zip(tile_paths, placements):
        im = bpy.data.images.load(str(tp))
        pix = np.empty(tw * th * 4, dtype=np.float32)
        im.pixels.foreach_get(pix)
        bpy.data.images.remove(im)
        canvas[gy * th : (gy + 1) * th, gx * tw : (gx + 1) * tw, :] = pix.reshape((th, tw, 4))
        tp.unlink(missing_ok=True)
    canvas[th - 1 : th + 1, :, :3] = 0.05
    canvas[:, tw - 1 : tw + 1, :3] = 0.05
    out_im = bpy.data.images.new(out_path.stem, width=tw * 2, height=th * 2, alpha=True, float_buffer=False)
    out_im.pixels.foreach_set(canvas.ravel())
    out_im.filepath_raw = str(out_path)
    out_im.file_format = "PNG"
    out_im.save()
    bpy.data.images.remove(out_im)


def add_scale_figure(z_base: float = 0.0) -> list[bpy.types.Object]:
    """5-stud tall clean grey Roblox-proportioned mannequin standing at (0, 0, z_base)."""
    mat = make_clay_mat("FigureGrey", (0.46, 0.48, 0.54), metallic=0.0, roughness=0.58)
    parts = [
        ("FigLegL", (0.44, 0.44, 1.85), (-0.25, 0.0, z_base + 0.925)),
        ("FigLegR", (0.44, 0.44, 1.85), (0.25, 0.0, z_base + 0.925)),
        ("FigTorso", (1.02, 0.52, 1.85), (0.0, 0.0, z_base + 2.775)),
        ("FigArmL", (0.40, 0.42, 1.75), (-0.75, 0.0, z_base + 2.725)),
        ("FigArmR", (0.40, 0.42, 1.75), (0.75, 0.0, z_base + 2.725)),
    ]
    created = []
    for name, sz, loc in parts:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc)
        ob = bpy.context.active_object
        ob.name = name
        ob.scale = sz
        bpy.ops.object.transform_apply(scale=True)
        bpy.ops.object.modifier_add(type="BEVEL")
        ob.modifiers["Bevel"].width = 0.08
        ob.modifiers["Bevel"].segments = 2
        bpy.ops.object.modifier_apply(modifier="Bevel")
        for p in ob.data.polygons:
            p.use_smooth = True
        ob.data.materials.append(mat)
        created.append(ob)

    bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=12, radius=0.55, location=(0.0, 0.0, z_base + 4.35))
    head = bpy.context.active_object
    head.name = "FigHead"
    head.scale = (0.95, 0.95, 1.05)
    bpy.ops.object.transform_apply(scale=True)
    for p in head.data.polygons:
        p.use_smooth = True
    head.data.materials.append(mat)
    created.append(head)
    return created


def link_copy(src: bpy.types.Object, name: str, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), mat=None) -> bpy.types.Object:
    ob = bpy.data.objects.new(name, src.data)
    bpy.context.collection.objects.link(ob)
    ob.location = loc
    ob.rotation_euler = rot
    ob.scale = scale
    if mat is not None:
        ob.data = src.data.copy()
        ob.data.materials.clear()
        ob.data.materials.append(mat)
    return ob


def place_lotus_assembly(
    mesh_bank: dict[str, bpy.types.Object],
    mats: dict[str, bpy.types.Material],
    bud: bool = False,
):
    """Place the heart + 3 crowns (8 outer, 8 mid, 6 inner) in Open or Closed Bud pose."""
    link_copy(mesh_bank["BloodPetalsHeart"], "HeartInst", loc=(0, 0, 0.02), mat=mats["heart_gold"])

    # Open pose: 8 outer almost flat (6 deg), 8 mid at 35 deg, 6 inner at 65 deg.
    # Bud pose: signature beat 1 - closed tight chalice bud wrapping up around the figure's waist/lower torso!
    crowns = [
        # (prefix, count, r_open, r_bud, z_att, az0, pitch_open, pitch_bud, mat)
        ("Outer", 8, 0.85, 0.88, 0.04, 0.0,   6.0,  52.0, mats["crimson"]),
        ("Mid",   8, 0.78, 0.78, 0.06, 22.5,  35.0, 63.0, mats["rose_crimson"]),
        ("Inner", 6, 0.70, 0.68, 0.08, 15.0,  65.0, 73.0, mats["rose"]),
    ]
    for prefix, count, r_open, r_bud, z_att, az0, p_open, p_bud, smat in crowns:
        pitch = radians(p_bud if bud else p_open)
        r_att = r_bud if bud else r_open
        skin_src = mesh_bank[f"BloodPetalsLotus{prefix}"]
        inlay_src = mesh_bank[f"BloodPetalsLotus{prefix}Inlay"]
        for i in range(count):
            az = radians(az0 + i * (360.0 / count))
            rot_m = Matrix.Rotation(az - pi / 2.0, 4, "Z") @ Matrix.Rotation(pitch, 4, "X")
            loc = Vector((r_att * cos(az), r_att * sin(az), z_att))
            eul = rot_m.to_euler()
            link_copy(skin_src, f"{prefix}Skin_{i}", loc=loc, rot=eul, mat=smat)
            link_copy(inlay_src, f"{prefix}Inlay_{i}", loc=loc, rot=eul, mat=mats["gold"])


def add_subtle_ground_glow():
    """Subtle dark night-plum pond reflection rings under the lotus (blends seamlessly into #0B0C22!)."""
    # Concentric subtle glowing crimson-plum ripple rings on the ground (zero harsh grey disc edge!)
    mb = MeshBuilder("_PondRipples")
    up = Vector((0, 0, 1))
    for rad, tr in ((7.8, 0.032), (9.4, 0.022), (10.8, 0.015)):
        mb.add_ring(Vector((0, 0, -0.02)), up, radius=rad, tube_rad=tr, tube_z=0.008, segs=72, sides=4, smooth=True)
    ring_ob = mb.build_object()
    mat = make_look_inlay_mat("PondRippleMat", (0.62, 0.08, 0.22), strength=0.85)
    ring_ob.data.materials.clear()
    ring_ob.data.materials.append(mat)


# =============================================================================
# MAIN PIPELINE
# =============================================================================


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    clear_scene()

    print("=== Generating procedural celestial textures ===")
    petal_map_path = generate_petal_map()
    moon_map_path = generate_moon_map()
    print(f"Saved {petal_map_path.name} and {moon_map_path.name}")

    print("=== Building and exporting 11 meshes ===")
    mesh_bank: dict[str, bpy.types.Object] = {}
    metrics_meshes: dict[str, dict] = {}

    for crown in ("Outer", "Mid", "Inner"):
        skin = build_lotus_skin(crown)
        inlay = build_lotus_inlay(crown)
        mesh_bank[skin.name] = skin
        mesh_bank[inlay.name] = inlay
        metrics_meshes[skin.name] = {
            **export_fbx(skin, max_tris=2500),
            "role": "skin",
            "orientation": {"length_roblox": "-Z", "width_roblox": "+-X", "up_roblox": "+Y", "cup_opens_roblox": "+Y"},
            "origin": "petal base pivot (0, 0, 0)",
            "uv_layout": "base at V=0, tip at V=1, fills [0,1]x[0,1]",
        }
        metrics_meshes[inlay.name] = {
            **export_fbx(inlay, max_tris=2500),
            "role": "inlay",
            "orientation": {"length_roblox": "-Z", "width_roblox": "+-X", "up_roblox": "+Y"},
            "origin": "petal base pivot (0, 0, 0), identical to skin",
        }

    heart = build_heart()
    mesh_bank[heart.name] = heart
    metrics_meshes[heart.name] = {
        **export_fbx(heart, max_tris=9000),
        "role": "glowing_inlay",
        "orientation": {"flat_plane_roblox": "XZ", "up_roblox": "+Y"},
        "origin": "disc bottom centre (0, 0, 0)",
    }

    fp_skin, fp_inlay = build_flying_petal()
    mesh_bank[fp_skin.name] = fp_skin
    mesh_bank[fp_inlay.name] = fp_inlay
    metrics_meshes[fp_skin.name] = {
        **export_fbx(fp_skin, max_tris=2500),
        "role": "skin",
        "orientation": {"length_roblox": "-Z", "width_roblox": "+-X", "up_roblox": "+Y"},
        "origin": "petal centre (0, 0, 0)",
        "uv_layout": "base at V=0, tip at V=1, fills [0,1]x[0,1]",
    }
    metrics_meshes[fp_inlay.name] = {
        **export_fbx(fp_inlay, max_tris=2500),
        "role": "inlay",
        "orientation": {"length_roblox": "-Z", "width_roblox": "+-X", "up_roblox": "+Y"},
        "origin": "petal centre (0, 0, 0), relief on both faces",
    }

    moon_shell = build_moon_shell()
    moon_inlay = build_moon_inlay()
    mesh_bank[moon_shell.name] = moon_shell
    mesh_bank[moon_inlay.name] = moon_inlay
    metrics_meshes[moon_shell.name] = {
        **export_fbx(moon_shell, max_tris=9000),
        "role": "skin",
        "native_radius": 1.0,
        "recommended_game_scale": 4.5,
        "orientation": {"hero_face_roblox": "+Z", "north_pole_roblox": "+Y", "east_roblox": "+X"},
        "origin": "sphere centre (0, 0, 0)",
        "uv_layout": "equirectangular matching BloodPetalsMoonMap.png",
    }
    metrics_meshes[moon_inlay.name] = {
        **export_fbx(moon_inlay, max_tris=9000),
        "role": "glowing_inlay",
        "native_radius": 1.0,
        "recommended_game_scale": 4.5,
        "orientation": {"hero_face_roblox": "+Z", "north_pole_roblox": "+Y", "east_roblox": "+X"},
        "origin": "sphere centre (0, 0, 0)",
    }

    metrics = {
        "aura": "Petales de la Lune de Sang",
        "prefix": "BloodPetals",
        "axes_note": "FBX exported with axis_forward=-Z, axis_up=Y (Blender X,Y,Z -> Roblox X,Z,-Y; Blender +Z is Roblox +Y up).",
        "textures": {
            "BloodPetalsPetalMap.png": {"size": [512, 1024], "usage": "Lotus & flying petal luminous skin map (V=0 base, V=1 tip)"},
            "BloodPetalsMoonMap.png": {"size": [1024, 512], "usage": "Equirectangular lunar maria/crater/terminator map (tinted crimson)"},
        },
        "meshes": metrics_meshes,
        "joints": {
            "LotusOuterCrown": {
                "count": 8,
                "attach_radius_studs": 0.85,
                "attach_height_roblox_y": 0.04,
                "azimuth_spacing_deg": 45.0,
                "azimuth_offset_deg": 0.0,
                "pivot_axis_local": "+X (positive pitch lifts tip from -Z up toward +Y)",
                "pitch_open_deg": 6.0,
                "pitch_breathe_range_deg": [3.0, 10.0],
                "pitch_bud_deg": 52.0,
            },
            "LotusMidCrown": {
                "count": 8,
                "attach_radius_studs": 0.78,
                "attach_height_roblox_y": 0.06,
                "azimuth_spacing_deg": 45.0,
                "azimuth_offset_deg": 22.5,
                "pivot_axis_local": "+X",
                "pitch_open_deg": 35.0,
                "pitch_breathe_range_deg": [30.0, 40.0],
                "pitch_bud_deg": 63.0,
            },
            "LotusInnerCrown": {
                "count": 6,
                "attach_radius_studs": 0.70,
                "attach_height_roblox_y": 0.08,
                "azimuth_spacing_deg": 60.0,
                "azimuth_offset_deg": 15.0,
                "pivot_axis_local": "+X",
                "pitch_open_deg": 65.0,
                "pitch_breathe_range_deg": [58.0, 70.0],
                "pitch_bud_deg": 73.0,
            },
            "Heart": {
                "position_roblox": [0.0, 0.02, 0.0],
                "spin_axis_roblox": "+Y",
                "recommended_spin_deg_per_sec": 6.0,
            },
            "BloodMoon": {
                "position_roblox": [5.5, 18.0, -7.2],
                "scale": 4.5,
                "diameter_studs": 9.0,
                "spin_axis_roblox": "+Y",
                "inlay_independent_roll_deg_range": [-8.0, 8.0],
            },
            "FlyingPetals": {
                "count": 26,
                "origin": "centre (0,0,0) for free 3-axis tumble",
                "path": "double helix rising from lotus (y=1.4, r=4.2) to Blood Moon (y=18.0, r=4.8)",
            },
        },
    }
    (OUT / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
    print("Wrote metrics.json")

    # 4. Render Studio Clay Previews (1200x800, exact auto-framing, bright studio clay + bright gold!)
    print("=== Rendering clay previews ===")
    clay_skin = make_clay_mat("ClaySkin", (0.64, 0.28, 0.38), metallic=0.04, roughness=0.40)
    clay_moon = make_clay_mat("ClayMoon", (0.56, 0.22, 0.30), metallic=0.04, roughness=0.46)
    clay_gold = make_clay_mat("ClayGold", (1.0, 0.78, 0.24), metallic=0.35, roughness=0.28, emit=0.14)

    for ob in mesh_bank.values():
        ob.hide_render = True

    def show_only(pairs: list[tuple[str, bpy.types.Material]]) -> list[bpy.types.Object]:
        for ob in mesh_bank.values():
            ob.hide_render = True
        shown = []
        for key, mat in pairs:
            ob = mesh_bank[key]
            ob.hide_render = False
            ob.data.materials.clear()
            ob.data.materials.append(mat)
            shown.append(ob)
        return shown

    petal_views = [
        ((0.0, -0.20, 1.0), 1.15),     # Clean top-down hero view (entire petal visible!)
        ((0.85, -0.65, 0.78), 1.16),   # 3/4 sculptural cup view
        ((1.0, 0.0, 0.16), 1.16),      # Side profile showing deep cup & tip curl
        ((0.45, 0.55, -0.90), 1.16),   # Bright underside keel & ribs view
    ]
    for crown in ("Outer", "Mid", "Inner"):
        objs = show_only([(f"BloodPetalsLotus{crown}", clay_skin), (f"BloodPetalsLotus{crown}Inlay", clay_gold)])
        render_clay_sheet(OUT / f"BloodPetalsLotus{crown}_preview.png", objs, petal_views)
        objs = show_only([(f"BloodPetalsLotus{crown}Inlay", clay_gold)])
        render_clay_sheet(OUT / f"BloodPetalsLotus{crown}Inlay_preview.png", objs, petal_views)

    heart_views = [
        ((0.0, -0.10, 1.0), 1.16),     # Top-down astrolabe engraving
        ((0.75, -0.85, 0.65), 1.18),   # 3/4 view showing stamens
        ((0.0, -1.0, 0.24), 1.18),     # Low side profile (unequal heights!)
        ((-0.65, -0.65, 0.85), 1.18),  # Alternate 3/4 view
    ]
    objs = show_only([("BloodPetalsHeart", clay_gold)])
    render_clay_sheet(OUT / "BloodPetalsHeart_preview.png", objs, heart_views)

    fp_views = [
        ((0.0, -0.15, 1.0), 1.18),     # Top face
        ((0.0, 0.15, -1.0), 1.18),     # Bottom face (both faces have relief!)
        ((0.85, -0.60, 0.55), 1.18),   # 3/4 helical twist
        ((1.0, 0.15, 0.12), 1.18),     # Side S-curve profile
    ]
    objs = show_only([("BloodPetalsPetal", clay_skin), ("BloodPetalsPetalInlay", clay_gold)])
    render_clay_sheet(OUT / "BloodPetalsPetal_preview.png", objs, fp_views)
    objs = show_only([("BloodPetalsPetalInlay", clay_gold)])
    render_clay_sheet(OUT / "BloodPetalsPetalInlay_preview.png", objs, fp_views)

    moon_views = [
        ((0.0, -1.0, 0.10), 1.16),     # Hero front
        ((0.68, -0.82, 0.45), 1.16),   # 3/4 right-upper
        ((-0.72, -0.72, 0.30), 1.16),  # 3/4 left crescent limb
        ((0.35, -0.45, 0.92), 1.16),   # High angle showing orbit ring & moons
    ]
    objs = show_only([("BloodPetalsMoonShell", clay_moon)])
    render_clay_sheet(OUT / "BloodPetalsMoonShell_preview.png", objs, moon_views)
    objs = show_only([("BloodPetalsMoonShell", clay_moon), ("BloodPetalsMoonInlay", clay_gold)])
    render_clay_sheet(OUT / "BloodPetalsMoonInlay_preview.png", objs, moon_views)

    # 5. Render the 6 Jewel-Toned EEVEE Look Renders (night-blue #0B0C22, rich crimson/rose glass, glowing gold!)
    print("=== Rendering 6 EEVEE Look Renders ===")
    night_bg = (0.0033, 0.0038, 0.0168)

    look_mats = {
        "crimson": make_look_skin_mat("LookCrimson", (0.58, 0.020, 0.085), (0.95, 0.24, 0.38), petal_map_path, opacity=0.35, emit_strength=0.78, backface_cull=True),
        "rose_crimson": make_look_skin_mat("LookRoseCrimson", (0.74, 0.055, 0.165), (1.0, 0.42, 0.56), petal_map_path, opacity=0.35, emit_strength=0.88, backface_cull=True),
        "rose": make_look_skin_mat("LookRose", (0.86, 0.14, 0.30), (1.0, 0.58, 0.72), petal_map_path, opacity=0.34, emit_strength=0.95, backface_cull=True),
        "moon_glass": make_look_skin_mat("LookMoon", (0.54, 0.022, 0.075), (0.98, 0.18, 0.28), moon_map_path, opacity=0.46, emit_strength=1.18, backface_cull=True),
        "gold": make_look_inlay_mat("LookGold", (1.0, 0.72, 0.20), strength=2.2),
        "heart_gold": make_look_inlay_mat("LookHeartGold", (1.0, 0.80, 0.32), strength=2.6),
    }

    def reset_look_stage():
        keep = set(mesh_bank.values())
        for ob in list(bpy.data.objects):
            if ob not in keep:
                bpy.data.objects.remove(ob, do_unlink=True)
        for ob in keep:
            ob.hide_render = True
        setup_eevee_scene(bg_hex=night_bg, bloom=True, res=(1280, 800))
        add_studio_lights(intensity=1.0)

    # 5a. BloodPetalsLookFlower_preview.png (open lotus + heart + 5-stud figure, 20 studs slightly above)
    reset_look_stage()
    add_subtle_ground_glow()
    place_lotus_assembly(mesh_bank, look_mats, bud=False)
    add_scale_figure(0.12)
    aim_camera(loc=(0.0, -16.8, 11.2), target=(0.0, 0.0, 1.7), lens=38.0)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookFlower_preview.png")
    bpy.ops.render.render(write_still=True)

    # 5b. BloodPetalsLookSide_preview.png (from the side at ground level, 25 studs)
    reset_look_stage()
    add_subtle_ground_glow()
    place_lotus_assembly(mesh_bank, look_mats, bud=False)
    add_scale_figure(0.12)
    aim_camera(loc=(24.8, -2.5, 2.4), target=(0.0, 0.0, 2.1), lens=44.0)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookSide_preview.png")
    bpy.ops.render.render(write_still=True)

    # 5c. BloodPetalsLookBud_preview.png (signature beat 1: crowns closed into a bud wrapping up around waist/torso!)
    reset_look_stage()
    add_subtle_ground_glow()
    place_lotus_assembly(mesh_bank, look_mats, bud=True)
    add_scale_figure(0.12)
    aim_camera(loc=(6.8, -17.5, 6.2), target=(0.0, 0.0, 2.6), lens=42.0)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookBud_preview.png")
    bpy.ops.render.render(write_still=True)

    # 5d. BloodPetalsLookMoon_preview.png (close on the moon: shell, inlay, orbit ring — full eclipse crown with clean margin!)
    reset_look_stage()
    link_copy(mesh_bank["BloodPetalsMoonShell"], "MoonShellInst", loc=(0, 0, 0), scale=(4.5, 4.5, 4.5), mat=look_mats["moon_glass"])
    link_copy(mesh_bank["BloodPetalsMoonInlay"], "MoonInlayInst", loc=(0, 0, 0), scale=(4.5, 4.5, 4.5), mat=look_mats["gold"])
    aim_camera(loc=(3.6, -30.8, 4.6), target=(0.0, 0.0, 0.0), lens=46.0)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookMoon_preview.png")
    bpy.ops.render.render(write_still=True)

    # 5e. BloodPetalsLookPetal_preview.png (three flying petals in different attitudes, close & cleanly framed!)
    reset_look_stage()
    attitudes = [
        ((-0.92, 0.0, 0.14), (radians(34), radians(-22), radians(-18)), look_mats["rose"]),
        ((0.0, -0.08, -0.06), (radians(-42), radians(26), radians(16)), look_mats["rose_crimson"]),
        ((0.92, 0.04, 0.10), (radians(148), radians(24), radians(-28)), look_mats["crimson"]),
    ]
    for idx, (loc, rot, smat) in enumerate(attitudes):
        link_copy(mesh_bank["BloodPetalsPetal"], f"FP_S_{idx}", loc=loc, rot=rot, mat=smat)
        link_copy(mesh_bank["BloodPetalsPetalInlay"], f"FP_I_{idx}", loc=loc, rot=rot, mat=look_mats["gold"])
    aim_camera(loc=(0.0, -4.1, 1.15), target=(0.0, 0.0, 0.04), lens=48.0)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookPetal_preview.png")
    bpy.ops.render.render(write_still=True)

    # 5f. BloodPetalsLookScene_preview.png (lotus, figure, moon 18 up & 9 behind/side, 20 flying petals on double helix, 35 studs)
    reset_look_stage()
    add_subtle_ground_glow()
    place_lotus_assembly(mesh_bank, look_mats, bud=False)
    add_scale_figure(0.12)
    moon_pos = Vector((5.5, 7.2, 18.0))
    link_copy(mesh_bank["BloodPetalsMoonShell"], "SceneMoonShell", loc=moon_pos, scale=(4.5, 4.5, 4.5), mat=look_mats["moon_glass"])
    link_copy(mesh_bank["BloodPetalsMoonInlay"], "SceneMoonInlay", loc=moon_pos, scale=(4.5, 4.5, 4.5), mat=look_mats["gold"])

    for i in range(20):
        strand = i % 2
        t = (i + 0.5) / 20.0
        spine = Vector((0.0, 0.0, 1.6)).lerp(moon_pos - Vector((0.0, 0.0, 2.2)), t ** 0.92)
        angle = strand * pi + t * 2.1 * tau
        radius = 4.6 * (1.0 - 0.35 * t) + 1.2 * sin(pi * t)
        pos = spine + Vector((radius * cos(angle), radius * sin(angle) * 0.72, 0.0))
        rot = Euler((radians(25 + 42 * sin(i * 1.7)), radians(35 * cos(i * 1.3)), angle + radians(55)), "XYZ")
        pmat = look_mats["rose"] if i % 3 == 0 else (look_mats["rose_crimson"] if i % 3 == 1 else look_mats["crimson"])
        sc = 1.15 + 0.25 * sin(i * 1.9)
        link_copy(mesh_bank["BloodPetalsPetal"], f"HelixP_S_{i}", loc=pos, rot=rot, scale=(sc, sc, sc), mat=pmat)
        link_copy(mesh_bank["BloodPetalsPetalInlay"], f"HelixP_I_{i}", loc=pos, rot=rot, scale=(sc, sc, sc), mat=look_mats["gold"])

    aim_camera(loc=(-2.5, -39.5, 12.8), target=(1.8, 1.5, 11.4), lens=32.5)
    bpy.context.scene.render.filepath = str(OUT / "BloodPetalsLookScene_preview.png")
    bpy.ops.render.render(write_still=True)

    print("=== ALL DONE ===")


if __name__ == "__main__":
    main()
