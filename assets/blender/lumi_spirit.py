"""ASTREIA - Celestial Spirit Bunny "Lumi" Blender sculpt, textures, FBX & previews.

Run headless:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 \
        --python /home/thxo/.cache/astreia-night/cand/lumi_agy/sculpt.py
"""

from __future__ import annotations

import json
import math
from math import atan2, cos, pi, sin, sqrt, tau
from pathlib import Path
import random
import sys

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector
import numpy as np

OUT = Path(__file__).resolve().parent

# ---------------------------------------------------------------------------
# Helpers: math, smoothstep, mesh creation, validation, FBX export
# ---------------------------------------------------------------------------


def clamp(x: float, lo: float, hi: float) -> float:
    return lo if x < lo else (hi if x > hi else x)


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def make_mesh_object(name: str, verts, faces, uvs=None, smooth_all=True, smooth_faces=None):
    """Create a validated, manifold, outward-facing mesh object at origin (0,0,0)."""
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    assert not data.validate(verbose=True), f"Invalid mesh: {name}"

    if smooth_all:
        for p in data.polygons:
            p.use_smooth = True
    elif smooth_faces is not None:
        for idx in smooth_faces:
            data.polygons[idx].use_smooth = True

    bm = bmesh.new()
    bm.from_mesh(data)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))

    loose_v = [v for v in bm.verts if not v.link_faces]
    assert not loose_v, f"{name}: {len(loose_v)} loose verts"
    bad_e = [e for e in bm.edges if not (e.is_manifold and e.is_contiguous)]
    assert not bad_e, f"{name}: {len(bad_e)} non-manifold/non-contiguous edges"
    bad_f = [f for f in bm.faces if f.calc_area() <= 1e-9]
    assert not bad_f, f"{name}: {len(bad_f)} degenerate faces"

    if uvs is not None:
        uv_layer = bm.loops.layers.uv.new("UVMap")
        for f in bm.faces:
            for loop in f.loops:
                u, v = uvs[loop.vert.index]
                loop[uv_layer].uv = (clamp(u, 0.0, 1.0), clamp(v, 0.0, 1.0))

    bm.to_mesh(data)
    bm.free()

    ob = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(ob)
    return ob


def append_component(all_verts, all_faces, verts, faces):
    base = len(all_verts)
    all_verts.extend(verts)
    all_faces.extend(tuple(base + idx for idx in f) for f in faces)


def make_tube_along_points(pts, radii, sides=6, closed=False, cap_ends=True):
    """Build a watertight smooth tube along 3D points with per-point radius (or scalar)."""
    n = len(pts)
    if isinstance(radii, (int, float)):
        radii = [float(radii)] * n
    pts = [Vector(p) for p in pts]

    tangents = []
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
        tangents.append(t.normalized())

    ref = Vector((0, 0, 1)) if abs(tangents[0].z) < 0.9 else Vector((1, 0, 0))
    normal = tangents[0].cross(ref).normalized()
    binormal = tangents[0].cross(normal).normalized()

    verts = []
    faces = []
    rings = []
    for i in range(n):
        if i > 0:
            rot = tangents[i - 1].rotation_difference(tangents[i])
            normal = (rot @ normal).normalized()
            binormal = tangents[i].cross(normal).normalized()
        r = radii[i]
        ring_start = len(verts)
        for s in range(sides):
            ang = s * tau / sides
            offset = normal * (r * cos(ang)) + binormal * (r * sin(ang))
            verts.append(pts[i] + offset)
        rings.append(ring_start)

    seg_count = n if closed else n - 1
    for i in range(seg_count):
        a = rings[i]
        b = rings[(i + 1) % n]
        for s in range(sides):
            s2 = (s + 1) % sides
            faces.append((a + s, b + s, b + s2, a + s2))

    if not closed and cap_ends:
        c0 = len(verts)
        verts.append(pts[0] - tangents[0] * (radii[0] * 0.65))
        c1 = len(verts)
        verts.append(pts[-1] + tangents[-1] * (radii[-1] * 0.65))
        for s in range(sides):
            s2 = (s + 1) % sides
            faces.append((rings[0] + s2, rings[0] + s, c0))
            faces.append((rings[-1] + s, rings[-1] + s2, c1))

    return verts, faces


def make_uv_ellipsoid(center, rx, ry, rz, seg_u=16, seg_v=10, rot_mat=None):
    """Build a watertight UV ellipsoid."""
    c = Vector(center)
    verts = []
    faces = []
    top_idx = 0
    verts.append(Vector((0, 0, rz)))
    for iv in range(1, seg_v):
        phi = iv * pi / seg_v
        sp, cp = sin(phi), cos(phi)
        for iu in range(seg_u):
            th = iu * tau / seg_u
            verts.append(Vector((rx * sp * cos(th), ry * sp * sin(th), rz * cp)))
    bot_idx = len(verts)
    verts.append(Vector((0, 0, -rz)))

    if rot_mat is not None:
        verts = [c + (rot_mat @ v) for v in verts]
    else:
        verts = [c + v for v in verts]

    for iu in range(seg_u):
        iu2 = (iu + 1) % seg_u
        faces.append((top_idx, 1 + iu, 1 + iu2))
    for iv in range(seg_v - 2):
        r0 = 1 + iv * seg_u
        r1 = 1 + (iv + 1) * seg_u
        for iu in range(seg_u):
            iu2 = (iu + 1) % seg_u
            faces.append((r0 + iu, r1 + iu, r1 + iu2, r0 + iu2))
    last_r = 1 + (seg_v - 2) * seg_u
    for iu in range(seg_u):
        iu2 = (iu + 1) % seg_u
        faces.append((last_r + iu, bot_idx, last_r + iu2))

    return verts, faces


def make_puffy_star_3d(
    points=4,
    outer_r=0.1,
    inner_r=0.032,
    v_stretch=1.25,
    thickness=0.035,
    sub_per_arm=2,
    center=Vector((0, 0, 0)),
    tangent_x=Vector((1, 0, 0)),
    tangent_y=Vector((0, 0, 1)),
    normal_z=Vector((0, -1, 0)),
    symmetric_z=False,
    concavity=0.82,
):
    """Build a watertight puffy 3D star with smooth, plush concave celestial rays."""
    tx = tangent_x.normalized()
    ty = tangent_y.normalized()
    nz = normal_z.normalized()
    c = Vector(center)

    rim_2d = []
    n_arc = max(2, sub_per_arm * 2)
    for k in range(points):
        a0 = pi / 2.0 + k * tau / points
        a1 = pi / 2.0 + (k + 1) * tau / points
        am = 0.5 * (a0 + a1)
        p0 = (outer_r * cos(a0), outer_r * sin(a0) * v_stretch)
        p2 = (outer_r * cos(a1), outer_r * sin(a1) * v_stretch)
        p1 = (inner_r * concavity * cos(am), inner_r * concavity * sin(am) * v_stretch)
        for s in range(n_arc):
            t = s / n_arc
            omt = 1.0 - t
            x = omt * omt * p0[0] + 2.0 * omt * t * p1[0] + t * t * p2[0]
            y = omt * omt * p0[1] + 2.0 * omt * t * p1[1] + t * t * p2[1]
            rim_2d.append((x, y))

    n = len(rim_2d)
    verts = []
    faces = []

    back_scale = 1.0 if symmetric_z else 0.65
    front_c = 0
    back_c = 1
    verts.append(c + nz * thickness)
    verts.append(c - nz * (thickness * back_scale))

    mid_f_start = len(verts)
    for x, y in rim_2d:
        verts.append(c + tx * (x * 0.58) + ty * (y * 0.58) + nz * (thickness * 0.68))
    rim_start = len(verts)
    for x, y in rim_2d:
        verts.append(c + tx * x + ty * y + nz * (0.0 if symmetric_z else thickness * 0.05))
    mid_b_start = len(verts)
    for x, y in rim_2d:
        verts.append(c + tx * (x * 0.58) + ty * (y * 0.58) - nz * (thickness * 0.68 * back_scale))

    for i in range(n):
        j = (i + 1) % n
        faces.append((front_c, mid_f_start + i, mid_f_start + j))
        faces.append((mid_f_start + i, rim_start + i, rim_start + j, mid_f_start + j))
        faces.append((rim_start + i, mid_b_start + i, mid_b_start + j, rim_start + j))
        faces.append((mid_b_start + i, back_c, mid_b_start + j))

    return verts, faces


def make_eight_point_star_on_surface(
    surface_fn, normal_fn, u0, v0, major_v=0.28, major_u=0.19, minor_r=0.12, proud=0.015, thickness=0.028
):
    """Build a prominent 8-point celestial star hugging the body surface."""
    n0 = normal_fn(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0)
    if tx.length < 1e-5:
        tx = Vector((1, 0, 0))
    tx.normalize()
    ty = n0.cross(tx).normalized()

    rim_2d = []
    for k in range(16):
        ang = k * tau / 16.0
        if k % 4 == 0:
            r = major_v if (k % 8 == 0) else major_u
        elif k % 2 == 0:
            r = minor_r
        else:
            r = minor_r * 0.42
        rim_2d.append((r * sin(ang), r * cos(ang)))

    du_vec = (surface_fn(u0 + 0.01, v0) - surface_fn(u0 - 0.01, v0)) / 0.02
    dv_vec = (surface_fn(u0, v0 + 0.01) - surface_fn(u0, v0 - 0.01)) / 0.02
    du_scale = max(du_vec.length, 0.1)
    dv_scale = max(dv_vec.length, 0.1)
    u_dir = du_vec.normalized()
    v_dir = dv_vec.normalized()

    def project_pt(dx, dy, lift):
        vec = tx * dx + ty * dy
        u_p = u0 + vec.dot(u_dir) / du_scale
        v_p = clamp(v0 + vec.dot(v_dir) / dv_scale, 0.05, pi - 0.05)
        return surface_fn(u_p, v_p) + normal_fn(u_p, v_p) * lift

    n = len(rim_2d)
    verts = []
    faces = []
    front_c = 0
    back_c = 1
    verts.append(project_pt(0.0, 0.0, proud + thickness))
    verts.append(project_pt(0.0, 0.0, proud - 0.005))

    mid_f = len(verts)
    for x, y in rim_2d:
        verts.append(project_pt(x * 0.52, y * 0.52, proud + thickness * 0.62))
    rim = len(verts)
    for x, y in rim_2d:
        verts.append(project_pt(x, y, proud + 0.004))
    mid_b = len(verts)
    for x, y in rim_2d:
        verts.append(project_pt(x * 0.52, y * 0.52, proud - 0.004))

    for i in range(n):
        j = (i + 1) % n
        faces.append((front_c, mid_f + i, mid_f + j))
        faces.append((mid_f + i, rim + i, rim + j, mid_f + j))
        faces.append((rim + i, mid_b + i, mid_b + j, rim + j))
        faces.append((mid_b + i, back_c, mid_b + j))

    return verts, faces


def make_crescent_on_surface(
    surface_fn,
    normal_fn,
    u0,
    v0,
    radius=0.17,
    thickness_max=0.064,
    arc_span=4.35,
    rot_angle=0.45,
    proud=0.016,
    depth=0.024,
    segments=24,
):
    """Build a sleek, sculpted 3D crescent moon hugging the body surface."""
    n0 = normal_fn(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0)
    if tx.length < 1e-5:
        tx = Vector((1, 0, 0))
    tx.normalize()
    ty = n0.cross(tx).normalized()

    du_vec = (surface_fn(u0 + 0.01, v0) - surface_fn(u0 - 0.01, v0)) / 0.02
    dv_vec = (surface_fn(u0, v0 + 0.01) - surface_fn(u0, v0 - 0.01)) / 0.02
    du_scale = max(du_vec.length, 0.1)
    dv_scale = max(dv_vec.length, 0.1)
    u_dir = du_vec.normalized()
    v_dir = dv_vec.normalized()

    def proj(dx, dy, lift):
        rx = dx * cos(rot_angle) - dy * sin(rot_angle)
        ry = dx * sin(rot_angle) + dy * cos(rot_angle)
        vec = tx * rx + ty * ry
        u_p = u0 + vec.dot(u_dir) / du_scale
        v_p = clamp(v0 + vec.dot(v_dir) / dv_scale, 0.05, pi - 0.05)
        return surface_fn(u_p, v_p) + normal_fn(u_p, v_p) * lift

    verts = []
    faces = []
    tip0 = 0
    tip1 = 1
    a_start = -arc_span * 0.5
    a_end = +arc_span * 0.5
    verts.append(proj(radius * cos(a_start), radius * sin(a_start), proud + 0.004))
    verts.append(proj(radius * cos(a_end), radius * sin(a_end), proud + 0.004))

    rings = []
    for i in range(1, segments):
        t = i / segments
        ang = a_start + arc_span * t
        s = sin(pi * t)
        w = thickness_max * (s ** 0.72)
        d = depth * (s ** 0.60)
        r_mid = radius
        r_out = r_mid + w * 0.52
        r_in = r_mid - w * 0.48
        ca, sa = cos(ang), sin(ang)
        ring_idx = len(verts)
        verts.append(proj(r_out * ca, r_out * sa, proud + 0.004))
        verts.append(proj(r_mid * ca, r_mid * sa, proud + d))
        verts.append(proj(r_in * ca, r_in * sa, proud + 0.004))
        verts.append(proj(r_mid * ca, r_mid * sa, proud - 0.004))
        rings.append(ring_idx)

    for i in range(len(rings) - 1):
        a = rings[i]
        b = rings[i + 1]
        for k in range(4):
            k2 = (k + 1) % 4
            faces.append((a + k, b + k, b + k2, a + k2))
    first = rings[0]
    last = rings[-1]
    for k in range(4):
        k2 = (k + 1) % 4
        faces.append((tip0, first + k2, first + k))
        faces.append((tip1, last + k, last + k2))

    return verts, faces


def make_surface_tube(surface_fn, normal_fn, uv_pts, radius=0.0205, proud=0.015, sides=5, samples_per_seg=2):
    """Build a smooth bold tube (>= 0.04 studs thick) following (u, v) points along the body surface."""
    pts3d = []
    for i in range(len(uv_pts) - 1):
        u0, v0 = uv_pts[i]
        u1, v1 = uv_pts[i + 1]
        for s in range(samples_per_seg):
            t = s / samples_per_seg
            u = u0 + (u1 - u0) * t
            v = v0 + (v1 - v0) * t
            pts3d.append(surface_fn(u, v) + normal_fn(u, v) * proud)
    u_last, v_last = uv_pts[-1]
    pts3d.append(surface_fn(u_last, v_last) + normal_fn(u_last, v_last) * proud)
    return make_tube_along_points(pts3d, radius, sides=sides, closed=False, cap_ends=True)


def make_small_star_on_surface(
    surface_fn, normal_fn, u0, v0, size=0.15, v_stretch=1.20, proud=0.015, thickness=0.020, rot=0.0
):
    """Build a crisp puffy 4-point star sitting proud on the body surface."""
    p0 = surface_fn(u0, v0)
    n0 = normal_fn(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0)
    if tx.length < 1e-5:
        tx = Vector((1, 0, 0))
    tx.normalize()
    ty = n0.cross(tx).normalized()
    if abs(rot) > 1e-5:
        cr, sr = cos(rot), sin(rot)
        tx, ty = (tx * cr - ty * sr).normalized(), (tx * sr + ty * cr).normalized()
    outer_r = size * 0.5
    inner_r = outer_r * 0.34
    return make_puffy_star_3d(
        points=4,
        outer_r=outer_r,
        inner_r=inner_r,
        v_stretch=v_stretch,
        thickness=thickness,
        sub_per_arm=1,
        center=p0 + n0 * proud,
        tangent_x=tx,
        tangent_y=ty,
        normal_z=n0,
        concavity=0.80,
    )


# ---------------------------------------------------------------------------
# 1. Analytical Body Surface: PLUMP PEAR (Rounded Head + Wider Soft Hip Skirt
#    + Two Distinct Tiny Rounded Feet + Soft Belly Pillow, C^inf smooth!)
# ---------------------------------------------------------------------------

FOOT_DIR_R = Vector((0.37, -0.04, -0.928)).normalized()
FOOT_DIR_L = Vector((-0.37, -0.04, -0.928)).normalized()


def body_point(u: float, v: float) -> Vector:
    """Evaluate C^inf smooth, watertight, X-mirrored PLUMP PEAR Lumi body surface.

    u in [-pi, pi]: u=0 is front (-Y), u=+pi/2 is +X (viewer's right), u=±pi is back (+Y).
    v in [0, pi]: v=0 is top of head (+Z), v=pi is bottom arch between feet (-Z).
    Target size: max width ~2.28 (<=2.30) at soft hip skirt, head clearly narrower (~1.78),
    total height ~3.28 (Z -1.64..+1.64), two distinct tiny rounded feet under the skirt!
    """
    sv = sin(v)
    cv = cos(v)  # +1 top, -1 bottom
    ux = sv * sin(u)
    uy = -sv * cos(u)
    uz = cv

    # Smooth C^inf vertical mapping (NO fractional power kink at uz=0!):
    # Top of head at +1.64, soft arch between feet at -1.24 (distinct feet extend to -1.64)
    z = 0.20 + 1.44 * uz + 0.08 * (uz * (1.0 - uz * uz))

    # PLUMP PEAR silhouette (closer to reference.png!):
    # - Cute chubby rounded baby head dome around uz = +0.45 (width ~1.86)
    # - Smooth lush flare into clearly WIDER soft jelly hip-skirt at uz ~ -0.52 (width ~2.28 <= 2.30!)
    # - Gentle cushion tuck underneath so two distinct tiny rounded feet peek out cleanly!
    head_round = 0.90 + 0.055 * math.exp(-((uz - 0.48) / 0.36) ** 2)
    pear_flare = 0.22 * smoothstep(0.40, -0.48, uz)
    hip_skirt = 0.165 * math.exp(-((uz + 0.54) / 0.25) ** 2)
    bottom_tuck = 0.125 * smoothstep(-0.60, -0.98, uz)

    rx = head_round + pear_flare + hip_skirt - bottom_tuck
    ry = (head_round * 0.93) + (pear_flare * 0.89) + (hip_skirt * 0.85) - (bottom_tuck * 0.90)

    x = rx * ux
    y = ry * uy

    # Soft pillowy belly patch gentle convex contour on lower front (-Y, around uz = -0.36)
    belly_du = u / 0.55
    belly_dz = (uz + 0.36) / 0.32
    belly_r2 = belly_du * belly_du + belly_dz * belly_dz
    if belly_r2 < 2.5:
        y -= 0.062 * math.exp(-belly_r2 * 1.45)

    # Two DISTINCT tiny rounded stubby feet tucked cleanly under the wider hip skirt!
    dvec = Vector((ux, uy, uz))
    for fdir in (FOOT_DIR_R, FOOT_DIR_L):
        dot = clamp(dvec.dot(fdir), -1.0, 1.0)
        ang = math.acos(dot)
        foot_ang = 0.39  # plump, smoothly rounded distinct little bunny paws!
        if ang < foot_ang:
            r = ang / foot_ang
            r2 = r * r
            om = 1.0 - r2
            plateau = (om * om) * (1.0 + 1.80 * r2)
            foot_h = 0.41 * plateau
            x += fdir.x * foot_h * 0.16
            y += fdir.y * foot_h * 0.30
            z += fdir.z * foot_h * 1.04

    return Vector((x, y, z))


def body_normal(u: float, v: float) -> Vector:
    eps = 1e-3
    v_lo = max(1e-4, v - eps)
    v_hi = min(pi - 1e-4, v + eps)
    du = body_point(u + eps, v) - body_point(u - eps, v)
    dv = body_point(u, v_hi) - body_point(u, v_lo)
    n = dv.cross(du)
    if n.length < 1e-8:
        return Vector((0, 0, 1 if v < pi * 0.5 else -1))
    return n.normalized()


def body_uv_from_angles(u: float, v: float) -> tuple[float, float]:
    """Map body (u, v) to UV [0, 1]^2 seamlessly (front u=0 at U=0.5, exact 0.0/1.0 at back seam)."""
    u_norm = u / pi  # -1..+1
    u_warped = 0.5 + 0.5 * (0.82 * u_norm + 0.18 * sin(u_norm * pi * 0.5))
    v_uv = 1.0 - (v / pi)
    return (clamp(u_warped, 0.0, 1.0), clamp(v_uv, 0.0, 1.0))


def build_lumi_body():
    """1. LumiBody (skin, UVs required, <3500 tris, mirrored, watertight, plump pear)."""
    n_lon = 44  # 44x32 = 2,728 tris (<3500), even for exact X mirror symmetry
    n_lat = 32
    verts = []
    faces = []

    top_idx = 0
    verts.append(body_point(0.0, 0.0))

    for iv in range(1, n_lat):
        v = iv * pi / n_lat
        for iu in range(n_lon):
            u = -pi + iu * tau / n_lon
            verts.append(body_point(u, v))

    bot_idx = len(verts)
    verts.append(body_point(0.0, pi))

    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((top_idx, 1 + iu2, 1 + iu))
    for iv in range(n_lat - 2):
        r0 = 1 + iv * n_lon
        r1 = 1 + (iv + 1) * n_lon
        for iu in range(n_lon):
            iu2 = (iu + 1) % n_lon
            faces.append((r0 + iu, r0 + iu2, r1 + iu2, r1 + iu))
    last_r = 1 + (n_lat - 2) * n_lon
    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((last_r + iu, last_r + iu2, bot_idx))

    ob = make_mesh_object("LumiBody", verts, faces, uvs=None, smooth_all=True)

    # Seam-aware per-loop UVs with EXACT 0.0 and 1.0 at the back seam (zero texture gap!)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    uv_layer = bm.loops.layers.uv.new("UVMap")

    def vert_angle(v_idx):
        if v_idx == top_idx:
            return (0.0, 0.0, True)
        if v_idx == bot_idx:
            return (0.0, pi, True)
        rel = v_idx - 1
        iv = rel // n_lon + 1
        iu = rel % n_lon
        u = -pi + iu * tau / n_lon
        v = iv * pi / n_lat
        return (u, v, False)

    for f in bm.faces:
        angles = [vert_angle(l.vert.index) for l in f.loops]
        non_pole_us = [a[0] for a in angles if not a[2]]
        crosses_seam = (min(non_pole_us) < -2.5 and max(non_pole_us) > 2.0) if non_pole_us else False
        mean_u = sum(
            (a[0] + tau if (crosses_seam and a[0] < 0) else a[0]) for a in angles if not a[2]
        ) / max(1, len(non_pole_us))
        for loop, (u, v, is_pole) in zip(f.loops, angles):
            if is_pole:
                u_eff = mean_u
            elif crosses_seam and u < 0:
                u_eff = u + tau  # exact +pi
            else:
                u_eff = u
            if u_eff > pi:
                u_eff = pi
            loop[uv_layer].uv = body_uv_from_angles(u_eff, v)

    bm.to_mesh(ob.data)
    bm.free()
    return ob


# ---------------------------------------------------------------------------
# 2. LumiBodyInlay: Fewer, Cleaner, Bolder Constellations (0.04+ stud lines)
#    + Upper-Back Constellation & Small Crescent (clear of front eyes!)
# ---------------------------------------------------------------------------

CONSTELLATIONS_UV = []


def build_lumi_body_inlay():
    """2. LumiBodyInlay (ivory, <3000 tris, 1% proud, origin (0,0,0))."""
    CONSTELLATIONS_UV.clear()
    verts, faces = [], []
    line_r = 0.0205  # 0.041 studs diameter (>= 0.04 studs bold readability!)

    # A. Iconic large 8-point star on the forehead (clean open spacing below hanging brow tiara!)
    u_fh, v_fh = 0.0, 0.93
    v8, f8 = make_eight_point_star_on_surface(
        body_point, body_normal, u_fh, v_fh,
        major_v=0.28, major_u=0.19, minor_r=0.115, proud=0.015, thickness=0.026,
    )
    append_component(verts, faces, v8, f8)
    CONSTELLATIONS_UV.append(("star8", [(u_fh, v_fh)]))

    # B. Two clean, open upper-temple wing constellations (3 stars each, spacious framing around forehead star!)
    brow_left = [(-0.38, 0.90), (-0.64, 1.00), (-0.88, 0.89)]
    brow_right = [(0.38, 0.90), (0.64, 0.99), (0.88, 0.88)]
    for chain, sizes in ((brow_left, (0.145, 0.160, 0.145)), (brow_right, (0.145, 0.160, 0.145))):
        vt, ft = make_surface_tube(body_point, body_normal, chain, radius=line_r, proud=0.013, sides=5, samples_per_seg=2)
        append_component(verts, faces, vt, ft)
        for (uu, vv), sz in zip(chain, sizes):
            vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.014, thickness=0.018)
            append_component(verts, faces, vs, fs)
        CONSTELLATIONS_UV.append(("chain", chain))

    # C. Belly patch: crisp crescent moon (spaced cleanly right of inner heart) + clean bold 4-star Dipper + lower moon cradle
    vc, fc = make_crescent_on_surface(
        body_point, body_normal, 0.24, 1.88,
        radius=0.148, thickness_max=0.060, arc_span=4.30, rot_angle=2.45,
        proud=0.015, depth=0.022, segments=24,
    )
    append_component(verts, faces, vc, fc)
    vs, fs = make_small_star_on_surface(body_point, body_normal, 0.30, 1.87, size=0.130, proud=0.015, thickness=0.018)
    append_component(verts, faces, vs, fs)

    vc2, fc2 = make_crescent_on_surface(
        body_point, body_normal, 0.06, 2.04,
        radius=0.41, thickness_max=0.048, arc_span=2.30, rot_angle=-0.62,
        proud=0.014, depth=0.019, segments=24,
    )
    append_component(verts, faces, vc2, fc2)

    belly_chain = [
        (-0.36, 1.98),
        (-0.20, 2.16),
        (0.00, 2.09),
        (0.18, 2.04),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, belly_chain, radius=line_r, proud=0.014, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(belly_chain):
        sz = 0.175 if idx == 0 else 0.150
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.015, thickness=0.020)
        append_component(verts, faces, vs, fs)
    CONSTELLATIONS_UV.append(("belly", belly_chain))

    # D. Left Flank: ONE clean bold 4-star constellation on the lower-mid pear skirt (clear of face/cheeks!)
    flank_left = [
        (-1.38, 1.72),
        (-1.58, 1.94),
        (-1.36, 2.14),
        (-1.62, 2.28),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, flank_left, radius=line_r, proud=0.012, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(flank_left):
        sz = 0.175 if idx == 1 else 0.145
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.012, thickness=0.014)
        append_component(verts, faces, vs, fs)
    CONSTELLATIONS_UV.append(("chain", flank_left))

    # E. Right Flank: ONE clean bold 4-star asymmetric constellation on the lower-mid pear skirt
    flank_right = [
        (1.40, 1.68),
        (1.60, 1.92),
        (1.38, 2.12),
        (1.58, 2.28),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, flank_right, radius=line_r, proud=0.012, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(flank_right):
        sz = 0.175 if idx == 2 else 0.145
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.012, thickness=0.014)
        append_component(verts, faces, vs, fs)
    CONSTELLATIONS_UV.append(("chain", flank_right))

    # F. UPPER BACK signature design (FIX1 #9): ONE clear constellation + ONE crisp small crescent
    # Placed high in the upper back (v ~ 0.80..1.14, Z ~ +0.70..+1.25) — completely ABOVE the eye line!
    vc_back, fc_back = make_crescent_on_surface(
        body_point, body_normal, pi + 0.28, 0.94,
        radius=0.155, thickness_max=0.060, arc_span=4.35, rot_angle=0.55,
        proud=0.014, depth=0.020, segments=24,
    )
    append_component(verts, faces, vc_back, fc_back)

    back_chain = [
        (2.42, 1.04),
        (2.74, 0.88),
        (pi - 0.06, 1.10),
        (tau - 2.74, 1.18),
        (tau - 2.40, 0.98),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, back_chain, radius=line_r, proud=0.013, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(back_chain):
        sz = 0.185 if idx == 2 else 0.150
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.014, thickness=0.018)
        append_component(verts, faces, vs, fs)
    CONSTELLATIONS_UV.append(("chain", back_chain))

    # G. A few crisp accent 4-point sparkle stars around the hips & lower back
    extras = [
        (-0.62, 1.88, 0.155, 0.12),
        (0.64, 1.84, 0.150, -0.15),
        (-0.44, 2.38, 0.145, 0.0),
        (0.45, 2.36, 0.145, 0.0),
        (pi, 1.96, 0.175, 0.0),
    ]
    for uu, vv, sz, rot in extras:
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.013, thickness=0.016, rot=rot)
        append_component(verts, faces, vs, fs)
        CONSTELLATIONS_UV.append(("star", [(uu, vv)]))

    return make_mesh_object("LumiBodyInlay", verts, faces, smooth_all=True)


def build_lumi_body_inlay2():
    """FIX3 #3: Cleaner LumiBodyInlay2 (<3000 tris, 1% proud, origin (0,0,0)).

    - Forehead & brow: ONLY the 8-point star, 25% larger, centred, nothing else within 0.3+ studs.
    - Belly crescent, companion star, lower moon cradle & 4-star Dipper kept intact.
    - One constellation on each flank + upper-back constellation with its crescent, lines 0.045 studs thick.
    - Nothing on the cheeks or around the eyes and mouth.
    """
    verts, faces = [], []
    belly_r = 0.0205   # kept exact from LumiBodyInlay
    bold_r = 0.0225    # exact 0.045 studs thick for flank & upper-back constellations!

    # A. ONLY the iconic 8-point star on the forehead — 25% larger than LumiBodyInlay!
    # (Previous: major_v=0.28, major_u=0.19, minor_r=0.115 -> +25%: 0.35, 0.2375, 0.144)
    u_fh, v_fh = 0.0, 0.94
    v8, f8 = make_eight_point_star_on_surface(
        body_point, body_normal, u_fh, v_fh,
        major_v=0.35, major_u=0.2375, minor_r=0.144, proud=0.015, thickness=0.028,
    )
    append_component(verts, faces, v8, f8)

    # (NO brow_left, NO brow_right, NO temple/forehead/cheek stars or lines!)

    # B. Belly patch: kept exact from LumiBodyInlay!
    vc, fc = make_crescent_on_surface(
        body_point, body_normal, 0.24, 1.88,
        radius=0.148, thickness_max=0.060, arc_span=4.30, rot_angle=2.45,
        proud=0.015, depth=0.022, segments=24,
    )
    append_component(verts, faces, vc, fc)
    vs, fs = make_small_star_on_surface(body_point, body_normal, 0.30, 1.87, size=0.130, proud=0.015, thickness=0.018)
    append_component(verts, faces, vs, fs)

    vc2, fc2 = make_crescent_on_surface(
        body_point, body_normal, 0.06, 2.04,
        radius=0.41, thickness_max=0.048, arc_span=2.30, rot_angle=-0.62,
        proud=0.014, depth=0.019, segments=24,
    )
    append_component(verts, faces, vc2, fc2)

    belly_chain = [
        (-0.36, 1.98),
        (-0.20, 2.16),
        (0.00, 2.09),
        (0.18, 2.04),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, belly_chain, radius=belly_r, proud=0.014, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(belly_chain):
        sz = 0.175 if idx == 0 else 0.150
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.015, thickness=0.020)
        append_component(verts, faces, vs, fs)

    # C. Left Flank: one clean constellation, lines 0.045 studs thick, real star at every node
    flank_left = [
        (-1.38, 1.72),
        (-1.58, 1.94),
        (-1.36, 2.14),
        (-1.62, 2.28),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, flank_left, radius=bold_r, proud=0.013, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(flank_left):
        sz = 0.180 if idx == 1 else 0.150
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.013, thickness=0.016)
        append_component(verts, faces, vs, fs)

    # D. Right Flank: one clean asymmetric constellation, lines 0.045 studs thick, real star at every node
    flank_right = [
        (1.40, 1.68),
        (1.60, 1.92),
        (1.38, 2.12),
        (1.58, 2.28),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, flank_right, radius=bold_r, proud=0.013, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(flank_right):
        sz = 0.180 if idx == 2 else 0.150
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.013, thickness=0.016)
        append_component(verts, faces, vs, fs)

    # E. Upper Back: one clear constellation + its small crescent, lines 0.045 studs thick
    vc_back, fc_back = make_crescent_on_surface(
        body_point, body_normal, pi + 0.28, 0.96,
        radius=0.160, thickness_max=0.062, arc_span=4.35, rot_angle=0.55,
        proud=0.015, depth=0.022, segments=24,
    )
    append_component(verts, faces, vc_back, fc_back)

    back_chain = [
        (2.42, 1.06),
        (2.74, 0.90),
        (pi - 0.06, 1.12),
        (tau - 2.74, 1.20),
        (tau - 2.40, 1.00),
    ]
    vt, ft = make_surface_tube(body_point, body_normal, back_chain, radius=bold_r, proud=0.014, sides=5, samples_per_seg=2)
    append_component(verts, faces, vt, ft)
    for idx, (uu, vv) in enumerate(back_chain):
        sz = 0.190 if idx == 2 else 0.155
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, proud=0.015, thickness=0.020)
        append_component(verts, faces, vs, fs)

    return make_mesh_object("LumiBodyInlay2", verts, faces, smooth_all=True)


def make_crisp_star4_on_surface(
    surface_fn, normal_fn, u0, v0, size=0.10, v_stretch=1.18, proud=0.017, thickness=0.014, rot=0.0
):
    """Compact 16-triangle crisp 4-point star hugging the body surface (exact sharp 4-point silhouette!)."""
    p0 = surface_fn(u0, v0)
    n0 = normal_fn(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0)
    if tx.length < 1e-5:
        tx = Vector((1, 0, 0))
    tx.normalize()
    ty = n0.cross(tx).normalized()
    if abs(rot) > 1e-5:
        cr, sr = cos(rot), sin(rot)
        tx, ty = (tx * cr - ty * sr).normalized(), (tx * sr + ty * cr).normalized()

    outer_r = size * 0.5
    inner_r = outer_r * 0.38
    c = p0 + n0 * proud

    verts = [c + n0 * thickness, c - n0 * 0.004]  # 0: front apex, 1: back apex
    for k in range(8):
        ang = k * tau / 8.0
        r = outer_r if (k % 2 == 0) else inner_r
        rx = r * sin(ang)
        ry = r * cos(ang) * (v_stretch if (k % 4 == 0) else 1.0)
        verts.append(c + tx * rx + ty * ry + n0 * 0.003)

    faces = []
    for k in range(8):
        k2 = (k + 1) % 8
        faces.append((0, 2 + k, 2 + k2))
        faces.append((2 + k, 1, 2 + k2))
    return verts, faces


def make_crisp_round_star_on_surface(
    surface_fn, normal_fn, u0, v0, size=0.088, proud=0.017, thickness=0.017
):
    """Compact 16-triangle crisp round star-dot hugging the body surface."""
    p0 = surface_fn(u0, v0)
    n0 = normal_fn(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0)
    if tx.length < 1e-5:
        tx = Vector((1, 0, 0))
    tx.normalize()
    ty = n0.cross(tx).normalized()

    rad = size * 0.5
    c = p0 + n0 * proud
    verts = [c + n0 * thickness, c - n0 * 0.004]
    n_seg = 8
    for k in range(n_seg):
        ang = k * tau / n_seg
        verts.append(c + tx * (rad * cos(ang)) + ty * (rad * sin(ang)) + n0 * 0.003)

    faces = []
    for k in range(n_seg):
        k2 = (k + 1) % n_seg
        faces.append((0, 2 + k, 2 + k2))
        faces.append((2 + k, 1, 2 + k2))
    return verts, faces


def build_lumi_body_inlay3():
    """FIX7: Rich, crisp celestial constellation web LumiBodyInlay3 (<3400 tris, ~1% proud, origin (0,0,0)).

    - Keeps exact: large 8-point forehead star (0.3+ clear zone around it), belly crescent + companion star
      + lower moon cradle + belly constellation, upper-back constellation + crescent, and a 100% clear face zone
      (eyes + 0.12 around rims, cheeks, mouth).
    - Adds: left & right chest constellations (6 stars each, between face and arms), long skirt wrap-around
      constellation (9 stars), left & right flank constellations (5 stars each, clear of arm attachments),
      lower-back constellation (6 stars), and 26 separate 4-point stars of three sizes (more low on body).
    - Lines 0.04 studs thick, every node a real 4-point or round star (0.07..0.12 across), open graceful figures.
    """
    verts, faces = [], []
    line_r = 0.020   # exact 0.04 studs diameter!
    proud = 0.017    # ~1% proud of LumiBody

    # Forbidden-zone verification anchors (3D checks so nothing invades face, forehead clear zone, or arms!)
    arm_r_pos = Vector((0.9516, -0.1838, 0.0143))
    arm_l_pos = Vector((-0.9516, -0.1838, 0.0143))
    fh_pos = body_point(0.0, 0.94)
    eye_r_pos = body_point(+0.355, 1.30)
    eye_l_pos = body_point(-0.355, 1.30)
    cheek_r_pos = body_point(+0.68, 1.51)
    cheek_l_pos = body_point(-0.68, 1.51)
    mouth_pos = body_point(0.0, 1.475)

    def check_node_clearance(u, v, label):
        p = body_point(u, v)
        if (p - arm_r_pos).length < 0.30 or (p - arm_l_pos).length < 0.30:
            print(f"[INLAY3 WARN] {label} ({u:.2f},{v:.2f}) close to arm: min={min((p-arm_r_pos).length,(p-arm_l_pos).length):.3f}")
        if (p - fh_pos).length < 0.56:
            print(f"[INLAY3 WARN] {label} ({u:.2f},{v:.2f}) close to forehead star: {(p-fh_pos).length:.3f}")
        if (p - eye_r_pos).length < 0.42 or (p - eye_l_pos).length < 0.42:
            print(f"[INLAY3 WARN] {label} ({u:.2f},{v:.2f}) close to eye: min={min((p-eye_r_pos).length,(p-eye_l_pos).length):.3f}")
        if (p - cheek_r_pos).length < 0.22 or (p - cheek_l_pos).length < 0.22:
            print(f"[INLAY3 WARN] {label} ({u:.2f},{v:.2f}) close to cheek: min={min((p-cheek_r_pos).length,(p-cheek_l_pos).length):.3f}")
        if (p - mouth_pos).length < 0.22:
            print(f"[INLAY3 WARN] {label} ({u:.2f},{v:.2f}) close to mouth: {(p-mouth_pos).length:.3f}")

    def add_constellation(chains, nodes_spec, label, check_clear=True):
        """chains: list of [(u,v), ...]; nodes_spec: list of (u, v, kind '4'|'o', size, rot)."""
        for ch in chains:
            vt, ft = make_surface_tube(
                body_point, body_normal, ch,
                radius=line_r, proud=proud - 0.001, sides=5, samples_per_seg=2,
            )
            append_component(verts, faces, vt, ft)
        for uu, vv, kind, sz, rot in nodes_spec:
            if check_clear:
                check_node_clearance(uu, vv, label)
            if kind == "4":
                vs, fs = make_crisp_star4_on_surface(
                    body_point, body_normal, uu, vv,
                    size=sz, v_stretch=1.16, proud=proud + 0.002, thickness=0.018, rot=rot,
                )
            else:
                vs, fs = make_crisp_round_star_on_surface(
                    body_point, body_normal, uu, vv,
                    size=sz, proud=proud + 0.002, thickness=0.017,
                )
            append_component(verts, faces, vs, fs)

    # A. KEPT EXACT: Single large 8-point forehead star (clear zone >= 0.3 studs around it!)
    v8, f8 = make_eight_point_star_on_surface(
        body_point, body_normal, 0.0, 0.94,
        major_v=0.35, major_u=0.2375, minor_r=0.144, proud=0.016, thickness=0.028,
    )
    append_component(verts, faces, v8, f8)

    # B. KEPT EXACT: Belly crescent + companion star + lower moon cradle + belly constellation
    vc, fc = make_crescent_on_surface(
        body_point, body_normal, 0.24, 1.88,
        radius=0.148, thickness_max=0.060, arc_span=4.30, rot_angle=2.45,
        proud=0.017, depth=0.022, segments=22,
    )
    append_component(verts, faces, vc, fc)
    vs, fs = make_crisp_star4_on_surface(body_point, body_normal, 0.30, 1.87, size=0.120, proud=0.018, thickness=0.016)
    append_component(verts, faces, vs, fs)

    vc2, fc2 = make_crescent_on_surface(
        body_point, body_normal, 0.06, 2.04,
        radius=0.41, thickness_max=0.048, arc_span=2.30, rot_angle=-0.62,
        proud=0.016, depth=0.019, segments=22,
    )
    append_component(verts, faces, vc2, fc2)

    belly_chain = [(-0.36, 1.98), (-0.20, 2.16), (0.00, 2.09), (0.18, 2.04)]
    add_constellation(
        [belly_chain],
        [
            (-0.36, 1.98, "4", 0.120, 0.05),
            (-0.20, 2.16, "o", 0.085, 0.0),
            (0.00, 2.09, "4", 0.110, -0.08),
            (0.18, 2.04, "o", 0.085, 0.0),
        ],
        "Belly",
        check_clear=False,
    )

    # C. NEW: Left Chest Constellation (6 stars, graceful open branching sweep between face/cheek and arm — NO hairpin!)
    chest_l_upper = [(-1.00, 1.66), (-0.74, 1.78), (-0.50, 1.72)]
    chest_l_lower = [(-0.74, 1.78), (-0.90, 2.00), (-1.08, 2.14)]
    chest_l_spur = [(-0.90, 2.00), (-0.64, 2.14)]
    add_constellation(
        [chest_l_upper, chest_l_lower, chest_l_spur],
        [
            (-1.00, 1.66, "4", 0.120, 0.12),
            (-0.74, 1.78, "4", 0.120, -0.05),
            (-0.50, 1.72, "o", 0.096, 0.0),
            (-0.90, 2.00, "4", 0.118, 0.08),
            (-1.08, 2.14, "o", 0.094, 0.0),
            (-0.64, 2.14, "4", 0.116, -0.10),
        ],
        "ChestL",
    )

    # D. NEW: Right Chest Constellation (6 stars, asymmetric graceful open branch between face/cheek and right arm!)
    chest_r_upper = [(+1.00, 1.68), (+0.78, 1.84), (+0.52, 1.74)]
    chest_r_lower = [(+0.78, 1.84), (+0.92, 2.04), (+1.10, 2.14)]
    chest_r_spur = [(+0.92, 2.04), (+0.68, 2.18)]
    add_constellation(
        [chest_r_upper, chest_r_lower, chest_r_spur],
        [
            (+1.00, 1.68, "4", 0.120, -0.10),
            (+0.78, 1.84, "4", 0.120, 0.06),
            (+0.52, 1.74, "o", 0.096, 0.0),
            (+0.92, 2.04, "4", 0.118, -0.08),
            (+1.10, 2.14, "o", 0.094, 0.0),
            (+0.68, 2.18, "4", 0.116, 0.12),
        ],
        "ChestR",
    )

    # E. NEW: Long Skirt Wrap-Around Constellation (9 stars with genuine celestial bends — NOT a smooth hoop!)
    skirt_chain = [
        (-1.82, 2.24),
        (-1.38, 2.42),
        (-0.92, 2.34),
        (-0.52, 2.54),
        (-0.04, 2.58),
        (+0.44, 2.46),
        (+0.92, 2.52),
        (+1.38, 2.32),
        (+1.80, 2.26),
    ]
    add_constellation(
        [skirt_chain],
        [
            (-1.82, 2.24, "4", 0.118, 0.10),
            (-1.38, 2.42, "4", 0.114, -0.12),
            (-0.92, 2.34, "o", 0.092, 0.0),
            (-0.52, 2.54, "4", 0.120, 0.06),
            (-0.04, 2.58, "4", 0.120, 0.0),
            (+0.44, 2.46, "o", 0.092, 0.0),
            (+0.92, 2.52, "4", 0.118, 0.10),
            (+1.38, 2.32, "4", 0.114, -0.08),
            (+1.80, 2.26, "4", 0.116, -0.12),
        ],
        "Skirt",
    )

    # F. NEW: Left Flank Constellation (5 stars, cleanly behind left arm!)
    flank_l_main = [(-1.78, 1.48), (-2.04, 1.66), (-2.24, 1.92), (-1.98, 2.08)]
    flank_l_branch = [(-2.04, 1.66), (-2.34, 1.52)]
    add_constellation(
        [flank_l_main, flank_l_branch],
        [
            (-1.78, 1.48, "4", 0.116, 0.10),
            (-2.04, 1.66, "4", 0.120, -0.06),
            (-2.24, 1.92, "o", 0.090, 0.0),
            (-1.98, 2.08, "4", 0.114, 0.12),
            (-2.34, 1.52, "o", 0.088, 0.0),
        ],
        "FlankL",
    )

    # G. NEW: Right Flank Constellation (5 stars, cleanly behind right arm!)
    flank_r_main = [(+1.80, 1.52), (+2.06, 1.70), (+2.26, 1.96), (+1.96, 2.10)]
    flank_r_branch = [(+2.06, 1.70), (+2.34, 1.50)]
    add_constellation(
        [flank_r_main, flank_r_branch],
        [
            (+1.80, 1.52, "4", 0.116, -0.10),
            (+2.06, 1.70, "4", 0.120, 0.08),
            (+2.26, 1.96, "o", 0.090, 0.0),
            (+1.96, 2.10, "4", 0.114, -0.12),
            (+2.34, 1.50, "o", 0.088, 0.0),
        ],
        "FlankR",
    )

    # H. KEPT EXACT: Upper-Back Crescent + 5-star Constellation
    vc_back, fc_back = make_crescent_on_surface(
        body_point, body_normal, pi + 0.28, 0.96,
        radius=0.160, thickness_max=0.062, arc_span=4.35, rot_angle=0.55,
        proud=0.017, depth=0.022, segments=22,
    )
    append_component(verts, faces, vc_back, fc_back)

    back_upper = [
        (2.42, 1.06),
        (2.74, 0.90),
        (pi - 0.06, 1.12),
        (tau - 2.74, 1.20),
        (tau - 2.40, 1.00),
    ]
    add_constellation(
        [back_upper],
        [
            (2.42, 1.06, "4", 0.116, 0.08),
            (2.74, 0.90, "o", 0.092, 0.0),
            (pi - 0.06, 1.12, "4", 0.120, 0.0),
            (tau - 2.74, 1.20, "o", 0.092, 0.0),
            (tau - 2.40, 1.00, "4", 0.116, -0.10),
        ],
        "BackUpper",
        check_clear=False,
    )

    # I. NEW: Lower-Back Constellation (6 stars, graceful open arch + upward branch across lower back)
    back_lower_main = [(2.44, 2.02), (2.78, 1.88), (3.14, 1.96), (3.50, 2.12), (3.80, 1.98)]
    back_lower_branch = [(3.14, 1.96), (3.32, 1.58)]
    add_constellation(
        [back_lower_main, back_lower_branch],
        [
            (2.44, 2.02, "4", 0.116, 0.12),
            (2.78, 1.88, "o", 0.090, 0.0),
            (3.14, 1.96, "4", 0.120, -0.05),
            (3.50, 2.12, "o", 0.090, 0.0),
            (3.80, 1.98, "4", 0.116, 0.10),
            (3.32, 1.58, "4", 0.112, 0.15),
        ],
        "BackLower",
    )

    # J. NEW: 26 Small Separate 4-Point Stars of Three Sizes (0.080 / 0.104 / 0.124) Scattered in Gaps
    #    (More of them low on the body & skirt, strictly clear of face, forehead clear zone, and arms!)
    S, M, L = 0.080, 0.104, 0.124
    scattered_stars = [
        # Lower front, skirt hem & above feet (9 stars)
        (-0.32, 2.68, S, 0.12),
        (+0.12, 2.70, M, 0.0),
        (+0.58, 2.64, S, -0.14),
        (-0.80, 2.58, M, 0.08),
        (-0.46, 2.28, L, -0.08),
        (+0.54, 2.26, M, 0.10),
        (-1.26, 2.56, S, 0.18),
        (+1.26, 2.56, M, -0.15),
        (-0.18, 2.38, S, 0.05),
        # Lower flanks & hip skirt (6 stars)
        (-1.54, 2.14, S, -0.12),
        (+1.56, 2.12, M, 0.10),
        (-2.14, 2.34, L, 0.06),
        (+2.16, 2.34, M, -0.08),
        (-2.46, 2.48, S, 0.14),
        (+2.48, 2.46, S, -0.14),
        # Lower back & rear hem (5 stars)
        (2.84, 2.32, M, 0.10),
        (3.16, 2.44, L, 0.0),
        (3.52, 2.40, S, -0.12),
        (2.64, 2.20, S, 0.15),
        (3.72, 2.30, M, -0.08),
        # Upper sides, temples & mid-back (7 stars — strictly outside face & forehead clear zone!)
        (-1.22, 1.08, M, 0.10),
        (+1.24, 1.06, L, -0.10),
        (-1.56, 1.28, S, -0.14),
        (+1.58, 1.26, M, 0.12),
        (2.74, 1.48, M, 0.08),
        (3.00, 1.42, S, -0.10),
        (3.60, 1.46, L, -0.06),
    ]
    for idx, (uu, vv, sz, rot) in enumerate(scattered_stars):
        check_node_clearance(uu, vv, f"Star_{idx}")
        vs, fs = make_crisp_star4_on_surface(
            body_point, body_normal, uu, vv,
            size=sz, v_stretch=1.18, proud=proud + 0.002, thickness=0.017, rot=rot,
        )
        append_component(verts, faces, vs, fs)

    return make_mesh_object("LumiBodyInlay3", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 3. LumiHeart: Puffy Inner Celestial Star + Mini Tilted Ring (origin at centre)
# ---------------------------------------------------------------------------

def build_lumi_heart():
    """3. LumiHeart (ivory or gold, <1200 tris, origin at its centre)."""
    verts, faces = [], []

    star_tilt = Euler((math.radians(14), math.radians(-16), 0), "XYZ").to_matrix()
    vs, fs = make_puffy_star_3d(
        points=6,
        outer_r=0.19,
        inner_r=0.090,
        v_stretch=1.06,
        thickness=0.095,
        sub_per_arm=2,
        center=Vector((0, 0, 0)),
        tangent_x=star_tilt @ Vector((1, 0, 0)),
        tangent_y=star_tilt @ Vector((0, 0, 1)),
        normal_z=star_tilt @ Vector((0, -1, 0)),
        symmetric_z=True,
        concavity=0.80,
    )
    append_component(verts, faces, vs, fs)

    tilt = Euler((math.radians(28), math.radians(-22), 0), "XYZ").to_matrix()
    ring_pts = []
    ring_radii = []
    n_seg = 24
    for i in range(n_seg):
        a = i * tau / n_seg
        p = tilt @ Vector((0.27 * cos(a), 0.27 * sin(a), 0.0))
        ring_pts.append(p)
        ring_radii.append(0.014 + 0.008 * (sin(2 * a) ** 2))
    vt, ft = make_tube_along_points(ring_pts, ring_radii, sides=6, closed=True)
    append_component(verts, faces, vt, ft)

    for k in range(4):
        a = k * tau / 4.0 + pi / 4.0
        p = tilt @ Vector((0.27 * cos(a), 0.27 * sin(a), 0.0))
        vb, fb = make_uv_ellipsoid(p, 0.028, 0.028, 0.028, seg_u=8, seg_v=4)
        append_component(verts, faces, vb, fb)

    return make_mesh_object("LumiHeart", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 4. LumiEyes (domed + raised rim), LumiEyeShine (<300 tris), LumiEyeShade (<300 tris),
#    and 5. LumiCheeks
# ---------------------------------------------------------------------------

EYE_U = 0.44
EYE_V = 1.32  # sits nicely on the cute rounder head dome (Z ~ +0.52)
EYE_RX = 0.145
EYE_RZ = 0.198
EYE_DOME = 0.058
EYE_PROUD = 0.015


def get_eye_origin() -> Vector:
    p_r = body_point(EYE_U, EYE_V)
    p_l = body_point(-EYE_U, EYE_V)
    return (p_r + p_l) * 0.5


def make_eye_surface_projector(u0, v0, tilt_angle=0.0):
    n0 = body_normal(u0, v0)
    up = Vector((0, 0, 1))
    tx = up.cross(n0).normalized()
    ty = n0.cross(tx).normalized()
    if abs(tilt_angle) > 1e-5:
        c, s = cos(tilt_angle), sin(tilt_angle)
        tx, ty = (tx * c - ty * s).normalized(), (tx * s + ty * c).normalized()

    du_vec = (body_point(u0 + 0.01, v0) - body_point(u0 - 0.01, v0)) / 0.02
    dv_vec = (body_point(u0, v0 + 0.01) - body_point(u0, v0 - 0.01)) / 0.02
    du_scale = max(du_vec.length, 0.1)
    dv_scale = max(dv_vec.length, 0.1)
    u_dir = du_vec.normalized()
    v_dir = dv_vec.normalized()

    def proj(dx, dy, lift):
        vec = tx * dx + ty * dy
        u_p = u0 + vec.dot(u_dir) / du_scale
        v_p = clamp(v0 + vec.dot(v_dir) / dv_scale, 0.05, pi - 0.05)
        return body_point(u_p, v_p) + body_normal(u_p, v_p) * lift

    return proj


def make_domed_oval_on_surface(
    u0, v0, rx, rz, dome=0.055, proud=0.015, seg_u=24, seg_r=3, tilt_angle=0.0, raised_rim=False
):
    """Build a watertight domed oval hugging the body surface, optionally with a subtle raised rim."""
    proj = make_eye_surface_projector(u0, v0, tilt_angle)

    verts = []
    faces = []
    front_c = 0
    back_c = 1
    verts.append(proj(0.0, 0.0, proud + dome))
    verts.append(proj(0.0, 0.0, proud - 0.014))

    if raised_rim:
        # Concentric rings forming a smooth luminous dome + crisp thin raised outer rim!
        ring_specs = [
            (0.42, proud + dome * 0.92),
            (0.76, proud + dome * 0.66),
            (0.91, proud + dome * 0.78),  # raised subtle luminous rim ridge!
            (1.02, proud - 0.005),        # outer tucked rim edge
        ]
    else:
        ring_specs = []
        for ir in range(1, seg_r + 1):
            frac = ir / seg_r
            lift = proud - 0.005 if ir == seg_r else proud + dome * sqrt(max(0.0, 1.0 - frac * frac * 0.96))
            ring_specs.append((frac, lift))

    rings = []
    for frac, lift in ring_specs:
        r_start = len(verts)
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            verts.append(proj(rx * frac * cos(ang), rz * frac * sin(ang), lift))
        rings.append(r_start)

    for iu in range(seg_u):
        iu2 = (iu + 1) % seg_u
        faces.append((front_c, rings[0] + iu, rings[0] + iu2))
    for ir in range(len(rings) - 1):
        a = rings[ir]
        b = rings[ir + 1]
        for iu in range(seg_u):
            iu2 = (iu + 1) % seg_u
            faces.append((a + iu, b + iu, b + iu2, a + iu2))
    outer = rings[-1]
    for iu in range(seg_u):
        iu2 = (iu + 1) % seg_u
        faces.append((outer + iu, back_c, outer + iu2))

    return verts, faces


def build_lumi_eyes():
    """4a. LumiEyes (pale aqua-white, <1200 tris, origin at centre between eyes, domed + raised rim)."""
    origin = get_eye_origin()
    verts, faces = [], []

    for sign in (-1, 1):
        ve, fe = make_domed_oval_on_surface(
            sign * EYE_U, EYE_V,
            rx=EYE_RX, rz=EYE_RZ, dome=EYE_DOME, proud=EYE_PROUD,
            seg_u=24, tilt_angle=sign * 0.05, raised_rim=True,
        )
        append_component(verts, faces, ve, fe)

    # Small sweet bunny mouth centered between and slightly below eyes
    vm, fm = make_domed_oval_on_surface(
        0.0, EYE_V + 0.145,
        rx=0.068, rz=0.040, dome=0.028, proud=0.015,
        seg_u=20, seg_r=2,
    )
    append_component(verts, faces, vm, fm)

    verts = [v - origin for v in verts]
    return make_mesh_object("LumiEyes", verts, faces, smooth_all=True), origin


def eye_dome_lift(dx_norm: float, dy_norm: float) -> float:
    """Height of LumiEyes dome at normalized local eye coords (dx/EYE_RX, dy/EYE_RZ)."""
    r2 = clamp(dx_norm * dx_norm + dy_norm * dy_norm, 0.0, 0.98)
    return EYE_PROUD + EYE_DOME * sqrt(max(0.02, 1.0 - r2 * 0.85))


def build_lumi_eye_shade():
    """4b. LumiEyeShade (deep teal, <300 tris, origin (0,0,0), soft lower crescent inside each eye)."""
    verts, faces = [], []
    segments = 14  # 2 eyes * (12*8 + 8) = 208 tris (<300!)

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE_U, EYE_V, tilt_angle=sign * 0.05)

        def eye_pt(ex, ey, extra):
            lift = eye_dome_lift(ex / EYE_RX, ey / EYE_RZ) + extra
            return proj(ex, ey, lift)

        # Soft lower inner crescent cradling the bottom of each eye (expressive soulful gaze!)
        a_start = math.radians(-162.0)
        a_end = math.radians(-18.0)
        r_outer_f = 0.84
        r_inner_max = 0.42  # richer lower gaze shade

        c_verts = []
        c_faces = []
        tip0 = 0
        tip1 = 1
        c_verts.append(eye_pt(EYE_RX * r_outer_f * cos(a_start), EYE_RZ * r_outer_f * sin(a_start), 0.006))
        c_verts.append(eye_pt(EYE_RX * r_outer_f * cos(a_end), EYE_RZ * r_outer_f * sin(a_end), 0.006))

        rings = []
        for i in range(1, segments):
            t = i / segments
            ang = a_start + (a_end - a_start) * t
            s = sin(pi * t)
            ca, sa = cos(ang), sin(ang)
            r_out = r_outer_f
            r_in = r_outer_f - r_inner_max * (s ** 0.80)
            r_mid = 0.5 * (r_out + r_in)
            d_front = 0.012 * (s ** 0.55) + 0.005
            ring_idx = len(c_verts)
            c_verts.append(eye_pt(EYE_RX * r_out * ca, EYE_RZ * r_out * sa, 0.005))
            c_verts.append(eye_pt(EYE_RX * r_mid * ca, EYE_RZ * r_mid * sa, d_front))
            c_verts.append(eye_pt(EYE_RX * r_in * ca, EYE_RZ * r_in * sa, 0.005))
            c_verts.append(eye_pt(EYE_RX * r_mid * ca, EYE_RZ * r_mid * sa, -0.003))
            rings.append(ring_idx)

        for i in range(len(rings) - 1):
            a = rings[i]
            b = rings[i + 1]
            for k in range(4):
                k2 = (k + 1) % 4
                c_faces.append((a + k, b + k, b + k2, a + k2))
        first = rings[0]
        last = rings[-1]
        for k in range(4):
            k2 = (k + 1) % 4
            c_faces.append((tip0, first + k2, first + k))
            c_faces.append((tip1, last + k, last + k2))

        append_component(verts, faces, c_verts, c_faces)

    return make_mesh_object("LumiEyeShade", verts, faces, smooth_all=True)


def build_lumi_eye_shine():
    """4c. LumiEyeShine (ivory, <300 tris, origin (0,0,0), two glossy highlights per eye)."""
    verts, faces = [], []

    def add_shine_dot(proj, cx, cy, rx, rz, dome, seg_u=12):
        # Watertight smooth highlight pill sitting cleanly proud of the eye dome
        v_loc = []
        f_loc = []
        lift_c = eye_dome_lift(cx / EYE_RX, cy / EYE_RZ)
        v_loc.append(proj(cx, cy, lift_c + dome + 0.010))  # 0: front center
        v_loc.append(proj(cx, cy, lift_c - 0.004))         # 1: back center
        r_mid = len(v_loc)
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            px = cx + rx * 0.65 * cos(ang)
            py = cy + rz * 0.65 * sin(ang)
            v_loc.append(proj(px, py, eye_dome_lift(px / EYE_RX, py / EYE_RZ) + dome * 0.65 + 0.009))
        r_out = len(v_loc)
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            px = cx + rx * cos(ang)
            py = cy + rz * sin(ang)
            v_loc.append(proj(px, py, eye_dome_lift(px / EYE_RX, py / EYE_RZ) + 0.006))
        for iu in range(seg_u):
            iu2 = (iu + 1) % seg_u
            f_loc.append((0, r_mid + iu, r_mid + iu2))
            f_loc.append((r_mid + iu, r_out + iu, r_out + iu2, r_mid + iu2))
            f_loc.append((r_out + iu, 1, r_out + iu2))
        return v_loc, f_loc

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE_U, EYE_V, tilt_angle=sign * 0.05)
        # Primary upper highlight tucked cleanly inside the eye oval
        v1, f1 = add_shine_dot(proj, +0.036, +0.072, 0.044, 0.054, 0.014, seg_u=12)
        append_component(verts, faces, v1, f1)
        # Secondary tiny crisp pinpoint catchlight neatly inside lower-left of eye
        v2, f2 = add_shine_dot(proj, -0.040, -0.046, 0.021, 0.023, 0.012, seg_u=10)
        append_component(verts, faces, v2, f2)

    return make_mesh_object("LumiEyeShine", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# FIX5: Wide-open expressive eyes (LumiEyes2, LumiEyeShade2, LumiEyeShine2)
#       Each exported IN PLACE with origin at body centre (0, 0, 0)!
# ---------------------------------------------------------------------------

EYE2_U = 0.355        # centres ~0.62 studs apart on the pear head dome (wide-set open gaze!)
EYE2_V = 1.30         # clean open placement between forehead star and cheeks/mouth
EYE2_RX = 0.180       # ~0.36 wide each
EYE2_RZ = 0.250       # ~0.50 tall each (big, tall, wide-open ovals!)
EYE2_DOME = 0.056
EYE2_PROUD = 0.015


def get_eye2_center() -> Vector:
    p_r = body_point(EYE2_U, EYE2_V)
    p_l = body_point(-EYE2_U, EYE2_V)
    return (p_r + p_l) * 0.5


def eye2_dome_lift(dx_norm: float, dy_norm: float) -> float:
    """Exact height of LumiEyes2 smooth convex dome at normalized oval coords (dx/RX, dy/RZ)."""
    r2 = clamp(dx_norm * dx_norm + dy_norm * dy_norm, 0.0, 0.99)
    return EYE2_PROUD + EYE2_DOME * sqrt(max(0.0, 1.0 - r2 * 0.96))


def build_lumi_eyes2():
    """FIX5 #1: LumiEyes2 (<800 tris, origin at body centre (0,0,0)).

    Two big tall wide-open gently domed ovals (~0.36 wide x 0.50 tall, centres ~0.62 apart)
    following the curve of the face, plus the small sweet mouth between and below them.
    No lid, no line across.
    """
    verts, faces = [], []

    for sign in (-1, 1):
        ve, fe = make_domed_oval_on_surface(
            sign * EYE2_U, EYE2_V,
            rx=EYE2_RX, rz=EYE2_RZ, dome=EYE2_DOME, proud=EYE2_PROUD,
            seg_u=28, seg_r=3, tilt_angle=sign * 0.03, raised_rim=False,
        )
        append_component(verts, faces, ve, fe)

    # Small sweet bunny mouth tucked cutely between the lower inner curves of the open eyes
    vm, fm = make_domed_oval_on_surface(
        0.0, EYE2_V + 0.175,
        rx=0.072, rz=0.044, dome=0.030, proud=0.016,
        seg_u=20, seg_r=2,
    )
    append_component(verts, faces, vm, fm)

    return make_mesh_object("LumiEyes2", verts, faces, smooth_all=True), get_eye2_center()


def build_lumi_eye_shade2():
    """FIX5 #2: LumiEyeShade2 (<300 tris, origin at body centre (0,0,0)).

    Smooth, soft-cornered lower-third crescent/bowl hugging the bottom curve of each oval
    (uniform ~9% bright glowing rim around bottom & sides, gentle soft level top at ny = -0.47,
    zero upturned eyelid corners, zero bulging pupil shape, strictly inside lower third & outline),
    0.5% proud of the eye surface. Nothing above eye middle.
    """
    verts, faces = [], []
    seg_loop = 28  # 2 eyes * (28 + 56 + 28) = 224 tris (<300!)

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE2_U, EYE2_V, tilt_angle=sign * 0.03)

        def eye_pt(nx_ov, ny_ov, extra):
            lift = eye2_dome_lift(nx_ov, ny_ov) + extra
            return proj(nx_ov * EYE2_RX, ny_ov * EYE2_RZ, lift)

        # Smooth, compact, softly rounded lower-third crescent/cushion:
        # Bottom arc hugs lower oval smoothly at r ~ 0.90..0.93 (clean bright lower rim);
        # Top edge arches VERY softly at ny = -0.58..-0.60 (zero ruler-flat sleepy lid,
        # zero concave closed-eye curve, zero bulging pupil!), leaving >80% of the tall
        # luminous oval wide open, bright, and radiant!
        w_half = 0.58
        y0 = -0.685
        y_bend = -0.065
        y_amp = 0.170
        cy_center = y0 + y_bend  # -0.750 (visual center of compact lower-third shade)

        c_verts = []
        c_faces = []
        # 0.5% proud of eye surface (~0.0055 studs)
        proud_c = 0.0058
        proud_mid = 0.0050
        proud_edge = 0.0025
        proud_back = -0.0030

        front_c = 0
        back_c = 1
        c_verts.append(eye_pt(0.0, cy_center, proud_c))
        c_verts.append(eye_pt(0.0, cy_center, proud_back))

        perim = []
        for i in range(seg_loop):
            th = i * tau / seg_loop
            u = cos(th)
            v = sin(th)
            nx = w_half * u
            ny = y0 + y_bend * (1.0 - u * u) + y_amp * v
            perim.append((nx, ny))

        r_mid = len(c_verts)
        for nx, ny in perim:
            mx = nx * 0.62
            my = cy_center + (ny - cy_center) * 0.62
            c_verts.append(eye_pt(mx, my, proud_mid))

        r_out = len(c_verts)
        for nx, ny in perim:
            c_verts.append(eye_pt(nx, ny, proud_edge))

        for i in range(seg_loop):
            i2 = (i + 1) % seg_loop
            c_faces.append((front_c, r_mid + i, r_mid + i2))
            c_faces.append((r_mid + i, r_out + i, r_out + i2, r_mid + i2))
            c_faces.append((r_out + i, back_c, r_out + i2))

        append_component(verts, faces, c_verts, c_faces)

    return make_mesh_object("LumiEyeShade2", verts, faces, smooth_all=True)


def build_lumi_eye_shine2():
    """FIX5 #3: LumiEyeShine2 (<300 tris, origin at body centre (0,0,0)).

    For each eye: a round highlight (diameter ~0.11) in the upper-left quarter and
    a small round highlight (diameter ~0.05) in the lower-right, 1% proud (~0.011 studs).
    """
    verts, faces = [], []

    def add_round_shine(proj, cx, cy, rad, seg_u=14):
        v_loc = []
        f_loc = []
        # 1% proud (~0.011..0.014 studs proud of eye dome, clearly above the 0.5% shade!)
        proud_center = 0.014
        proud_mid = 0.012
        proud_edge = 0.008
        lift_c = eye2_dome_lift(cx / EYE2_RX, cy / EYE2_RZ)
        v_loc.append(proj(cx, cy, lift_c + proud_center))
        v_loc.append(proj(cx, cy, lift_c - 0.003))

        r_mid = len(v_loc)
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            px = cx + rad * 0.64 * cos(ang)
            py = cy + rad * 0.64 * sin(ang)
            v_loc.append(proj(px, py, eye2_dome_lift(px / EYE2_RX, py / EYE2_RZ) + proud_mid))
        r_out = len(v_loc)
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            px = cx + rad * cos(ang)
            py = cy + rad * sin(ang)
            v_loc.append(proj(px, py, eye2_dome_lift(px / EYE2_RX, py / EYE2_RZ) + proud_edge))

        for iu in range(seg_u):
            iu2 = (iu + 1) % seg_u
            f_loc.append((0, r_mid + iu, r_mid + iu2))
            f_loc.append((r_mid + iu, r_out + iu, r_out + iu2, r_mid + iu2))
            f_loc.append((r_out + iu, 1, r_out + iu2))
        return v_loc, f_loc

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE2_U, EYE2_V, tilt_angle=sign * 0.03)
        # Large round highlight (diameter ~0.112 -> rad 0.056) in the UPPER-LEFT quarter (-X, +Z)
        v1, f1 = add_round_shine(proj, -0.050, +0.095, 0.056, seg_u=14)
        append_component(verts, faces, v1, f1)
        # Small round highlight (diameter ~0.052 -> rad 0.026) in the LOWER-RIGHT (+X, -Z),
        # cleanly positioned in the lower-right quarter just above the lower-third crescent!
        v2, f2 = add_round_shine(proj, +0.062, -0.105, 0.026, seg_u=10)
        append_component(verts, faces, v2, f2)

    return make_mesh_object("LumiEyeShine2", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# FIX6: Clean eye outline ring (LumiEyeRim2) + soft lower-40% water-pool shade (LumiEyeShade3)
#       Each exported IN PLACE with origin at body centre (0, 0, 0).
#       Does NOT modify LumiEyes2 or LumiEyeShine2!
# ---------------------------------------------------------------------------

def eye2_mesh_lift(nx_ov: float, ny_ov: float) -> float:
    """Exact piecewise-linear surface lift of LumiEyes2's 3-ring triangulated dome mesh."""
    r = sqrt(nx_ov * nx_ov + ny_ov * ny_ov)
    r1 = 1.0 / 3.0
    r2 = 2.0 / 3.0
    l0 = EYE2_PROUD + EYE2_DOME
    l1 = EYE2_PROUD + EYE2_DOME * sqrt(max(0.0, 1.0 - r1 * r1 * 0.96))
    l2 = EYE2_PROUD + EYE2_DOME * sqrt(max(0.0, 1.0 - r2 * r2 * 0.96))
    l3 = EYE2_PROUD - 0.005
    if r <= r1:
        t = r / r1
        return l0 + (l1 - l0) * t
    if r <= r2:
        t = (r - r1) / (r2 - r1)
        return l1 + (l2 - l1) * t
    t = clamp((r - r2) / (1.0 - r2), 0.0, 1.0)
    return l2 + (l3 - l2) * t


def build_lumi_eye_rim2():
    """FIX6 #1: LumiEyeRim2 (<400 tris, origin at body centre (0,0,0)).

    Smooth 32-segment thin even outline ring around each eye oval, 0.035 studs wide,
    sitting ~0.5% proud of the face, hugging the exact edge of LumiEyes2. Nothing around the mouth.
    """
    verts, faces = [], []
    seg_u = 32  # 3-vertex closed prism cross-section: 2 eyes * 32 * 3 quads * 2 tris = 384 tris (<400!)
    rim_width = 0.035

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE2_U, EYE2_V, tilt_angle=sign * 0.03)
        r_verts = []
        r_faces = []

        # 3-vertex closed triangular cross-section per angular step (butter-smooth 32-seg loop!):
        # 0: inner edge tucked slightly inside LumiEyes2 bevel (-0.006, lift 0.002) -> zero gap!
        # 1: front crest right at mid-rim (+0.015, lift 0.018, ~0.5% proud of face)
        # 2: outer edge emerging cleanly at +0.035 and tucking into face at +0.037 (lift -0.002) -> watertight!
        profile = [
            (-0.006, 0.002),
            (+0.015, 0.018),
            (rim_width + 0.002, -0.002),
        ]

        rings = []
        for iu in range(seg_u):
            ang = iu * tau / seg_u
            ca, sa = cos(ang), sin(ang)
            ex = EYE2_RX * ca
            ey = EYE2_RZ * sa
            # Exact constant-width outward normal to the ellipse (EYE2_RX, EYE2_RZ)
            nx_e = ca / EYE2_RX
            ny_e = sa / EYE2_RZ
            n_len = max(sqrt(nx_e * nx_e + ny_e * ny_e), 1e-6)
            ux, uy = nx_e / n_len, ny_e / n_len

            base_idx = len(r_verts)
            for off, lift in profile:
                r_verts.append(proj(ex + off * ux, ey + off * uy, lift))
            rings.append(base_idx)

        for iu in range(seg_u):
            a = rings[iu]
            b = rings[(iu + 1) % seg_u]
            for k in range(3):
                k2 = (k + 1) % 3
                r_faces.append((a + k, b + k, b + k2, a + k2))

        append_component(verts, faces, r_verts, r_faces)

    return make_mesh_object("LumiEyeRim2", verts, faces, smooth_all=True)


def build_lumi_eye_shade3():
    """FIX6 #2: LumiEyeShade3 (<300 tris, origin at body centre (0,0,0)).

    Soft lower water-in-a-glass pool filling the lower ~40% of each oval, strictly inside it:
    top edge is a gentle upward-curving meniscus (slightly higher at the sides, gently lower in middle),
    bottom arc hugs the inner oval cleanly, with two intermediate rings so zero triangles ever
    chord-clip through LumiEyes2's convex dome, sitting cleanly proud of the eye and under LumiEyeShine2.
    """
    verts, faces = [], []
    seg_bot = 14
    seg_top = 8  # N = 22 perimeter verts -> 2 eyes * (22 + 44 + 44 + 22) = 264 tris (<300!)

    for sign in (-1, 1):
        proj = make_eye_surface_projector(sign * EYE2_U, EYE2_V, tilt_angle=sign * 0.03)

        def eye_pt(nx_ov, ny_ov, extra, is_edge=False):
            # Smooth dome envelope strictly clears LumiEyes2's r=2/3 ridge everywhere (zero poke-through!)
            # while sitting cleanly below LumiEyeShine2 (+0.012..0.014). At the outer edge, blend smoothly
            # toward eye2_mesh_lift so the pool hugs the outer bevel tightly inside LumiEyeRim2.
            dome_l = eye2_dome_lift(nx_ov, ny_ov)
            mesh_l = eye2_mesh_lift(nx_ov, ny_ov)
            lift = (0.35 * dome_l + 0.65 * mesh_l) if is_edge else max(dome_l, mesh_l)
            return proj(nx_ov * EYE2_RX, ny_ov * EYE2_RZ, lift + extra)

        # Lower 40% water pool strictly inside the oval (r_out = 0.975, meeting LumiEyeRim2 cleanly!):
        # Sides meet the oval wall at ny_side = -0.15 (42.5% up from bottom, well below eye middle 0);
        # Center dips gently to ny_center = -0.22 (39% up from bottom) like calm water in a glass!
        r_out = 0.975
        ny_side = -0.15
        ny_center = -0.22
        meniscus_rise = ny_side - ny_center  # +0.07 gentle upward curve toward sides!
        a_end = math.asin(ny_side / r_out)
        a_start = -pi - a_end
        nx_side = r_out * cos(a_end)

        perim = []
        # Bottom arc following the oval from left wall to right wall
        for i in range(seg_bot):
            t = i / seg_bot
            ang = a_start + (a_end - a_start) * t
            perim.append((r_out * cos(ang), r_out * sin(ang)))
        # Top meniscus curve from right wall (+nx_side) back to left wall (-nx_side)
        for j in range(seg_top):
            t = j / seg_top
            u = 1.0 - 2.0 * t  # +1 -> -1
            nx = nx_side * u
            ny = ny_center + meniscus_rise * (u * u)
            perim.append((nx, ny))

        n_perim = len(perim)
        cy_center = 0.5 * (ny_center - r_out)  # ~ -0.60

        c_verts = []
        c_faces = []
        # Proud enough to clear LumiEyes2 cleanly everywhere, strictly below LumiEyeShine2 (+0.012..0.014)!
        proud_c = 0.0055
        proud_r1 = 0.0055
        proud_r2 = 0.0055
        proud_edge = 0.0035
        proud_back = -0.0040

        front_c = 0
        back_c = 1
        c_verts.append(eye_pt(0.0, cy_center, proud_c))
        c_verts.append(eye_pt(0.0, cy_center, proud_back))

        r_mid1 = len(c_verts)
        for nx, ny in perim:
            mx = nx * 0.40
            my = cy_center + (ny - cy_center) * 0.40
            c_verts.append(eye_pt(mx, my, proud_r1))

        r_mid2 = len(c_verts)
        for nx, ny in perim:
            mx = nx * 0.74
            my = cy_center + (ny - cy_center) * 0.74
            c_verts.append(eye_pt(mx, my, proud_r2))

        r_outer = len(c_verts)
        for nx, ny in perim:
            c_verts.append(eye_pt(nx, ny, proud_edge, is_edge=True))

        for i in range(n_perim):
            i2 = (i + 1) % n_perim
            c_faces.append((front_c, r_mid1 + i, r_mid1 + i2))
            c_faces.append((r_mid1 + i, r_mid2 + i, r_mid2 + i2, r_mid1 + i2))
            c_faces.append((r_mid2 + i, r_outer + i, r_outer + i2, r_mid2 + i2))
            c_faces.append((r_outer + i, back_c, r_outer + i2))

        append_component(verts, faces, c_verts, c_faces)

    return make_mesh_object("LumiEyeShade3", verts, faces, smooth_all=True)


def build_lumi_cheeks():
    """5. LumiCheeks (rose, <1200 tris, origin (0,0,0), in place)."""
    verts, faces = [], []
    for sign in (-1, 1):
        vc, fc = make_domed_oval_on_surface(
            sign * 0.68, EYE_V + 0.19,
            rx=0.132, rz=0.068, dome=0.026, proud=0.015,
            seg_u=24, seg_r=2, tilt_angle=-sign * 0.10,
        )
        append_component(verts, faces, vc, fc)
    return make_mesh_object("LumiCheeks", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 6. LumiEar & LumiEarInlay (RIGHT ear on +X, ~0.62 wide, ~1.60 tall, rounder leaf)
# ---------------------------------------------------------------------------

def ear_point(u: float, t: float) -> Vector:
    """Evaluate RIGHT ear surface upright along +Z, origin at base (0,0,0).

    FIX1 #4: ~0.62 wide, ~1.60 tall, rounder plush leaf, slightly cupped front.
    """
    z_min, z_max = -0.06, 1.56  # total height = 1.62 studs
    s = 0.5 * (1.0 - cos(pi * t))
    z = z_min + (z_max - z_min) * s

    # Rounder plush bunny-leaf paddle (fuller upper half, generously rounded tip!)
    base_cap = (4.0 * s * (1.0 - s)) ** 0.37
    paddle = 0.78 + 0.30 * smoothstep(0.0, 0.58, s) - 0.06 * smoothstep(0.76, 1.0, s)
    half_w = 0.312 * base_cap * paddle  # max width ~0.63 studs!
    half_d = 0.185 * ((4.0 * s * (1.0 - s)) ** 0.42) * (1.06 - 0.24 * s)

    spine_x = 0.042 * sin(pi * s)
    spine_y = 0.028 * (s ** 1.5)

    su, cu = sin(u), cos(u)
    x = spine_x + half_w * su
    y = spine_y - half_d * cu

    # Gentle concave cup on the front inner ear (-Y face, cu > 0)
    if cu > 0.0:
        cup_env = sin(pi * s) ** 1.05
        cup_u = cu ** 1.75
        y += 0.074 * cup_env * cup_u

    return Vector((x, y, z))


def ear_normal(u: float, t: float) -> Vector:
    eps = 1e-3
    t_lo = max(1e-4, t - eps)
    t_hi = min(1.0 - 1e-4, t + eps)
    du = ear_point(u + eps, t) - ear_point(u - eps, t)
    dt = ear_point(u, t_hi) - ear_point(u, t_lo)
    n = du.cross(dt)
    if n.length < 1e-8:
        return Vector((0, 0, -1 if t < 0.5 else 1))
    return n.normalized()


def ear_uv_from_angles(u: float, t: float) -> tuple[float, float]:
    u_uv = 0.5 + (u / tau)
    v_uv = 0.5 * (1.0 - cos(pi * t))
    return (clamp(u_uv, 0.0, 1.0), clamp(v_uv, 0.0, 1.0))


def build_lumi_ear():
    """6a. LumiEar (skin, UVs required, RIGHT ear +X, upright, origin at base, <1200 tris)."""
    n_lon = 24
    n_lat = 18
    verts = []
    faces = []

    bot_idx = 0
    verts.append(ear_point(0.0, 0.0))
    for it in range(1, n_lat):
        t = it / n_lat
        for iu in range(n_lon):
            u = -pi + iu * tau / n_lon
            verts.append(ear_point(u, t))
    top_idx = len(verts)
    verts.append(ear_point(0.0, 1.0))

    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((bot_idx, 1 + iu2, 1 + iu))
    for it in range(n_lat - 2):
        r0 = 1 + it * n_lon
        r1 = 1 + (it + 1) * n_lon
        for iu in range(n_lon):
            iu2 = (iu + 1) % n_lon
            faces.append((r0 + iu, r0 + iu2, r1 + iu2, r1 + iu))
    last_r = 1 + (n_lat - 2) * n_lon
    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((last_r + iu, last_r + iu2, top_idx))

    ob = make_mesh_object("LumiEar", verts, faces, uvs=None, smooth_all=True)

    bm = bmesh.new()
    bm.from_mesh(ob.data)
    uv_layer = bm.loops.layers.uv.new("UVMap")

    def vert_ut(v_idx):
        if v_idx == bot_idx:
            return (0.0, 0.0, True)
        if v_idx == top_idx:
            return (0.0, 1.0, True)
        rel = v_idx - 1
        it = rel // n_lon + 1
        iu = rel % n_lon
        return (-pi + iu * tau / n_lon, it / n_lat, False)

    for f in bm.faces:
        angs = [vert_ut(l.vert.index) for l in f.loops]
        non_pole = [a[0] for a in angs if not a[2]]
        crosses = (min(non_pole) < -2.4 and max(non_pole) > 2.0) if non_pole else False
        mean_u = sum((a[0] + tau if (crosses and a[0] < 0) else a[0]) for a in angs if not a[2]) / max(1, len(non_pole))
        for loop, (u, t, is_pole) in zip(f.loops, angs):
            u_eff = mean_u if is_pole else (u + tau if (crosses and u < 0) else u)
            if u_eff > pi:
                u_eff = pi
            loop[uv_layer].uv = ear_uv_from_angles(u_eff, t)

    bm.to_mesh(ob.data)
    bm.free()
    return ob


def build_lumi_ear_inlay():
    """6b. LumiEarInlay (<1200 tris): smooth luminous rim around larger ear + tiny stars inside."""
    verts, faces = [], []

    rim_pts = []
    rim_radii = []
    n_pts = 29
    for i in range(n_pts):
        frac = i / (n_pts - 1)
        th = 0.14 * pi + 0.72 * pi * frac
        t = 0.14 + 0.845 * (sin(th) ** 0.58)
        u = 1.32 * cos(th)
        p = ear_point(u, t) + ear_normal(u, t) * 0.011
        rim_pts.append(p)
        rim_radii.append(0.0185 * (0.78 + 0.24 * sin(th)))

    vt, ft = make_tube_along_points(rim_pts, rim_radii, sides=5, closed=False, cap_ends=True)
    append_component(verts, faces, vt, ft)

    inner_stars = [
        (Vector((0.06, 0.00, 1.22)), 0.165, 0.15),
        (Vector((-0.08, -0.01, 0.88)), 0.145, -0.20),
        (Vector((0.09, 0.01, 0.58)), 0.135, 0.10),
        (Vector((-0.02, 0.00, 0.34)), 0.125, 0.0),
    ]
    for pos, sz, rot in inner_stars:
        tx = Vector((cos(rot), 0, sin(rot)))
        ty = Vector((-sin(rot), 0, cos(rot)))
        vs, fs = make_puffy_star_3d(
            points=4, outer_r=sz * 0.5, inner_r=sz * 0.22,
            v_stretch=1.20, thickness=0.022, sub_per_arm=1,
            center=pos, tangent_x=tx, tangent_y=ty, normal_z=Vector((0, -1, 0)),
        )
        append_component(verts, faces, vs, fs)

    return make_mesh_object("LumiEarInlay", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 7. LumiArm: Rounder & Bigger (~0.55 wide, ~0.90 long) standing out cleanly!
# ---------------------------------------------------------------------------

def build_lumi_arm():
    """7. LumiArm (skin, <1200 tris, origin at shoulder, RIGHT side +X, ~0.55 wide x 0.90 long)."""
    n_lon = 20
    n_lat = 12
    verts = []
    faces = []
    uvs = []

    # Stands out visibly from the plump pear body (reads cleanly from 22 studs!)
    axis = Vector((0.68, -0.32, -0.66)).normalized()
    up_ref = Vector((0, 0, 1))
    side_a = axis.cross(up_ref).normalized()
    side_b = axis.cross(side_a).normalized()
    length = 0.82  # root at -0.08 -> total length = 0.90 studs!

    def arm_pt(u, t):
        s = 0.5 * (1.0 - cos(pi * t))
        along = -0.08 + (length + 0.08) * s
        # Plump rounded jelly-paw silhouette (~0.55 wide!)
        r_env = (4.0 * s * (1.0 - s)) ** 0.38 * (0.90 + 0.14 * sin(pi * s))
        ra = 0.275 * r_env  # diameter ~0.55 studs!
        rb = 0.245 * r_env
        return axis * along + side_a * (ra * cos(u)) + side_b * (rb * sin(u))

    verts.append(arm_pt(0.0, 0.0))
    uvs.append((0.5, 0.0))
    for it in range(1, n_lat):
        t = it / n_lat
        for iu in range(n_lon):
            u = iu * tau / n_lon
            verts.append(arm_pt(u, t))
            uvs.append((iu / n_lon, t))
    top_idx = len(verts)
    verts.append(arm_pt(0.0, 1.0))
    uvs.append((0.5, 1.0))

    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((0, 1 + iu, 1 + iu2))
    for it in range(n_lat - 2):
        r0 = 1 + it * n_lon
        r1 = 1 + (it + 1) * n_lon
        for iu in range(n_lon):
            iu2 = (iu + 1) % n_lon
            faces.append((r0 + iu, r1 + iu, r1 + iu2, r0 + iu2))
    last_r = 1 + (n_lat - 2) * n_lon
    for iu in range(n_lon):
        iu2 = (iu + 1) % n_lon
        faces.append((last_r + iu, top_idx, last_r + iu2))

    return make_mesh_object("LumiArm", verts, faces, uvs=uvs, smooth_all=True)


# ---------------------------------------------------------------------------
# 8. LumiJewels: Gold brow tiara with 5 HANGING puffy stars + left crescent
#    + right star cluster (reads clearly as jewellery from 10 studs!)
# ---------------------------------------------------------------------------

def build_lumi_jewels():
    """8. LumiJewels (gold, <1200 tris, origin (0,0,0), in place)."""
    verts, faces = [], []

    # 1. Clear, bold gold crescent moon above viewer's left eye (-X temple, cleanly clear of hanging stars!)
    vc, fc = make_crescent_on_surface(
        body_point, body_normal, -0.86, 0.72,
        radius=0.165, thickness_max=0.068, arc_span=4.35, rot_angle=0.55,
        proud=0.022, depth=0.028, segments=24,
    )
    append_component(verts, faces, vc, fc)

    # 2. Delicate draped golden brow strand perched gracefully high across the brow (open space above 8-pt star!)
    brow_curve = []
    n_chain = 15
    for i in range(n_chain):
        t = i / (n_chain - 1)
        u = -0.58 + 1.16 * t
        v = 0.49 + 0.105 * sin(pi * t)
        brow_curve.append((u, v))
    vt, ft = make_surface_tube(body_point, body_normal, brow_curve, radius=0.019, proud=0.018, sides=5, samples_per_seg=1)
    append_component(verts, faces, vt, ft)

    # Five separate small puffy stars of DIFFERENT SIZES HANGING from the draped strand via tiny drop links!
    hanging_stars = [
        (-0.46, 0.515, 0.068, 0.132, -0.14),
        (-0.23, 0.562, 0.078, 0.160, -0.07),
        (0.00, 0.578, 0.088, 0.200, 0.00),
        (0.23, 0.562, 0.078, 0.156, 0.07),
        (0.46, 0.515, 0.068, 0.136, 0.14),
    ]
    for uu, vv_top, dv_drop, sz, rot in hanging_stars:
        # Short vertical drop link hanging below the brow strand
        p_top = body_point(uu, vv_top) + body_normal(uu, vv_top) * 0.020
        vv_star = vv_top + dv_drop
        p_bot = body_point(uu, vv_star) + body_normal(uu, vv_star) * 0.024
        vd, fd = make_tube_along_points([p_top, p_bot], [0.013, 0.012], sides=4, closed=False, cap_ends=True)
        append_component(verts, faces, vd, fd)
        vs, fs = make_small_star_on_surface(
            body_point, body_normal, uu, vv_star,
            size=sz, v_stretch=1.18, proud=0.025, thickness=0.028, rot=rot,
        )
        append_component(verts, faces, vs, fs)

    # 3. Gold star cluster above viewer's right eye (+X temple / right ear base)
    right_cluster = [
        (0.76, 0.62, 0.220, 0.12),
        (0.96, 0.78, 0.155, -0.18),
        (0.84, 0.94, 0.135, 0.22),
    ]
    for uu, vv, sz, rot in right_cluster:
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, v_stretch=1.18, proud=0.025, thickness=0.026, rot=rot)
        append_component(verts, faces, vs, fs)

    # 4. Two cascading gold accent stars below the left crescent moon
    for uu, vv, sz, rot in ((-0.96, 0.92, 0.155, -0.12), (-0.98, 1.10, 0.135, 0.15)):
        vs, fs = make_small_star_on_surface(body_point, body_normal, uu, vv, size=sz, v_stretch=1.18, proud=0.024, thickness=0.024, rot=rot)
        append_component(verts, faces, vs, fs)

    return make_mesh_object("LumiJewels", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 9. LumiEarRing: Snug gold cuff around larger ear + dangling star charm
# ---------------------------------------------------------------------------

def build_lumi_ear_ring():
    """9. LumiEarRing (gold, <1200 tris, origin at ring centre, fits larger ear at 1/3 height)."""
    verts, faces = [], []

    # Matches new wider ear cross-section at Z ~ 0.50 (width ~0.58 -> rx ~0.285, ry ~0.185)
    a_rx = 0.285
    b_ry = 0.185
    n_seg = 28
    ring_pts = []
    ring_radii = []
    for i in range(n_seg):
        ang = i * tau / n_seg
        ring_pts.append(Vector((a_rx * cos(ang), b_ry * sin(ang), 0.0)))
        ring_radii.append(0.020 + 0.006 * (0.5 * (1.0 - cos(ang))))
    vt, ft = make_tube_along_points(ring_pts, ring_radii, sides=6, closed=True)
    append_component(verts, faces, vt, ft)

    bail_pos = Vector((-a_rx, 0.0, -0.022))
    vb, fb = make_uv_ellipsoid(bail_pos, 0.032, 0.032, 0.032, seg_u=8, seg_v=4)
    append_component(verts, faces, vb, fb)

    chain_pts = [
        Vector((-a_rx, 0.0, -0.02)),
        Vector((-a_rx - 0.012, -0.005, -0.105)),
        Vector((-a_rx - 0.020, -0.010, -0.19)),
    ]
    vc, fc = make_tube_along_points(chain_pts, [0.014, 0.013, 0.014], sides=5, closed=False, cap_ends=True)
    append_component(verts, faces, vc, fc)
    vb2, fb2 = make_uv_ellipsoid(Vector((-a_rx - 0.012, -0.005, -0.108)), 0.025, 0.025, 0.025, seg_u=8, seg_v=4)
    append_component(verts, faces, vb2, fb2)

    star_pos = Vector((-a_rx - 0.022, -0.012, -0.285))
    vs, fs = make_puffy_star_3d(
        points=4, outer_r=0.105, inner_r=0.042, v_stretch=1.22, thickness=0.030,
        sub_per_arm=1, center=star_pos,
        tangent_x=Vector((1, 0, 0)), tangent_y=Vector((0, 0, 1)), normal_z=Vector((0, -1, 0)),
        symmetric_z=True,
    )
    append_component(verts, faces, vs, fs)

    return make_mesh_object("LumiEarRing", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# 10. LumiOrbit: Clearly Swelling & Thinning Band (0.012..0.035 radius!) + 10 Beads (2 sizes)
# ---------------------------------------------------------------------------

def build_lumi_orbit():
    """10. LumiOrbit (<1200 tris, radius 1 in XY plane, origin at centre).

    FIX1 #6: Band swells and thins CLEARLY from 0.012 to 0.035 radius at unit scale,
    with 10 celestial beads of two clearly distinct sizes strung along it.
    """
    verts, faces = [], []
    n_seg = 44

    profile_base = [
        (1.0, 0.0),
        (0.55, 0.72),
        (-0.55, 0.72),
        (-1.0, 0.0),
        (-0.55, -0.72),
        (0.55, -0.72),
    ]
    n_p = len(profile_base)
    ring_start = len(verts)
    for i in range(n_seg):
        a = i * tau / n_seg
        # Dramatic graceful 2-crest harmonic swell from 0.012 (slender waist) to 0.035 (bold crest)!
        wave = sin(2.0 * a + 0.35) ** 2
        w_rad = 0.012 + 0.023 * wave  # exact 0.012 .. 0.035!
        h_z = 0.011 + 0.015 * wave
        ca, sa = cos(a), sin(a)
        for pr, pz in profile_base:
            r = 1.0 + pr * w_rad
            verts.append(Vector((r * ca, r * sa, pz * h_z)))

    for i in range(n_seg):
        a = ring_start + i * n_p
        b = ring_start + ((i + 1) % n_seg) * n_p
        for k in range(n_p):
            k2 = (k + 1) % n_p
            faces.append((a + k, b + k, b + k2, a + k2))

    # 10 beads of two clearly distinct sizes (5 large pearl-gems, 5 small accent beads)
    n_beads = 10
    for k in range(n_beads):
        a = k * tau / n_beads + 0.18
        pos = Vector((cos(a), sin(a), 0.0))
        rad = Vector((cos(a), sin(a), 0.0))
        tan = Vector((-sin(a), cos(a), 0.0))
        up = Vector((0.0, 0.0, 1.0))
        rot = Matrix((rad, tan, up)).transposed()
        if k % 2 == 0:
            vb, fb = make_uv_ellipsoid(pos, 0.048, 0.056, 0.046, seg_u=8, seg_v=4, rot_mat=rot)
        else:
            vb, fb = make_uv_ellipsoid(pos, 0.027, 0.032, 0.026, seg_u=6, seg_v=4, rot_mat=rot)
        append_component(verts, faces, vb, fb)

    return make_mesh_object("LumiOrbit", verts, faces, smooth_all=True)


def build_lumi_orbit_fine():
    """FIX2 #1: Fine calligraphic orbit wire (radius 1 in XY, <1200 tris, 96 segs, 6 tiny round beads).

    - Tube radius 0.006 over most of the turn, swelling smoothly to 0.014 on one side only.
    - 96 segments around so it stays perfectly round at scale 2.1.
    - 6 tiny round beads (radius 0.02) spaced unevenly; no spikes, no star shapes.
    """
    verts, faces = [], []
    n_seg = 96
    sides = 4
    a_peak = math.radians(35.0)

    ring_pts = []
    ring_radii = []
    for i in range(n_seg):
        a = i * tau / n_seg
        ring_pts.append(Vector((cos(a), sin(a), 0.0)))
        da = atan2(sin(a - a_peak), cos(a - a_peak))
        # Smooth calligraphic swell on ONE side only: 0.006 over most of the turn -> 0.014 at peak
        swell = math.exp(-((da / 0.58) ** 2))
        ring_radii.append(0.006 + 0.008 * swell)

    vt, ft = make_tube_along_points(ring_pts, ring_radii, sides=sides, closed=True)
    append_component(verts, faces, vt, ft)

    # Six tiny round beads (radius 0.020) spaced unevenly around the orbit
    bead_angles_deg = (18.0, 76.0, 145.0, 198.0, 266.0, 326.0)
    for deg in bead_angles_deg:
        a = math.radians(deg)
        pos = Vector((cos(a), sin(a), 0.0))
        vb, fb = make_uv_ellipsoid(pos, 0.020, 0.020, 0.020, seg_u=8, seg_v=5)
        append_component(verts, faces, vb, fb)

    return make_mesh_object("LumiOrbitFine", verts, faces, smooth_all=True)


def build_mirrored_yz_mesh(src_ob: bpy.types.Object, new_name: str) -> bpy.types.Object:
    """FIX2 #2: Exact YZ-plane mirror (X -> -X) of src_ob with outward normals, same origin & same UVs."""
    data = src_ob.data.copy()
    data.name = new_name

    bm = bmesh.new()
    bm.from_mesh(data)
    for v in bm.verts:
        v.co.x = -v.co.x
    # Mirroring X -> -X reverses face orientation; flip every face while preserving per-loop UVs!
    for f in bm.faces:
        f.normal_flip()
    bm.normal_update()

    # Verify manifold, outward normals (positive volume), and exact triangle count parity!
    bad_e = [e for e in bm.edges if not (e.is_manifold and e.is_contiguous)]
    assert not bad_e, f"{new_name}: {len(bad_e)} non-manifold/non-contiguous edges after mirror"
    vol = bm.calc_volume()
    if vol < 0:
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        vol = bm.calc_volume()
    assert vol > 0, f"{new_name}: inverted normals after mirror (vol={vol})"

    bm.to_mesh(data)
    bm.free()

    for p in data.polygons:
        p.use_smooth = True
    assert not data.validate(verbose=True), f"Invalid mirrored mesh: {new_name}"

    src_ob.data.calc_loop_triangles()
    data.calc_loop_triangles()
    assert len(data.loop_triangles) == len(src_ob.data.loop_triangles), (
        f"{new_name} tris {len(data.loop_triangles)} != {src_ob.name} tris {len(src_ob.data.loop_triangles)}"
    )

    ob = bpy.data.objects.new(new_name, data)
    bpy.context.collection.objects.link(ob)
    return ob


# ---------------------------------------------------------------------------
# 11. LumiStarFour (ivory, 1.0 tall) & LumiStarFive (gold, REAL PUFFY 5-PT STAR!)
# ---------------------------------------------------------------------------

def build_lumi_star_four():
    """11a. LumiStarFour (ivory, <1200 tris, 1 unit tall, origin at centre, plush concave star)."""
    verts, faces = make_puffy_star_3d(
        points=4,
        outer_r=0.35,
        inner_r=0.145,
        v_stretch=0.50 / 0.35,
        thickness=0.150,
        sub_per_arm=4,
        center=Vector((0, 0, 0)),
        tangent_x=Vector((1, 0, 0)),
        tangent_y=Vector((0, 0, 1)),
        normal_z=Vector((0, -1, 0)),
        symmetric_z=True,
        concavity=0.80,
    )
    return make_mesh_object("LumiStarFour", verts, faces, smooth_all=True)


def build_lumi_star_five():
    """11b. LumiStarFive (gold, <1200 tris, 1 unit across, REAL puffy 5-pt star, inner_r = 45% outer)."""
    # FIX1 #5: True classic 5-point star with clearly pointed, softly rounded tips & 45% inner radius!
    outer_r = 0.525
    inner_r = outer_r * 0.445  # ~44.5% of outer radius -> unmistakable star, NOT a flower!
    thickness = 0.185

    # Build 10 alternating star corners (5 outer tips, 5 inner valleys)
    corners = []
    for k in range(10):
        ang = pi / 2.0 + k * tau / 10.0
        r = outer_r if (k % 2 == 0) else inner_r
        corners.append(Vector((r * cos(ang), r * sin(ang))))

    # Softly round each tip & valley with a tight quadratic fillet (keeps straight tapered star arms!)
    rim_2d = []
    for k in range(10):
        p_prev = corners[(k - 1) % 10]
        p_curr = corners[k]
        p_next = corners[(k + 1) % 10]
        # Tight corner fillet: 16% at outer tips (clearly pointed, softly rounded!), 22% at valleys
        fillet = 0.16 if (k % 2 == 0) else 0.22
        a = p_curr.lerp(p_prev, fillet)
        b = p_curr
        c = p_curr.lerp(p_next, fillet)
        # 5 smooth points around each corner + arm
        for s in range(5):
            t = s / 5.0
            omt = 1.0 - t
            pt = a * (omt * omt) + b * (2.0 * omt * t) + c * (t * t)
            rim_2d.append((pt.x, pt.y))

    # Normalize exact X span to 1.00
    xs = [p[0] for p in rim_2d]
    scale = 1.0 / (max(xs) - min(xs))
    rim_2d = [(x * scale, y * scale) for x, y in rim_2d]

    n_perim = len(rim_2d)  # 50 points -> 50 * 8 = 400 tris (<1200!)
    verts = []
    faces = []
    front_c = 0
    back_c = 1
    verts.append(Vector((0, -thickness, 0)))
    verts.append(Vector((0, +thickness, 0)))

    # Crisp puffy pillow star profile (ridges puff smoothly toward the 5 points!)
    ring_defs = [
        (0.50, -thickness * 0.80),
        (0.84, -thickness * 0.42),
        (1.00, 0.0),
        (0.84, +thickness * 0.42),
        (0.50, +thickness * 0.80),
    ]
    rings = []
    for rad_f, y_val in ring_defs:
        r_start = len(verts)
        for x, z in rim_2d:
            verts.append(Vector((x * rad_f, y_val, z * rad_f)))
        rings.append(r_start)

    for i in range(n_perim):
        j = (i + 1) % n_perim
        faces.append((front_c, rings[0] + i, rings[0] + j))
        for r_idx in range(len(rings) - 1):
            a = rings[r_idx]
            b = rings[r_idx + 1]
            faces.append((a + i, b + i, b + j, a + j))
        faces.append((rings[-1] + i, back_c, rings[-1] + j))

    return make_mesh_object("LumiStarFive", verts, faces, smooth_all=True)


# ---------------------------------------------------------------------------
# Procedural Celestial Textures (100% Seam-Free Periodic Wrap!)
# ---------------------------------------------------------------------------

def save_rgba_png(arr_rgb: np.ndarray, filepath: Path):
    h, w, _ = arr_rgb.shape
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(arr_rgb, 0.0, 1.0)
    img = bpy.data.images.new(filepath.name, width=w, height=h, alpha=False)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = str(filepath)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def draw_glow_dot_periodic(img, cx, cy, radius, color, intensity=1.0, sparkle=False):
    """Draw a soft glowing star dot wrapping seamlessly across X=0 <-> X=w (zero vertical UV seam!)."""
    h, w, _ = img.shape
    r_pad = int(math.ceil(radius * (3.2 if sparkle else 2.8)))
    y0 = max(0, int(cy) - r_pad)
    y1 = min(h, int(cy) + r_pad + 1)
    if y0 >= y1:
        return
    xs_raw = np.arange(int(cx) - r_pad, int(cx) + r_pad + 1)
    xs_mod = xs_raw % w
    yy = np.arange(y0, y1)[:, None]
    dx = (xs_raw - cx)[None, :]
    dy = yy - cy
    d2 = dx * dx + dy * dy

    core = np.exp(-d2 / max(0.35, (radius * 0.62) ** 2))
    halo = 0.42 * np.exp(-d2 / max(1.0, (radius * 1.95) ** 2))
    g = core + halo
    if sparkle:
        # Delicate symmetrical tiny twinkle cross (capped short so never paints vertical stripes!)
        sp_r = min(radius, 5.0)
        sp_h = np.exp(-(dy * dy) / max(0.3, (sp_r * 0.28) ** 2)) * np.exp(-(dx * dx) / max(1.0, (sp_r * 2.4) ** 2))
        sp_v = np.exp(-(dx * dx) / max(0.3, (sp_r * 0.28) ** 2)) * np.exp(-(dy * dy) / max(1.0, (sp_r * 2.6) ** 2))
        g += 0.55 * (sp_h + sp_v)
    g *= intensity
    for c in range(3):
        img[y0:y1, xs_mod, c] += g * color[c]


def draw_glow_line_periodic(img, x0, y0, x1, y1, width, color, intensity=0.80):
    h, w, _ = img.shape
    # Unwrap shortest horizontal path across periodic boundary
    if x1 - x0 > w * 0.5:
        x1 -= w
    elif x1 - x0 < -w * 0.5:
        x1 += w
    pad = int(math.ceil(width * 3.2)) + 2
    by0 = max(0, int(min(y0, y1)) - pad)
    by1 = min(h, int(max(y0, y1)) + pad + 1)
    if by0 >= by1:
        return
    xs_raw = np.arange(int(min(x0, x1)) - pad, int(max(x0, x1)) + pad + 1)
    xs_mod = xs_raw % w
    yy = np.arange(by0, by1)[:, None]
    xx = xs_raw[None, :]
    vx, vy = x1 - x0, y1 - y0
    l2 = vx * vx + vy * vy
    if l2 < 1e-6:
        return
    t = np.clip(((xx - x0) * vx + (yy - y0) * vy) / l2, 0.0, 1.0)
    px = x0 + t * vx
    py = y0 + t * vy
    d2 = (xx - px) ** 2 + (yy - py) ** 2
    val = (np.exp(-d2 / max(0.4, (width * 0.55) ** 2)) + 0.32 * np.exp(-d2 / max(1.2, (width * 1.8) ** 2))) * intensity
    for c in range(3):
        img[by0:by1, xs_mod, c] += val * color[c]


def generate_body_texture():
    """Generate LumiBodyPaint.png (1024x1024): 100% seamless, smooth face, starry jelly light."""
    w, h = 1024, 1024
    img = np.zeros((h, w, 3), dtype=np.float32)
    yy, xx = np.mgrid[0:h, 0:w]
    u = xx / float(w)
    v = yy / float(h)

    # 1. Uniform, seam-free dark luminous aqua-indigo base (NO cos(u) vertical trough!)
    img[:, :, 0] += 0.012
    img[:, :, 1] += 0.044 + 0.024 * np.sin(v * pi)
    img[:, :, 2] += 0.074 + 0.032 * np.sin(v * pi)

    # 2. Soft seamless crown rim glow & glowing little feet
    crown = np.exp(-((v - 0.89) / 0.13) ** 2)
    img[:, :, 0] += crown * 0.16
    img[:, :, 1] += crown * 0.25
    img[:, :, 2] += crown * 0.30

    feet_glow = np.exp(-((v - 0.14) / 0.10) ** 2)
    img[:, :, 0] += feet_glow * 0.22
    img[:, :, 1] += feet_glow * 0.25
    img[:, :, 2] += feet_glow * 0.22

    # 3. Soft glowing belly patch on lower front (u=0.50, v=0.35)
    du_b = (u - 0.50) / 0.125
    dv_b = (v - 0.35) / 0.108
    r2_b = du_b * du_b + dv_b * dv_b
    belly_fill = np.exp(-r2_b * 1.50)
    belly_rim = np.exp(-((np.sqrt(r2_b) - 0.96) / 0.14) ** 2) * 0.42
    img[:, :, 0] += belly_fill * 0.20 + belly_rim * 0.22
    img[:, :, 1] += belly_fill * 0.28 + belly_rim * 0.28
    img[:, :, 2] += belly_fill * 0.34 + belly_rim * 0.30

    # 4. Soft circular aura halos behind 3D constellations (NO vertical forehead bar!)
    ivory = (1.0, 0.96, 0.84)
    gold = (1.0, 0.78, 0.34)
    aqua = (0.56, 0.94, 1.0)

    for kind, pts in CONSTELLATIONS_UV:
        uv_pts = []
        for uu, vv in pts:
            u_wrap = ((uu + pi) % tau) - pi
            tu, tv = body_uv_from_angles(u_wrap, vv)
            uv_pts.append((tu * w, tv * h))
        if kind == "star8":
            cx, cy = uv_pts[0]
            # Soft circular halo only (sparkle=False removes any vertical line down the face!)
            draw_glow_dot_periodic(img, cx, cy, 28.0, ivory, intensity=0.45, sparkle=False)
            draw_glow_dot_periodic(img, cx, cy, 14.0, gold, intensity=0.42, sparkle=False)
        elif kind in ("chain", "belly"):
            for i in range(len(uv_pts) - 1):
                draw_glow_line_periodic(img, *uv_pts[i], *uv_pts[i + 1], 3.0, ivory, intensity=0.42)
            for cx, cy in uv_pts:
                draw_glow_dot_periodic(img, cx, cy, 8.5, ivory, intensity=0.50, sparkle=True)
        elif kind == "star":
            cx, cy = uv_pts[0]
            draw_glow_dot_periodic(img, cx, cy, 9.5, ivory, intensity=0.48, sparkle=True)

    # 5. A few delicate painted hip/back star arcs (completely clear of face & eyes!)
    extra_constellations = [
        [(0.27, 0.33), (0.33, 0.27), (0.37, 0.30)],
        [(0.73, 0.33), (0.67, 0.27), (0.63, 0.30)],
        [(0.06, 0.42), (0.12, 0.35), (0.09, 0.27)],
        [(0.94, 0.42), (0.88, 0.35), (0.91, 0.27)],
    ]
    for chain in extra_constellations:
        pts_px = [(pu * w, pv * h) for pu, pv in chain]
        for i in range(len(pts_px) - 1):
            draw_glow_line_periodic(img, *pts_px[i], *pts_px[i + 1], 2.0, ivory, intensity=0.48)
        for cx, cy in pts_px:
            draw_glow_dot_periodic(img, cx, cy, 4.5, ivory, intensity=0.70, sparkle=True)

    # 6. Seamless periodic star specks across full [0, w) (zero empty border strip at seam!)
    rng = random.Random(4209)
    for _ in range(420):
        sx = rng.uniform(0.0, w)
        sy = rng.uniform(55, h - 55)
        u_s, v_s = sx / w, sy / h
        # Keep eyes/nose zone crisp and open
        if abs(u_s - 0.50) < 0.11 and 0.48 < v_s < 0.66:
            continue
        r = rng.choices([1.3, 2.1, 3.2, 4.4], weights=[56, 28, 12, 4])[0]
        col = rng.choices([ivory, aqua, gold], weights=[50, 26, 24])[0]
        draw_glow_dot_periodic(img, sx, sy, r, col, intensity=rng.uniform(0.32, 0.90), sparkle=(r >= 3.8))

    # Warm gold stardust shimmer near lower skirt & feet
    for _ in range(210):
        sx = rng.uniform(0.0, w)
        sy = rng.gauss(0.16 * h, 0.055 * h)
        if 20 < sy < h - 20:
            draw_glow_dot_periodic(img, sx, sy, rng.uniform(1.2, 3.0), gold, intensity=rng.uniform(0.30, 0.78), sparkle=False)

    # Seamless periodic wispy nebula mist inside jelly
    mist = (
        0.5
        + 0.25 * np.sin(u * tau * 2.0 + v * pi * 3.0)
        + 0.25 * np.cos(u * tau * 3.0 - v * pi * 2.0 + 1.2)
    )
    mist = (np.clip(mist, 0.0, 1.0) ** 2.3) * np.sin(v * pi)
    img[:, :, 0] += mist * 0.032
    img[:, :, 1] += mist * 0.068
    img[:, :, 2] += mist * 0.100

    save_rgba_png(img, OUT / "LumiBodyPaint.png")


def srgb_to_linear(arr: np.ndarray) -> np.ndarray:
    """Convert sRGB float array [0,1] to linear RGB for accurate Blender PNG export."""
    a = np.clip(arr, 0.0, 1.0)
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)


def hex_srgb(h: str) -> np.ndarray:
    h = h.lstrip("#")
    return np.array([int(h[0:2], 16) / 255.0, int(h[2:4], 16) / 255.0, int(h[4:6], 16) / 255.0], dtype=np.float32)


def save_srgb_png(arr_srgb: np.ndarray, filepath: Path):
    """Save sRGB [0,1] HxWx3 image accurately as PNG via Blender (exact hex colors preserved!)."""
    lin = srgb_to_linear(arr_srgb)
    save_rgba_png(lin, filepath)


def invert_body_u_from_uv(u_uv_arr: np.ndarray) -> np.ndarray:
    """Invert U = 0.5 + 0.5*(0.82*u_n + 0.18*sin(u_n*pi/2)) via Newton iterations -> exact u in [-pi, pi]."""
    target = (u_uv_arr - 0.5) * 2.0  # in [-1, 1]
    x = target.copy()
    for _ in range(7):
        f = 0.82 * x + 0.18 * np.sin(x * (pi * 0.5)) - target
        df = 0.82 + 0.18 * (pi * 0.5) * np.cos(x * (pi * 0.5))
        x = np.clip(x - f / df, -1.0, 1.0)
    return x * pi


def eval_body_grid(u_arr: np.ndarray, v_arr: np.ndarray):
    """Vectorized exact LumiBody surface position (X, Y, Z) matching body_point(u, v) to 1e-6."""
    sv = np.sin(v_arr)
    cv = np.cos(v_arr)
    ux = sv * np.sin(u_arr)
    uy = -sv * np.cos(u_arr)
    uz = cv

    def ss(e0, e1, val):
        t = np.clip((val - e0) / (e1 - e0), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    z = 0.20 + 1.44 * uz + 0.08 * (uz * (1.0 - uz * uz))
    head_round = 0.90 + 0.055 * np.exp(-((uz - 0.48) / 0.36) ** 2)
    pear_flare = 0.22 * ss(0.40, -0.48, uz)
    hip_skirt = 0.165 * np.exp(-((uz + 0.54) / 0.25) ** 2)
    bottom_tuck = 0.125 * ss(-0.60, -0.98, uz)

    rx = head_round + pear_flare + hip_skirt - bottom_tuck
    ry = (head_round * 0.93) + (pear_flare * 0.89) + (hip_skirt * 0.85) - (bottom_tuck * 0.90)

    x = rx * ux
    y = ry * uy

    belly_du = u_arr / 0.55
    belly_dz = (uz + 0.36) / 0.32
    belly_r2 = belly_du * belly_du + belly_dz * belly_dz
    # Smooth everywhere (no hard cutoff at belly_r2 == 2.5 -> zero dotted ring artifact!)
    y = y - 0.062 * np.exp(-belly_r2 * 1.45)

    for fdir in (FOOT_DIR_R, FOOT_DIR_L):
        dot = np.clip(ux * fdir.x + uy * fdir.y + uz * fdir.z, -1.0, 1.0)
        ang = np.arccos(dot)
        foot_ang = 0.39
        mask = ang < foot_ang
        r = np.where(mask, ang / foot_ang, 1.0)
        r2 = r * r
        om = 1.0 - r2
        plateau = (om * om) * (1.0 + 1.80 * r2)
        foot_h = np.where(mask, 0.41 * plateau, 0.0)
        x = x + fdir.x * foot_h * 0.16
        y = y + fdir.y * foot_h * 0.30
        z = z + fdir.z * foot_h * 1.04

    return x, y, z


def compute_body_normals_grid(u_arr: np.ndarray, v_arr: np.ndarray):
    """Vectorized exact outward surface normals (nx, ny, nz) for every texel of LumiBody."""
    eps = 1e-3
    xu1, yu1, zu1 = eval_body_grid(u_arr + eps, v_arr)
    xu0, yu0, zu0 = eval_body_grid(u_arr - eps, v_arr)
    dux, duy, duz = xu1 - xu0, yu1 - yu0, zu1 - zu0

    v_hi = np.clip(v_arr + eps, 1e-4, pi - 1e-4)
    v_lo = np.clip(v_arr - eps, 1e-4, pi - 1e-4)
    xv1, yv1, zv1 = eval_body_grid(u_arr, v_hi)
    xv0, yv0, zv0 = eval_body_grid(u_arr, v_lo)
    dvx, dvy, dvz = xv1 - xv0, yv1 - yv0, zv1 - zv0

    # Outward normal = dv x du
    nx = dvy * duz - dvz * duy
    ny = dvz * dux - dvx * duz
    nz = dvx * duy - dvy * dux
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    safe = np.maximum(length, 1e-8)
    nx, ny, nz = nx / safe, ny / safe, nz / safe
    # Clean pole fallback
    pole_top = v_arr < 0.015
    pole_bot = v_arr > pi - 0.015
    nx = np.where(pole_top | pole_bot, 0.0, nx)
    ny = np.where(pole_top | pole_bot, 0.0, ny)
    nz = np.where(pole_top, 1.0, np.where(pole_bot, -1.0, nz))
    return nx, ny, nz


def draw_painted_speck_periodic(img, cx, cy, radius, color_srgb, alpha=1.0, sparkle=False):
    """Alpha-blend a painterly crisp glowing star speck onto a full-colour sRGB texture (periodic X)."""
    h, w, _ = img.shape
    r_pad = int(math.ceil(radius * (3.4 if sparkle else 2.8)))
    y0 = max(0, int(cy) - r_pad)
    y1 = min(h, int(cy) + r_pad + 1)
    if y0 >= y1:
        return
    xs_raw = np.arange(int(cx) - r_pad, int(cx) + r_pad + 1)
    xs_mod = xs_raw % w
    yy = np.arange(y0, y1)[:, None]
    dx = (xs_raw - cx)[None, :]
    dy = yy - cy
    d2 = dx * dx + dy * dy

    core = np.exp(-d2 / max(0.30, (radius * 0.58) ** 2))
    halo = 0.45 * np.exp(-d2 / max(1.0, (radius * 1.85) ** 2))
    g = core + halo
    if sparkle:
        sp_r = min(radius, 4.2)
        sp_h = np.exp(-(dy * dy) / max(0.28, (sp_r * 0.24) ** 2)) * np.exp(-(dx * dx) / max(1.0, (sp_r * 2.5) ** 2))
        sp_v = np.exp(-(dx * dx) / max(0.28, (sp_r * 0.24) ** 2)) * np.exp(-(dy * dy) / max(1.0, (sp_r * 2.7) ** 2))
        g += 0.65 * (sp_h + sp_v)
    a_mask = np.clip(g * alpha, 0.0, 1.0)[:, :, None]
    col = np.array(color_srgb, dtype=np.float32)[None, None, :]
    # Screen-like luminous blend so specks brighten softly without harsh clipping
    patch = img[y0:y1, xs_mod, :]
    blended = patch * (1.0 - a_mask) + np.maximum(patch, col) * a_mask
    img[y0:y1, xs_mod, :] = np.clip(blended + (col * (core[:, :, None] * alpha * 0.25)), 0.0, 1.0)


def generate_body_color_texture():
    """FIX3 #1: LumiBodyColor.png (1024x1024) — full-colour hand-painted luminous glass volume skin."""
    w, h = 1024, 1024
    u_1d = (np.arange(w, dtype=np.float32) + 0.5) / float(w)
    v_1d = (np.arange(h, dtype=np.float32) + 0.5) / float(h)
    u_angle_1d = invert_body_u_from_uv(u_1d)
    v_angle_1d = (1.0 - v_1d) * pi
    u_grid, v_grid = np.meshgrid(u_angle_1d, v_angle_1d)

    px, py, pz = eval_body_grid(u_grid, v_grid)
    nx, ny, nz = compute_body_normals_grid(u_grid, v_grid)

    # Hand-painted translucent glass palette (exact FIX3.md hex hues, calibrated for base + 0.6 emission!)
    c_core_pale  = hex_srgb("#D6F5F5")  # dreamy luminous frosted pale ivory-aqua across face & torso
    c_ivory_hi   = hex_srgb("#EAFBF7")  # pale warm ivory-aqua (#EAFBF7 from brief!)
    c_mid_aqua   = hex_srgb("#7FD6DE")  # turning sideways (#7FD6DE from brief!)
    c_deep_teal  = hex_srgb("#4FB6C6")  # thin deeper teal silhouette band (#4FB6C6 from brief!)
    c_top_hi     = hex_srgb("#F4FEFC")  # soft upward highlight (crown, shoulders, hip-skirt shelf)
    c_down_cool  = hex_srgb("#5BC2D2")  # downward-facing cooler aqua
    c_belly_warm = hex_srgb("#F0FBF6")  # lighter, warmer ivory-aqua belly patch
    c_belly_rim  = hex_srgb("#FAFEFB")  # soft luminous feathered belly rim

    def ss(e0, e1, val):
        t = np.clip((val - e0) / (e1 - e0), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    # 1. Smooth 3D glass volume painted from exact surface normal (nx, ny, nz):
    # Broad luminous pale ivory-aqua face & center -> smooth aqua turn -> crisp thin deeper teal edge band!
    side = np.abs(nx)
    center_lit = (1.0 - ss(0.0, 0.52, side)) * 0.55
    t_aqua = ss(0.32, 0.80, side)
    t_teal = ss(0.76, 0.96, side)

    img = np.zeros((h, w, 3), dtype=np.float32)
    for c in range(3):
        base = c_core_pale[c] * (1.0 - center_lit) + c_ivory_hi[c] * center_lit
        col = base * (1.0 - t_aqua) + c_mid_aqua[c] * t_aqua
        col = col * (1.0 - t_teal * 0.92) + c_deep_teal[c] * (t_teal * 0.92)
        img[:, :, c] = col

    # Subtle bright icy glass reflection right at the extreme silhouette rim
    rim_glint = np.exp(-((side - 0.985) / 0.032) ** 2) * (0.30 + 0.55 * ss(-0.5, 0.7, nz))
    img = img * (1.0 - rim_glint[:, :, None] * 0.34) + c_ivory_hi[None, None, :] * (rim_glint[:, :, None] * 0.34)

    # 2. Upward-facing surfaces (top of head, shoulders, top of hip skirt) -> soft painterly white highlight
    up_hi = ss(0.28, 0.88, nz) * (0.34 + 0.24 * (1.0 - side))
    skirt_shelf = np.exp(-((pz + 0.30) / 0.24) ** 2) * ss(0.08, 0.52, nz) * 0.20
    up_total = np.clip(up_hi * 0.44 + skirt_shelf, 0.0, 0.42)[:, :, None]
    img = img * (1.0 - up_total) + c_top_hi[None, None, :] * up_total

    # 3. Downward-facing surfaces -> smooth cooler aqua (buttery smooth transition into feet, zero ankle dimples!)
    foot_zone = ss(-0.85, -1.28, pz)
    down_shade = ss(0.12, 0.82, -nz) * (0.42 * (1.0 - 0.82 * foot_zone))
    img = img * (1.0 - down_shade[:, :, None]) + c_down_cool[None, None, :] * down_shade[:, :, None]

    # Soft glowing icy tips on the two little feet (echoing owner's drawing!)
    foot_glow = ss(-1.26, -1.58, pz) * (0.38 + 0.42 * ss(-0.3, 0.7, -py))
    img = img * (1.0 - foot_glow[:, :, None] * 0.52) + c_ivory_hi[None, None, :] * (foot_glow[:, :, None] * 0.52)

    # 4. Lighter, warmer belly patch with a soft feathered edge + delicate lower contour shadow for 3D pillow feel
    du_b = u_grid / 0.52
    dv_b = (v_grid - 1.98) / 0.35
    r2_b = du_b * du_b + dv_b * dv_b
    front_mask = ss(0.15, 0.65, -ny)
    # Soft subtle aqua cradle shadow just around the belly patch so the lighter warm belly reads as 3D!
    belly_cradle = np.exp(-((np.sqrt(r2_b) - 1.12) / 0.24) ** 2) * front_mask * 0.24
    img = img * (1.0 - belly_cradle[:, :, None]) + c_mid_aqua[None, None, :] * belly_cradle[:, :, None]
    # Warm pale ivory-aqua belly fill + soft feathered luminous border
    belly_soft = np.exp(-r2_b * 1.45) * front_mask
    belly_edge = np.exp(-((np.sqrt(r2_b) - 0.90) / 0.16) ** 2) * front_mask * 0.26
    img = img * (1.0 - belly_soft[:, :, None] * 0.45) + c_belly_warm[None, None, :] * (belly_soft[:, :, None] * 0.45)
    img = img * (1.0 - belly_edge[:, :, None]) + c_belly_rim[None, None, :] * belly_edge[:, :, None]

    # 5. Subtle painterly organic brushwork variation (100% periodic in u_grid, zero seams!)
    swirl = (
        0.5
        + 0.26 * np.sin(u_grid * 2.0 + v_grid * 3.0)
        + 0.24 * np.cos(u_grid * 3.0 - v_grid * 2.5 + 1.1)
    )
    swirl = (swirl - 0.5) * 0.036 * np.sin(v_grid)
    img = np.clip(img + swirl[:, :, None], 0.0, 1.0)

    # 6. Glitter specks: ivory, warm honey-gold, turquoise — denser near feet, sparse on face, ZERO lines!
    c_speck_ivory = (1.0, 0.99, 0.94)
    c_speck_gold = (1.0, 0.78, 0.28)
    c_speck_gold_amber = (1.0, 0.64, 0.16)
    c_speck_turq = (0.55, 0.97, 1.0)

    rng = random.Random(7302)
    for _ in range(560):
        sx = rng.uniform(0.0, w)
        sy = rng.uniform(36, h - 36)
        u_s = sx / w
        v_s = sy / h
        if abs(u_s - 0.50) < 0.14 and 0.44 < v_s < 0.78:
            if rng.random() < 0.86:
                continue
        r = rng.choices([1.1, 1.8, 2.7, 3.8], weights=[54, 28, 13, 5])[0]
        col = rng.choices([c_speck_ivory, c_speck_gold, c_speck_turq], weights=[58, 28, 14])[0]
        draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.50, 0.96), sparkle=(r >= 3.3))

    # Warm honey-gold stardust band near lower skirt & feet (warm peach-gold tint avoids greenish shift on aqua!)
    gold_band = np.exp(-((v_1d[:, None] - 0.165) / 0.075) ** 2) * 0.16
    c_warm_dust = hex_srgb("#FFD685")
    img = img * (1.0 - gold_band[:, :, None]) + c_warm_dust[None, None, :] * gold_band[:, :, None]

    for _ in range(420):
        sx = rng.uniform(0.0, w)
        sy = rng.gauss(0.165 * h, 0.060 * h)
        if 16 < sy < h - 16:
            r = rng.choices([1.1, 1.9, 2.8, 3.9], weights=[46, 32, 16, 6])[0]
            col = rng.choices([c_speck_gold, c_speck_gold_amber, c_speck_ivory], weights=[48, 30, 22])[0]
            draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.58, 0.98), sparkle=(r >= 3.4))

    save_srgb_png(img, OUT / "LumiBodyColor.png")
    save_srgb_png(img, OUT / "LumiBodyColor_preview.png")


def generate_body_color2_texture():
    """FIX4: LumiBodyColor2.png (1024x1024) — pale frosted opalescent ivory-aqua glass (much paler & less saturated!).

    Exact FIX4 palette:
    - Large front & back areas: near-white warm ivory with a breath of aqua (#F2FCF9 to #DDF5F2)
    - Turn toward silhouette: soft pale aqua (#A9E4E6)
    - Thin rim band only: gentle medium aqua (#6CC4D2), NEVER dark teal
    - Gentler frosted-glass volume highlights (top of head & skirt, cooler pale underside)
    - Slightly warmer & brighter belly patch with soft feathered edge
    - Richer tiny ivory & warm-gold glitter everywhere + clearly visible gold dust band on lower quarter & feet
    - 100% periodic seam-free across back UV seam!
    """
    w, h = 1024, 1024
    u_1d = (np.arange(w, dtype=np.float32) + 0.5) / float(w)
    v_1d = (np.arange(h, dtype=np.float32) + 0.5) / float(h)
    u_angle_1d = invert_body_u_from_uv(u_1d)
    v_angle_1d = (1.0 - v_1d) * pi
    u_grid, v_grid = np.meshgrid(u_angle_1d, v_angle_1d)

    px, py, pz = eval_body_grid(u_grid, v_grid)
    nx, ny, nz = compute_body_normals_grid(u_grid, v_grid)

    c_ivory_hi   = hex_srgb("#EEFBF7")  # near-white warm ivory with breath of aqua (within #F2FCF9..#DDF5F2!)
    c_ivory_mid  = hex_srgb("#DDF5F2")  # soft pale ivory-aqua broad front/back transition
    c_pale_aqua  = hex_srgb("#A9E4E6")  # soft pale aqua turning toward silhouette
    c_rim_aqua   = hex_srgb("#6CC4D2")  # thin medium aqua rim band (NEVER dark teal!)
    c_top_hi     = hex_srgb("#F7FEFC")  # gentle frosted-glass upward highlight
    c_down_cool  = hex_srgb("#A6DFE8")  # gentle cooler pale aqua underside
    c_belly_warm = hex_srgb("#F8FDF7")  # warmer, brighter soft belly patch
    c_belly_rim  = hex_srgb("#FFFDF6")  # whisper-soft warm ivory belly feather

    def ss(e0, e1, val):
        t = np.clip((val - e0) / (e1 - e0), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    # 1. Broad near-white ivory-aqua core (#F2FCF9 -> #DDF5F2), turning softly to pale aqua (#A9E4E6),
    #    with ONLY a thin rim band reaching medium aqua (#6CC4D2)!
    side = np.abs(nx)
    t_mid  = ss(0.18, 0.56, side)
    t_pale = ss(0.44, 0.82, side)
    t_rim  = ss(0.78, 0.96, side)

    img = np.zeros((h, w, 3), dtype=np.float32)
    for c in range(3):
        col = c_ivory_hi[c] * (1.0 - t_mid) + c_ivory_mid[c] * t_mid
        col = col * (1.0 - t_pale) + c_pale_aqua[c] * t_pale
        col = col * (1.0 - t_rim * 0.90) + c_rim_aqua[c] * (t_rim * 0.90)
        img[:, :, c] = col

    # Whisper-soft frosty glass outer edge catchlight at extreme grazing angle
    rim_glint = np.exp(-((side - 0.990) / 0.024) ** 2) * (0.30 + 0.55 * ss(-0.5, 0.7, nz))
    img = img * (1.0 - rim_glint[:, :, None] * 0.38) + c_top_hi[None, None, :] * (rim_glint[:, :, None] * 0.38)

    # 2. Gentle frosted-glass upward highlights (top of head, shoulders, top of hip skirt)
    up_hi = ss(0.24, 0.88, nz) * (0.28 + 0.24 * (1.0 - side))
    skirt_shelf = np.exp(-((pz + 0.30) / 0.25) ** 2) * ss(0.08, 0.52, nz) * 0.20
    up_total = np.clip(up_hi * 0.40 + skirt_shelf, 0.0, 0.38)[:, :, None]
    img = img * (1.0 - up_total) + c_top_hi[None, None, :] * up_total

    # 3. Gentle cooler pale aqua underside (smoothly faded into feet -> zero dark dimples!)
    c_down_pale = hex_srgb("#B0E4EC")
    foot_zone = ss(-0.82, -1.26, pz)
    down_shade = ss(0.12, 0.82, -nz) * (0.32 * (1.0 - 0.82 * foot_zone))
    img = img * (1.0 - down_shade[:, :, None]) + c_down_pale[None, None, :] * down_shade[:, :, None]

    # Soft luminous frosted tips on the two little feet
    foot_glow = ss(-1.26, -1.58, pz) * (0.42 + 0.40 * ss(-0.3, 0.7, -py))
    img = img * (1.0 - foot_glow[:, :, None] * 0.48) + c_ivory_hi[None, None, :] * (foot_glow[:, :, None] * 0.48)

    # 4. Slightly warmer and brighter belly patch with a very soft feathered edge
    du_b = u_grid / 0.52
    dv_b = (v_grid - 1.98) / 0.35
    r2_b = du_b * du_b + dv_b * dv_b
    front_mask = ss(0.15, 0.65, -ny)
    belly_cradle = np.exp(-((np.sqrt(r2_b) - 1.12) / 0.25) ** 2) * front_mask * 0.14
    img = img * (1.0 - belly_cradle[:, :, None]) + c_pale_aqua[None, None, :] * belly_cradle[:, :, None]
    belly_soft = np.exp(-r2_b * 1.40) * front_mask
    belly_edge = np.exp(-((np.sqrt(r2_b) - 0.90) / 0.18) ** 2) * front_mask * 0.24
    img = img * (1.0 - belly_soft[:, :, None] * 0.50) + c_belly_warm[None, None, :] * (belly_soft[:, :, None] * 0.50)
    img = img * (1.0 - belly_edge[:, :, None]) + c_belly_rim[None, None, :] * belly_edge[:, :, None]

    # 5. Whisper-soft painterly frosted glass translucency mottling (100% periodic in u_grid, zero seams!)
    swirl = (
        0.5
        + 0.26 * np.sin(u_grid * 2.0 + v_grid * 3.0)
        + 0.24 * np.cos(u_grid * 3.0 - v_grid * 2.5 + 1.1)
    )
    swirl = (swirl - 0.5) * 0.022 * np.sin(v_grid)
    img = np.clip(img + swirl[:, :, None], 0.0, 1.0)

    # 6. Richer luminous glitter: sunlit champagne-gold & bright ivory specks (NEVER dark orange freckles!)
    c_speck_ivory = (1.0, 0.996, 0.97)
    c_speck_gold = (1.0, 0.87, 0.40)       # bright sunlit champagne gold!
    c_speck_gold_warm = (1.0, 0.78, 0.25)  # warm luminous honey gold!
    c_speck_turq = (0.72, 0.98, 1.0)

    rng = random.Random(7403)
    for _ in range(1150):
        sx = rng.uniform(0.0, w)
        sy = rng.uniform(24, h - 24)
        u_s = sx / w
        v_s = sy / h
        if abs(u_s - 0.50) < 0.13 and 0.45 < v_s < 0.76:
            if rng.random() < 0.80:
                continue
        r = rng.choices([1.0, 1.6, 2.5, 3.5], weights=[50, 30, 14, 6])[0]
        col = rng.choices([c_speck_ivory, c_speck_gold, c_speck_gold_warm, c_speck_turq], weights=[46, 32, 14, 8])[0]
        if col in (c_speck_gold, c_speck_gold_warm):
            draw_gold_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.62, 0.96), sparkle=(r >= 3.0))
        else:
            draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.62, 0.98), sparkle=(r >= 3.0))

    # Clearly visible luminous warm-gold dust band on the lower quarter & feet (bright champagne shimmer!)
    gold_band = np.exp(-((v_1d[:, None] - 0.145) / 0.090) ** 2) * 0.30
    c_warm_dust = hex_srgb("#FFEFB8")
    img = img * (1.0 - gold_band[:, :, None]) + c_warm_dust[None, None, :] * gold_band[:, :, None]

    for _ in range(900):
        sx = rng.uniform(0.0, w)
        sy = rng.gauss(0.150 * h, 0.070 * h)
        if 10 < sy < h - 10:
            r = rng.choices([1.0, 1.7, 2.7, 3.7], weights=[42, 33, 18, 7])[0]
            col = rng.choices([c_speck_gold, c_speck_gold_warm, c_speck_ivory], weights=[46, 32, 22])[0]
            if col == c_speck_ivory:
                draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.70, 0.98), sparkle=(r >= 3.1))
            else:
                draw_gold_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.72, 0.98), sparkle=(r >= 3.1))

    # IMPORTANT: bpy.data.images (8-bit default) stores sRGB directly — save directly so exact hex values match!
    save_rgba_png(img, OUT / "LumiBodyColor2.png")


def draw_gold_speck_periodic(img, cx, cy, radius, color_srgb, alpha=1.0, sparkle=False):
    """Alpha-over blend for warm gold specks so they glitter crisply even over pale near-white ivory glass!"""
    h, w, _ = img.shape
    r_pad = int(math.ceil(radius * (3.2 if sparkle else 2.6)))
    y0 = max(0, int(cy) - r_pad)
    y1 = min(h, int(cy) + r_pad + 1)
    if y0 >= y1:
        return
    xs_raw = np.arange(int(cx) - r_pad, int(cx) + r_pad + 1)
    xs_mod = xs_raw % w
    yy = np.arange(y0, y1)[:, None]
    dx = (xs_raw - cx)[None, :]
    dy = yy - cy
    d2 = dx * dx + dy * dy

    core = np.exp(-d2 / max(0.30, (radius * 0.58) ** 2))
    halo = 0.42 * np.exp(-d2 / max(1.0, (radius * 1.80) ** 2))
    g = core + halo
    if sparkle:
        sp_r = min(radius, 4.0)
        sp_h = np.exp(-(dy * dy) / max(0.28, (sp_r * 0.24) ** 2)) * np.exp(-(dx * dx) / max(1.0, (sp_r * 2.4) ** 2))
        sp_v = np.exp(-(dx * dx) / max(0.28, (sp_r * 0.24) ** 2)) * np.exp(-(dy * dy) / max(1.0, (sp_r * 2.6) ** 2))
        g += 0.60 * (sp_h + sp_v)
    a_mask = np.clip(g * alpha, 0.0, 1.0)[:, :, None]
    col = np.array(color_srgb, dtype=np.float32)[None, None, :]
    # Warm golden-white hot center inside each gold speck!
    hot = np.array([1.0, 0.95, 0.72], dtype=np.float32)[None, None, :]
    speck_col = col * (1.0 - core[:, :, None] * 0.45) + hot * (core[:, :, None] * 0.45)
    patch = img[y0:y1, xs_mod, :]
    img[y0:y1, xs_mod, :] = np.clip(patch * (1.0 - a_mask) + speck_col * a_mask, 0.0, 1.0)


def generate_ear_color_texture():
    """FIX3 #2: LumiEarColor.png (512x1024) — full-colour translucent teal glass ears with warm gold dust cloud."""
    w, h = 512, 1024
    yy, xx = np.mgrid[0:h, 0:w]
    u = (xx + 0.5) / float(w)
    v = (yy + 0.5) / float(h)

    c_base_teal = hex_srgb("#8FE0DC")  # light aqua-teal at base (#8FE0DC from brief!)
    c_tip_teal  = hex_srgb("#3E9FB0")  # medium sea-teal toward tip (#3E9FB0 from brief, NEVER navy/black!)
    c_pale_mid  = hex_srgb("#B8F2EE")  # slightly paler luminous centre
    c_rim_hi    = hex_srgb("#E6FEFB")  # brighter thin luminous glass rim
    # Warm golden-amber-peach cloud cancels teal's blue-green bias so it reads as TRUE WARM GOLD, not olive-green!
    c_gold_glow = hex_srgb("#FFC966")
    c_gold_core = hex_srgb("#FFE8A3")

    # 1. Smooth vertical aqua-teal -> medium teal gradient (base -> tip)
    t_vert = np.clip(v ** 0.90, 0.0, 1.0)
    img = np.zeros((h, w, 3), dtype=np.float32)
    for c in range(3):
        img[:, :, c] = c_base_teal[c] * (1.0 - t_vert) + c_tip_teal[c] * t_vert

    # 2. Slightly paler luminous translucent centre + ultra-soft painterly glass wall depth inside rim
    dist_rim = np.minimum(np.abs(u - 0.25), np.abs(u - 0.75))
    center_soft = (np.clip(dist_rim / 0.25, 0.0, 1.0) ** 1.30) * (np.sin(v * pi) ** 0.52)
    inner_depth = np.exp(-((dist_rim - 0.068) / 0.062) ** 2) * (0.30 + 0.70 * v)
    img = img * (1.0 - inner_depth[:, :, None] * 0.09)
    img = img * (1.0 - center_soft[:, :, None] * 0.28) + c_pale_mid[None, None, :] * (center_soft[:, :, None] * 0.28)

    # 3. Unified smooth bright thin rim along side edges & tip
    rim_side = np.exp(-((dist_rim) / 0.020) ** 2) * (0.30 + 0.70 * (np.sin(v * pi) ** 0.50))
    rim_tip = np.exp(-((v - 0.978) / 0.026) ** 2) * 0.88
    rim = np.maximum(rim_side * 0.88, rim_tip)[:, :, None]
    img = img * (1.0 - rim) + c_rim_hi[None, None, :] * rim

    # 4. Clearly visible WARM HONEY-GOLD DUST CLOUD in upper third (V ~ 0.64..0.90) + soft warm golden base kiss!
    swirl1 = 0.5 + 0.5 * np.sin(u * tau * 2.0 + v * 10.0)
    swirl2 = 0.5 + 0.5 * np.cos(u * tau * 3.0 - v * 7.5 + 0.7)
    front_bias = 0.54 + 0.46 * np.cos((u - 0.5) * tau)
    gold_upper = np.exp(-((v - 0.76) / 0.128) ** 2) * (0.50 + 0.32 * swirl1 + 0.18 * swirl2) * front_bias
    gold_base = np.exp(-((v - 0.13) / 0.095) ** 2) * 0.45 * front_bias
    g_outer = np.clip(gold_upper * 0.72 + gold_base * 0.45, 0.0, 0.82)[:, :, None]
    g_inner = np.clip((gold_upper ** 1.7) * 0.58, 0.0, 0.64)[:, :, None]
    img = img * (1.0 - g_outer) + c_gold_glow[None, None, :] * g_outer
    img = img * (1.0 - g_inner) + c_gold_core[None, None, :] * g_inner

    # 5. Dense tiny ivory star specks + rich sparkling warm honey-gold dust grains in upper third!
    c_ivory = (1.0, 0.99, 0.94)
    c_aqua_sp = (0.76, 0.99, 1.0)
    c_gold = (1.0, 0.80, 0.30)
    c_gold_warm = (1.0, 0.66, 0.16)
    rng = random.Random(8412)

    for _ in range(420):
        sx = rng.uniform(0.0, w)
        sy = rng.uniform(32, h - 28)
        r = rng.choices([1.1, 1.8, 2.7, 3.8], weights=[52, 28, 14, 6])[0]
        v_s = sy / h
        if v_s > 0.58:
            col = rng.choices([c_gold, c_ivory, c_gold_warm, c_aqua_sp], weights=[40, 34, 18, 8])[0]
        else:
            col = rng.choices([c_ivory, c_aqua_sp, c_gold], weights=[64, 24, 12])[0]
        draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.50, 0.98), sparkle=(r >= 3.3))

    # Dense glittering warm-gold stardust specks in upper third + base kiss!
    for _ in range(380):
        sx = rng.gauss(0.50 * w, 0.21 * w) % w
        sy = rng.gauss(0.76 * h, 0.092 * h)
        if 20 < sy < h - 20:
            r = rng.choices([1.0, 1.7, 2.7, 3.8], weights=[46, 32, 16, 6])[0]
            col = rng.choices([c_gold, c_gold_warm, c_ivory], weights=[46, 32, 22])[0]
            draw_painted_speck_periodic(img, sx, sy, r, col, alpha=rng.uniform(0.60, 0.99), sparkle=(r >= 3.3))

    save_srgb_png(img, OUT / "LumiEarColor.png")
    save_srgb_png(img, OUT / "LumiEarColor_preview.png")


def generate_ear_texture():
    """Generate LumiEarPaint.png (512x1024): night sky inside ear + rich visible gold dust cloud in upper third!"""
    w, h = 512, 1024
    img = np.zeros((h, w, 3), dtype=np.float32)
    yy, xx = np.mgrid[0:h, 0:w]
    u = xx / float(w)
    v = yy / float(h)

    # 1. Night-sky deep teal-to-indigo gradient
    r_grad = 0.015 * (1.0 - v) + 0.040 * (v ** 1.5)
    g_grad = 0.26 * ((1.0 - v) ** 1.15) + 0.042 * v
    b_grad = 0.28 * (1.0 - 0.30 * v) + 0.21 * (v ** 1.15)
    img[:, :, 0] += r_grad
    img[:, :, 1] += g_grad
    img[:, :, 2] += b_grad

    # 2. FIX1 #4: Rich, luminous WARM GOLD DUST CLOUD clearly visible in upper third (v ~ 0.64..0.92) + base shimmer
    swirl = 0.5 + 0.5 * np.sin(u * tau * 2.0 + v * 10.0)
    swirl2 = 0.5 + 0.5 * np.cos(u * tau * 3.0 - v * 7.0 + 0.8)
    front_weight = 0.45 + 0.55 * np.cos((u - 0.5) * tau)
    upper_gold = np.exp(-((v - 0.76) / 0.145) ** 2) * (0.45 + 0.35 * swirl + 0.20 * swirl2) * front_weight
    base_gold = np.exp(-((v - 0.15) / 0.105) ** 2) * (0.55 + 0.45 * np.cos((u - 0.5) * tau))
    gold_cloud = upper_gold * 1.15 + base_gold * 0.58
    img[:, :, 0] += gold_cloud * 1.00
    img[:, :, 1] += gold_cloud * 0.58
    img[:, :, 2] += gold_cloud * 0.10

    # 3. Delicate luminous thin turquoise-ivory rim
    rim_left = np.exp(-((u - 0.25) / 0.022) ** 2)
    rim_right = np.exp(-((u - 0.75) / 0.022) ** 2)
    rim_tip = np.exp(-((v - 0.965) / 0.032) ** 2)
    rim = np.clip((rim_left + rim_right) * (0.28 + 0.62 * np.sin(v * pi)) + rim_tip * 0.72, 0.0, 1.0)
    img[:, :, 0] += rim * 0.36
    img[:, :, 1] += rim * 0.68
    img[:, :, 2] += rim * 0.76

    # 4. Dense cosmic star specks + rich sparkling gold dust grains in upper third
    ivory = (1.0, 0.97, 0.86)
    gold = (1.0, 0.74, 0.20)
    warm_gold = (1.0, 0.62, 0.10)
    cyan = (0.55, 0.96, 1.0)
    rng = random.Random(9139)

    for _ in range(340):
        sx = rng.uniform(0.0, w)
        sy = rng.uniform(45, h - 35)
        r = rng.choices([1.2, 2.0, 3.2, 4.6], weights=[50, 28, 15, 7])[0]
        v_s = sy / h
        if v_s > 0.58 or v_s < 0.24:
            col = rng.choices([gold, warm_gold, ivory, cyan], weights=[40, 26, 24, 10])[0]
        else:
            col = rng.choices([ivory, cyan, gold], weights=[50, 32, 18])[0]
        draw_glow_dot_periodic(img, sx, sy, r, col, intensity=rng.uniform(0.42, 1.0), sparkle=(r >= 3.4))

    # Dense glittering gold stardust pocket concentrated in the upper third of the ear!
    for _ in range(280):
        sx = rng.gauss(0.50 * w, 0.19 * w) % w
        sy = rng.gauss(0.76 * h, 0.095 * h)
        if 20 < sy < h - 20:
            col = gold if rng.random() < 0.65 else warm_gold
            draw_glow_dot_periodic(img, sx, sy, rng.uniform(1.2, 3.0), col, intensity=rng.uniform(0.42, 0.98), sparkle=(rng.random() < 0.08))

    save_rgba_png(img, OUT / "LumiEarPaint.png")


# ---------------------------------------------------------------------------
# Export FBX & Clay Previews (exact ref_astral_clock.py FBX settings!)
# ---------------------------------------------------------------------------

def ensure_uvs_and_export(ob, has_custom_uv: bool, color, view_dir, clay_preview=True):
    scene = bpy.context.scene
    mat = bpy.data.materials.new(f"{ob.name}_Mat")
    mat.diffuse_color = (*color, 1.0)
    ob.data.materials.clear()
    ob.data.materials.append(mat)

    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)

    if not has_custom_uv and len(ob.data.uv_layers) == 0:
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(island_margin=0.002)
        bpy.ops.object.mode_set(mode="OBJECT")

    ob.data.calc_loop_triangles()
    tris = len(ob.data.loop_triangles)
    assert tris > 0, f"{ob.name} has 0 tris"
    assert len(ob.data.uv_layers) == 1, f"{ob.name} uv_layers={len(ob.data.uv_layers)}"
    assert len(ob.data.materials) == 1, f"{ob.name} materials={len(ob.data.materials)}"
    assert ob.location.length < 1e-6 and ob.rotation_euler.to_quaternion().angle < 1e-6 and tuple(ob.scale) == (1.0, 1.0, 1.0)

    bpy.ops.export_scene.fbx(
        filepath=str(OUT / f"{ob.name}.fbx"),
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
    size = upper - lower
    center = (lower + upper) * 0.5
    extent = max(size.x, size.y, size.z)

    print(
        f"{ob.name:16s}: {tris:4d} tris | size ({size.x:.3f}, {size.y:.3f}, {size.z:.3f}) | "
        f"bbox center ({center.x:.3f}, {center.y:.3f}, {center.z:.3f})"
    )

    if clay_preview:
        cam_data = bpy.data.cameras.new("ClayCam")
        cam_data.type = "ORTHO"
        cam_data.ortho_scale = extent * 1.45
        cam = bpy.data.objects.new("ClayCam", cam_data)
        scene.collection.objects.link(cam)
        cam.location = center + Vector(view_dir).normalized() * max(extent * 3.0, 2.0)
        cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.camera = cam

        scene.render.engine = "BLENDER_WORKBENCH"
        scene.view_settings.view_transform = "Standard"
        shading = scene.display.shading
        shading.light = "STUDIO"
        shading.color_type = "MATERIAL"
        shading.show_cavity = True
        shading.cavity_type = "BOTH"
        shading.background_type = "WORLD"
        scene.world.use_nodes = False
        scene.world.color = (0.019, 0.025, 0.051)
        scene.render.resolution_x = 1000
        scene.render.resolution_y = 700
        scene.render.resolution_percentage = 100
        scene.render.image_settings.file_format = "PNG"
        scene.render.filepath = str(OUT / f"{ob.name}_preview.png")
        bpy.ops.render.render(write_still=True)

        bpy.data.objects.remove(cam, do_unlink=True)
        bpy.data.cameras.remove(cam_data)

    return {
        "triangles": tris,
        "native_size": [round(size.x, 4), round(size.y, 4), round(size.z, 4)],
        "bbox_center": [round(center.x, 4), round(center.y, 4), round(center.z, 4)],
        "origin": [0.0, 0.0, 0.0],
    }


# ---------------------------------------------------------------------------
# Look Renders: Translucent Luminous Glass + Expressive Eyes + Gold Dust Particles
# ---------------------------------------------------------------------------

def make_jelly_skin_material(name: str, tex_path: Path | None, tint, rim_color, emission_strength=1.9, opacity=0.35):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.40

    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    transp.inputs["Color"].default_value = (
        0.56 + 0.44 * tint[0],
        0.56 + 0.44 * tint[1],
        0.56 + 0.44 * tint[2],
        1.0,
    )

    princ = nt.nodes.new("ShaderNodeBsdfPrincipled")
    princ.inputs["Base Color"].default_value = (*tint, 1.0)
    princ.inputs["Roughness"].default_value = 0.26
    if "Specular IOR Level" in princ.inputs:
        princ.inputs["Specular IOR Level"].default_value = 0.55
    if "Coat Weight" in princ.inputs:
        princ.inputs["Coat Weight"].default_value = 0.50
        princ.inputs["Coat Roughness"].default_value = 0.24
    if "Emission Color" in princ.inputs:
        princ.inputs["Emission Color"].default_value = (*tint, 1.0)
        princ.inputs["Emission Strength"].default_value = 0.38

    math_mul = nt.nodes.new("ShaderNodeMath")
    math_mul.operation = "MULTIPLY"
    math_mul.inputs[1].default_value = 0.52
    nt.links.new(lw.outputs["Facing"], math_mul.inputs[0])

    math_add = nt.nodes.new("ShaderNodeMath")
    math_add.operation = "ADD"
    math_add.use_clamp = True
    math_add.inputs[1].default_value = opacity * 0.68
    nt.links.new(math_mul.outputs["Value"], math_add.inputs[0])

    mix_glass = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(math_add.outputs["Value"], mix_glass.inputs["Fac"])
    nt.links.new(transp.outputs["BSDF"], mix_glass.inputs[1])
    nt.links.new(princ.outputs["BSDF"], mix_glass.inputs[2])

    rim_pow = nt.nodes.new("ShaderNodeMath")
    rim_pow.operation = "POWER"
    rim_pow.inputs[1].default_value = 2.4
    nt.links.new(lw.outputs["Facing"], rim_pow.inputs[0])

    rim_str = nt.nodes.new("ShaderNodeMath")
    rim_str.operation = "MULTIPLY"
    rim_str.inputs[1].default_value = 1.65
    nt.links.new(rim_pow.outputs["Value"], rim_str.inputs[0])

    rim_em = nt.nodes.new("ShaderNodeEmission")
    rim_em.inputs["Color"].default_value = (*rim_color, 1.0)
    nt.links.new(rim_str.outputs["Value"], rim_em.inputs["Strength"])

    add_rim = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(mix_glass.outputs["Shader"], add_rim.inputs[0])
    nt.links.new(rim_em.outputs["Emission"], add_rim.inputs[1])

    final_shader = add_rim.outputs["Shader"]

    if tex_path is not None and tex_path.exists():
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(str(tex_path), check_existing=True)
        tex.extension = "REPEAT"
        tex_em = nt.nodes.new("ShaderNodeEmission")
        tex_em.inputs["Strength"].default_value = emission_strength
        nt.links.new(tex.outputs["Color"], tex_em.inputs["Color"])

        add_tex = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(final_shader, add_tex.inputs[0])
        nt.links.new(tex_em.outputs["Emission"], add_tex.inputs[1])
        final_shader = add_tex.outputs["Shader"]

    nt.links.new(final_shader, out.inputs["Surface"])
    return mat


def make_emissive_inlay_material(
    name: str, color, strength=2.6, metallic_tint=False, front_only_glow=False, depth_soften=False
):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    if metallic_tint:
        princ = nt.nodes.new("ShaderNodeBsdfPrincipled")
        princ.inputs["Base Color"].default_value = (min(1.0, color[0] * 1.0), min(1.0, color[1] * 1.35), min(1.0, color[2] * 1.5), 1.0)
        princ.inputs["Metallic"].default_value = 0.88
        princ.inputs["Roughness"].default_value = 0.18
        if "Emission Color" in princ.inputs:
            princ.inputs["Emission Color"].default_value = (*color, 1.0)
            princ.inputs["Emission Strength"].default_value = strength
        front_shader = princ.outputs["BSDF"]
    else:
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Color"].default_value = (*color, 1.0)
        if depth_soften:
            # Softens inlays seen through two layers of translucent jelly (Transparent Depth >= 2)
            # so front constellations are 100% crisp while far-side constellations glow dreamily through the glass!
            lp = nt.nodes.new("ShaderNodeLightPath")
            gt_d = nt.nodes.new("ShaderNodeMath")
            gt_d.operation = "GREATER_THAN"
            gt_d.inputs[1].default_value = 1.5
            nt.links.new(lp.outputs["Transparent Depth"], gt_d.inputs[0])

            mix_str = nt.nodes.new("ShaderNodeMix")
            mix_str.data_type = "FLOAT"
            mix_str.inputs["A"].default_value = strength
            mix_str.inputs["B"].default_value = strength * 0.28
            nt.links.new(gt_d.outputs["Value"], mix_str.inputs["Factor"])
            nt.links.new(mix_str.outputs["Result"], em.inputs["Strength"])
        else:
            em.inputs["Strength"].default_value = strength
        front_shader = em.outputs["Emission"]

    if front_only_glow:
        geom = nt.nodes.new("ShaderNodeNewGeometry")
        sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(geom.outputs["Normal"], sep.inputs["Vector"])
        gt = nt.nodes.new("ShaderNodeMath")
        gt.operation = "GREATER_THAN"
        gt.inputs[1].default_value = -0.05
        nt.links.new(sep.outputs["Y"], gt.inputs[0])

        back_t = nt.nodes.new("ShaderNodeBsdfTransparent")
        back_t.inputs["Color"].default_value = (0.78, 0.92, 0.98, 1.0)
        mix = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(gt.outputs["Value"], mix.inputs["Fac"])
        nt.links.new(front_shader, mix.inputs[1])
        nt.links.new(back_t.outputs["BSDF"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    else:
        nt.links.new(front_shader, out.inputs["Surface"])
    return mat


def make_eye_base_material():
    """Soft glowing pale aqua-white eye with brighter Fresnel rim + clean back-cap transparency."""
    mat = bpy.data.materials.new("LookEyes")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (0.58, 0.94, 1.0, 1.0)
    ramp.color_ramp.elements[1].position = 0.78
    ramp.color_ramp.elements[1].color = (1.0, 0.99, 0.94, 1.0)
    nt.links.new(lw.outputs["Facing"], ramp.inputs["Fac"])

    em_str = nt.nodes.new("ShaderNodeMath")
    em_str.operation = "MULTIPLY_ADD"
    em_str.inputs[1].default_value = 1.65
    em_str.inputs[2].default_value = 1.55
    nt.links.new(lw.outputs["Facing"], em_str.inputs[0])

    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    nt.links.new(em_str.outputs["Value"], em.inputs["Strength"])

    geom = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geom.outputs["Normal"], sep.inputs["Vector"])
    gt = nt.nodes.new("ShaderNodeMath")
    gt.operation = "GREATER_THAN"
    gt.inputs[1].default_value = -0.05
    nt.links.new(sep.outputs["Y"], gt.inputs[0])

    back_t = nt.nodes.new("ShaderNodeBsdfTransparent")
    back_t.inputs["Color"].default_value = (0.76, 0.92, 0.98, 1.0)
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(gt.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(em.outputs["Emission"], mix.inputs[1])
    nt.links.new(back_t.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return mat


def make_eye_shade_material():
    """Deep luminous teal lower crescent giving the eyes a gentle soulful gaze."""
    mat = bpy.data.materials.new("LookEyeShade")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    princ = nt.nodes.new("ShaderNodeBsdfPrincipled")
    princ.inputs["Base Color"].default_value = (0.04, 0.42, 0.56, 1.0)
    princ.inputs["Roughness"].default_value = 0.30
    if "Emission Color" in princ.inputs:
        princ.inputs["Emission Color"].default_value = (0.05, 0.46, 0.62, 1.0)
        princ.inputs["Emission Strength"].default_value = 0.88

    geom = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geom.outputs["Normal"], sep.inputs["Vector"])
    gt = nt.nodes.new("ShaderNodeMath")
    gt.operation = "GREATER_THAN"
    gt.inputs[1].default_value = -0.05
    nt.links.new(sep.outputs["Y"], gt.inputs[0])

    back_t = nt.nodes.new("ShaderNodeBsdfTransparent")
    back_t.inputs["Color"].default_value = (0.76, 0.92, 0.98, 1.0)
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(gt.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(princ.outputs["BSDF"], mix.inputs[1])
    nt.links.new(back_t.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return mat


def setup_compositor_bloom(scene):
    ng = None
    try:
        ng = bpy.data.node_groups.new("LumiBloom", "CompositorNodeTree")
        ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        rl = ng.nodes.new("CompositorNodeRLayers")
        glare = ng.nodes.new("CompositorNodeGlare")
        out = ng.nodes.new("NodeGroupOutput")

        if "Type" in glare.inputs:
            glare.inputs["Type"].default_value = "Fog Glow"
        if "Quality" in glare.inputs:
            glare.inputs["Quality"].default_value = "High"
        if "Threshold" in glare.inputs:
            glare.inputs["Threshold"].default_value = 0.85
        if "Size" in glare.inputs:
            glare.inputs["Size"].default_value = 0.68
        if "Strength" in glare.inputs:
            glare.inputs["Strength"].default_value = 0.52
        if "Mix" in glare.inputs:
            glare.inputs["Mix"].default_value = 0.0

        ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
        ng.links.new(glare.outputs["Image"], out.inputs["Image"])
        scene.compositing_node_group = ng
        print("Compositor bloom wired successfully.")
    except Exception as exc:
        print(f"Compositor bloom fallback note: {exc}")
        scene.compositing_node_group = None
        if ng is not None:
            bpy.data.node_groups.remove(ng)


def spawn_look_particle_dust(scene, mat_gold_dust, mat_ivory_dust):
    """FIX1 #10: Look-renders-only silky fairy-fine gold dust at the feet + delicate drifting specks (NOT meshes!)."""
    rng = random.Random(2028)

    for pname, mat, count_feet, count_drift in (
        ("LookOnly_GoldDust", mat_gold_dust, 260, 48),
        ("LookOnly_IvorySpecks", mat_ivory_dust, 70, 32),
    ):
        verts, faces = [], []
        # Silky fine swirling golden stardust cloud around Lumi's feet (NO chunky hexagons!)
        for _ in range(count_feet):
            ang = rng.uniform(0.0, tau)
            rad = clamp(rng.gauss(1.08, 0.36), 0.25, 1.85)
            z = clamp(rng.gauss(-1.54, 0.22), -2.02, -0.98)
            pos = Vector((rad * cos(ang), rad * sin(ang), z))
            r_dot = rng.uniform(0.007, 0.017)
            vb, fb = make_uv_ellipsoid(pos, r_dot, r_dot, r_dot, seg_u=10, seg_v=5)
            append_component(verts, faces, vb, fb)

        # Delicate fine drifting specks around ears and outer orbits (kept clear of the close-up face!)
        for _ in range(count_drift):
            ang = rng.uniform(0.0, tau)
            rad = rng.uniform(1.55, 2.40)
            z = rng.uniform(-0.8, 3.25)
            pos = Vector((rad * cos(ang), rad * sin(ang), z))
            r_dot = rng.uniform(0.006, 0.015)
            vb, fb = make_uv_ellipsoid(pos, r_dot, r_dot, r_dot, seg_u=10, seg_v=5)
            append_component(verts, faces, vb, fb)

        data = bpy.data.meshes.new(pname)
        data.from_pydata(verts, [], faces)
        for p in data.polygons:
            p.use_smooth = True
        data.materials.append(mat)
        ob = bpy.data.objects.new(pname, data)
        scene.collection.objects.link(ob)


def make_reference_figure():
    mat = bpy.data.materials.new("GreyFigure")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (0.28, 0.30, 0.36, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.75

    parts = [
        ("Legs", (0.0, 0.0, 1.0), (0.95, 0.50, 2.0)),
        ("Torso", (0.0, 0.0, 3.0), (1.05, 0.55, 2.0)),
        ("ArmL", (-0.78, 0.0, 3.0), (0.45, 0.48, 1.95)),
        ("ArmR", (0.78, 0.0, 3.0), (0.45, 0.48, 1.95)),
        ("Head", (0.0, 0.0, 4.5), (0.95, 0.95, 1.0)),
    ]
    objs = []
    base_offset = Vector((-3.6, 0.2, -2.2))
    for pname, loc, dim in parts:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=base_offset + Vector(loc))
        o = bpy.context.active_object
        o.name = f"RefFig_{pname}"
        o.scale = Vector(dim)
        o.data.materials.append(mat)
        objs.append(o)
    return objs


def render_look_shots(meshes: dict[str, bpy.types.Mesh], placements: dict, only_fine_front: bool = False):
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Materials (translucent jelly at ~40% opacity softens far-back inlays naturally while front stays crisp!)
    mat_body = make_jelly_skin_material(
        "LookBody", OUT / "LumiBodyPaint.png",
        tint=(0.24, 0.75, 0.92), rim_color=(0.68, 0.96, 1.0),
        emission_strength=1.78, opacity=0.40,
    )
    mat_ear = make_jelly_skin_material(
        "LookEar", OUT / "LumiEarPaint.png",
        tint=(0.04, 0.36, 0.52), rim_color=(0.45, 0.93, 0.99),
        emission_strength=2.05, opacity=0.40,
    )
    mat_arm = make_jelly_skin_material(
        "LookArm", None,
        tint=(0.26, 0.77, 0.94), rim_color=(0.74, 0.96, 1.0),
        emission_strength=1.05, opacity=0.36,
    )
    mat_ivory = make_emissive_inlay_material("LookIvory", (1.0, 0.94, 0.76), strength=2.70, depth_soften=True)
    mat_ear_inlay = make_emissive_inlay_material("LookEarInlay", (0.76, 0.96, 1.0), strength=2.0)
    mat_eyes = make_eye_base_material()
    mat_eye_shade = make_eye_shade_material()
    mat_eye_shine = make_emissive_inlay_material("LookEyeShine", (1.0, 0.99, 0.95), strength=3.9, front_only_glow=True)
    mat_rose = make_emissive_inlay_material("LookRose", (1.0, 0.24, 0.42), strength=2.0, front_only_glow=True)
    mat_gold = make_emissive_inlay_material("LookGold", (1.0, 0.42, 0.03), strength=1.85, metallic_tint=True)
    mat_gold_bright = make_emissive_inlay_material("LookGoldBright", (1.0, 0.52, 0.05), strength=2.55, metallic_tint=True)
    mat_turq = make_emissive_inlay_material("LookTurquoise", (0.08, 0.86, 0.98), strength=2.45)
    mat_heart = make_emissive_inlay_material("LookHeart", (1.0, 0.54, 0.07), strength=1.80, metallic_tint=True)
    mat_gold_dust = make_emissive_inlay_material("LookGoldDust", (1.0, 0.64, 0.14), strength=3.4)
    mat_ivory_dust = make_emissive_inlay_material("LookIvoryDust", (0.95, 0.98, 1.0), strength=3.0)

    def spawn(key, name, mat, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        data = meshes[key].copy()
        data.materials.clear()
        data.materials.append(mat)
        ob = bpy.data.objects.new(name, data)
        ob.location = Vector(loc)
        ob.rotation_euler = Euler(rot, "XYZ")
        ob.scale = Vector(scale)
        scene.collection.objects.link(ob)
        return ob

    # In-place pieces
    spawn("LumiBody", "Inst_Body", mat_body)
    spawn("LumiBodyInlay", "Inst_BodyInlay", mat_ivory)
    spawn("LumiEyeShade", "Inst_EyeShade", mat_eye_shade)
    spawn("LumiEyeShine", "Inst_EyeShine", mat_eye_shine)
    spawn("LumiCheeks", "Inst_Cheeks", mat_rose)
    spawn("LumiJewels", "Inst_Jewels", mat_gold)

    # Placed pieces
    p = placements
    spawn("LumiEyes", "Inst_Eyes", mat_eyes, loc=p["LumiEyes"]["position"], rot=p["LumiEyes"]["rotation_rad"])
    spawn("LumiHeart", "Inst_Heart", mat_heart, loc=p["LumiHeart"]["position"], rot=p["LumiHeart"]["rotation_rad"])

    if only_fine_front and "LumiEarLeft" in meshes and "LumiEarInlayLeft" in meshes:
        ep_r = p["LumiEar"]["right"]
        spawn("LumiEar", "Inst_Ear_right", mat_ear, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        spawn("LumiEarInlay", "Inst_EarInlay_right", mat_ear_inlay, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        ep_l = p["LumiEarLeft"]
        spawn("LumiEarLeft", "Inst_Ear_left", mat_ear, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
        spawn("LumiEarInlayLeft", "Inst_EarInlay_left", mat_ear_inlay, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
    else:
        for side_key in ("right", "left"):
            ep = p["LumiEar"][side_key]
            spawn("LumiEar", f"Inst_Ear_{side_key}", mat_ear, loc=ep["position"], rot=ep["rotation_rad"], scale=ep["scale"])
            spawn("LumiEarInlay", f"Inst_EarInlay_{side_key}", mat_ear_inlay, loc=ep["position"], rot=ep["rotation_rad"], scale=ep["scale"])

    er = p["LumiEarRing"]
    spawn("LumiEarRing", "Inst_EarRing", mat_gold, loc=er["position"], rot=er["rotation_rad"])

    for side_key in ("right", "left"):
        ap = p["LumiArm"][side_key]
        spawn("LumiArm", f"Inst_Arm_{side_key}", mat_arm, loc=ap["position"], rot=ap["rotation_rad"], scale=ap["scale"])

    # Two tilted orbit rings at radius 2.1 (gold & turquoise)
    o_gold = p["LumiOrbit"]["gold"]
    o_turq = p["LumiOrbit"]["turquoise"]
    orbit_key = "LumiOrbitFine" if (only_fine_front and "LumiOrbitFine" in meshes) else "LumiOrbit"
    spawn(orbit_key, "Inst_Orbit_Gold", mat_gold, loc=o_gold["position"], rot=o_gold["rotation_rad"], scale=[o_gold["scale"]] * 3)
    spawn(orbit_key, "Inst_Orbit_Turq", mat_turq, loc=o_turq["position"], rot=o_turq["rotation_rad"], scale=[o_turq["scale"]] * 3)

    # Riding stars on each orbit ring (crisp 5-pt gold stars & 4-pt turquoise/ivory stars!)
    for idx, (orb, ang, star_key, mat, s_sz) in enumerate([
        (o_gold, -0.22, "LumiStarFive", mat_gold_bright, 0.38),
        (o_gold, pi - 0.18, "LumiStarFive", mat_gold_bright, 0.34),
        (o_turq, pi + 0.25, "LumiStarFour", mat_turq, 0.38),
        (o_turq, 0.32, "LumiStarFour", mat_ivory, 0.34),
    ]):
        rm = Euler(orb["rotation_rad"], "XYZ").to_matrix()
        spos = Vector(orb["position"]) + rm @ (Vector((cos(ang), sin(ang), 0.0)) * orb["scale"])
        spawn(star_key, f"Inst_OrbitStar_{idx}", mat, loc=spos, rot=(0, 0, 0.15 * idx), scale=(s_sz, s_sz, s_sz))

    # Four loose floating stars around Lumi
    loose_stars = [
        ("LumiStarFour", mat_ivory, (-1.85, -0.35, 1.55), (0.0, 0.0, 0.12), 0.44),
        ("LumiStarFive", mat_gold_bright, (1.88, -0.20, 1.15), (0.08, -0.12, -0.10), 0.36),
        ("LumiStarFive", mat_gold_bright, (-2.05, 0.10, 0.25), (-0.08, 0.12, 0.18), 0.34),
        ("LumiStarFour", mat_turq, (1.92, -0.30, -0.45), (0.05, 0.10, -0.18), 0.38),
    ]
    for idx, (skey, mat, loc, rot, sc) in enumerate(loose_stars):
        spawn(skey, f"Inst_LooseStar_{idx}", mat, loc=loc, rot=rot, scale=(sc, sc, sc))

    # Look-render-only gold dust cloud at the feet + drifting stardust specks (FIX1 #10)
    spawn_look_particle_dust(scene, mat_gold_dust, mat_ivory_dust)

    # World: night-blue #0B0C22
    scene.world.use_nodes = True
    wnt = scene.world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    wbg = wnt.nodes.new("ShaderNodeBackground")
    wbg.inputs["Color"].default_value = (0.0036, 0.0040, 0.0165, 1.0)
    wbg.inputs["Strength"].default_value = 1.0
    wnt.links.new(wbg.outputs["Background"], wout.inputs["Surface"])

    # Soft DISK studio lighting centered over the brow/front so glossy reflections wrap seamlessly
    # with ZERO dark vertical gap down the center of the face!
    lights = [
        ("KeySoft", "AREA", (0.8, -6.2, 4.4), 195.0, (0.86, 0.95, 1.0), 5.2),
        ("RimBack", "AREA", (-3.2, 4.6, 3.8), 165.0, (0.58, 0.90, 1.0), 4.2),
        ("WarmUnder", "AREA", (0.0, -3.5, -3.4), 70.0, (1.0, 0.80, 0.45), 3.6),
    ]
    for lname, ltype, loc, energy, col, sz in lights:
        ld = bpy.data.lights.new(lname, type=ltype)
        ld.energy = energy
        ld.color = col
        ld.shape = "DISK"
        ld.size = sz
        lo = bpy.data.objects.new(lname, ld)
        lo.location = Vector(loc)
        lo.rotation_euler = (Vector((0, 0, 0.35)) - lo.location).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(lo)

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 72
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 8
    scene.cycles.transparent_max_bounces = 12
    scene.cycles.transmission_bounces = 6
    scene.view_settings.view_transform = "AgX"
    try:
        scene.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    scene.view_settings.exposure = 0.05

    setup_compositor_bloom(scene)

    cam_data = bpy.data.cameras.new("LookCam")
    cam_data.lens = 50.0
    cam = bpy.data.objects.new("LookCam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    def render_shot(filename, cam_loc, target, lens=50.0, res=(900, 1050)):
        cam_data.lens = lens
        cam.location = Vector(cam_loc)
        cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.resolution_x = res[0]
        scene.render.resolution_y = res[1]
        scene.render.resolution_percentage = 100
        scene.render.image_settings.file_format = "PNG"
        scene.render.filepath = str(OUT / filename)
        bpy.ops.render.render(write_still=True)

    if only_fine_front:
        render_shot("LumiLookFine_preview.png", (0.0, -8.8, 1.25), (0.0, 0.0, 0.45), lens=50.0, res=(900, 1050))
        return

    render_shot("LumiLookFront_preview.png", (0.0, -8.8, 1.25), (0.0, 0.0, 0.45), lens=50.0, res=(900, 1050))
    render_shot("LumiLookThreeQuarter_preview.png", (5.8, -7.0, 1.55), (0.0, 0.0, 0.45), lens=50.0, res=(900, 1050))
    render_shot("LumiLookBack_preview.png", (0.3, 8.8, 1.25), (0.0, 0.0, 0.45), lens=50.0, res=(900, 1050))
    render_shot("LumiLookFace_preview.png", (0.0, -4.5, 1.10), (0.0, -0.3, 0.68), lens=62.0, res=(900, 900))

    ref_objs = make_reference_figure()
    render_shot("LumiLookFar_preview.png", (-1.8, -22.0, 2.2), (-1.6, 0.0, 0.5), lens=45.0, res=(1100, 800))
    for o in ref_objs:
        bpy.data.objects.remove(o, do_unlink=True)


# ---------------------------------------------------------------------------
# Main Build Pipeline
# ---------------------------------------------------------------------------

def main():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build all 15 meshes (13 original + LumiEyeShine + LumiEyeShade)
    body_ob = build_lumi_body()
    body_inlay_ob = build_lumi_body_inlay()
    heart_ob = build_lumi_heart()
    eyes_ob, eye_origin = build_lumi_eyes()
    eye_shade_ob = build_lumi_eye_shade()
    eye_shine_ob = build_lumi_eye_shine()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_ob = build_lumi_orbit()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Generate both celestial textures (100% periodic & seam-free!)
    generate_body_texture()
    generate_ear_texture()

    # Placements for non-in-place pieces
    ear_base_r = body_point(0.54, 0.42) + Vector((0.02, 0.02, -0.07))
    ear_base_l = Vector((-ear_base_r.x, ear_base_r.y, ear_base_r.z))
    ear_lean_y = math.radians(13.5)
    ear_tilt_x = math.radians(-5.0)

    left_ear_rot = Euler((ear_tilt_x, -ear_lean_y, 0.0), "XYZ")
    ear_ring_local_z = 0.50
    ear_ring_pos = ear_base_l + (left_ear_rot.to_matrix() @ Vector((0.0, 0.0, ear_ring_local_z)))
    ear_ring_rot = (ear_tilt_x, -ear_lean_y, 0.0)

    # Bigger rounder arms mounted clearly on the pear hip/waist flanks so they stand out!
    arm_r_pos = body_point(1.36, 1.72) + Vector((-0.08, 0.02, 0.04))
    arm_l_pos = Vector((-arm_r_pos.x, arm_r_pos.y, arm_r_pos.z))

    heart_pos = Vector((0.0, 0.14, -0.58))

    placements = {
        "LumiEyes": {
            "position": [round(eye_origin.x, 4), round(eye_origin.y, 4), round(eye_origin.z, 4)],
            "rotation_rad": [0.0, 0.0, 0.0],
            "rotation_deg": [0.0, 0.0, 0.0],
            "note": "Origin at centre between the eyes for vertical blink squash",
        },
        "LumiHeart": {
            "position": [round(heart_pos.x, 4), round(heart_pos.y, 4), round(heart_pos.z, 4)],
            "rotation_rad": [0.0, 0.0, 0.0],
            "rotation_deg": [0.0, 0.0, 0.0],
        },
        "LumiEar": {
            "right": {
                "position": [round(ear_base_r.x, 4), round(ear_base_r.y, 4), round(ear_base_r.z, 4)],
                "rotation_rad": [round(ear_tilt_x, 4), round(ear_lean_y, 4), 0.0],
                "rotation_deg": [round(math.degrees(ear_tilt_x), 2), round(math.degrees(ear_lean_y), 2), 0.0],
                "scale": [1.0, 1.0, 1.0],
            },
            "left": {
                "position": [round(ear_base_l.x, 4), round(ear_base_l.y, 4), round(ear_base_l.z, 4)],
                "rotation_rad": [round(ear_tilt_x, 4), round(-ear_lean_y, 4), 0.0],
                "rotation_deg": [round(math.degrees(ear_tilt_x), 2), round(math.degrees(-ear_lean_y), 2), 0.0],
                "scale": [-1.0, 1.0, 1.0],
            },
        },
        "LumiEarInlay": {
            "note": "Uses identical transforms to LumiEar (right and mirrored left)",
        },
        "LumiEarRing": {
            "position": [round(ear_ring_pos.x, 4), round(ear_ring_pos.y, 4), round(ear_ring_pos.z, 4)],
            "rotation_rad": [round(ear_ring_rot[0], 4), round(ear_ring_rot[1], 4), round(ear_ring_rot[2], 4)],
            "rotation_deg": [round(math.degrees(ear_ring_rot[0]), 2), round(math.degrees(ear_ring_rot[1]), 2), 0.0],
            "attached_to": "left ear at 1/3 height",
        },
        "LumiArm": {
            "right": {
                "position": [round(arm_r_pos.x, 4), round(arm_r_pos.y, 4), round(arm_r_pos.z, 4)],
                "rotation_rad": [0.0, 0.0, 0.0],
                "rotation_deg": [0.0, 0.0, 0.0],
                "scale": [1.0, 1.0, 1.0],
            },
            "left": {
                "position": [round(arm_l_pos.x, 4), round(arm_l_pos.y, 4), round(arm_l_pos.z, 4)],
                "rotation_rad": [0.0, 0.0, 0.0],
                "rotation_deg": [0.0, 0.0, 0.0],
                "scale": [-1.0, 1.0, 1.0],
            },
        },
        "LumiOrbit": {
            "gold": {
                "position": [0.0, 0.0, 0.05],
                "rotation_rad": [round(math.radians(26.0), 4), round(math.radians(32.0), 4), round(math.radians(12.0), 4)],
                "rotation_deg": [26.0, 32.0, 12.0],
                "scale": 2.1,
            },
            "turquoise": {
                "position": [0.0, 0.0, 0.05],
                "rotation_rad": [round(math.radians(34.0), 4), round(math.radians(-30.0), 4), round(math.radians(-16.0), 4)],
                "rotation_deg": [34.0, -30.0, -16.0],
                "scale": 2.1,
            },
        },
    }

    skin_col = (0.36, 0.62, 0.68)
    inlay_col = (0.94, 0.72, 0.22)
    teal_col = (0.12, 0.44, 0.54)
    rose_col = (0.92, 0.50, 0.62)

    pieces = [
        (body_ob, True, skin_col, (0.35, -1.0, 0.22)),
        (body_inlay_ob, False, inlay_col, (0.35, -1.0, 0.22)),
        (heart_ob, False, inlay_col, (0.30, -1.0, 0.30)),
        (eyes_ob, False, inlay_col, (0.20, -1.0, 0.15)),
        (eye_shade_ob, False, teal_col, (0.20, -1.0, 0.15)),
        (eye_shine_ob, False, inlay_col, (0.20, -1.0, 0.15)),
        (cheeks_ob, False, rose_col, (0.20, -1.0, 0.15)),
        (ear_ob, True, skin_col, (0.35, -1.0, 0.18)),
        (ear_inlay_ob, False, inlay_col, (0.35, -1.0, 0.18)),
        (arm_ob, True, skin_col, (0.45, -1.0, 0.25)),
        (jewels_ob, False, inlay_col, (0.25, -1.0, 0.45)),
        (ear_ring_ob, False, inlay_col, (0.35, -1.0, 0.35)),
        (orbit_ob, False, inlay_col, (0.30, -0.70, 0.85)),
        (star4_ob, False, inlay_col, (0.32, -1.0, 0.20)),
        (star5_ob, False, inlay_col, (0.32, -1.0, 0.20)),
    ]

    for ob, *_ in pieces:
        ob.hide_render = True

    metrics_meshes = {}
    saved_mesh_data = {}
    total_tris = 0

    for ob, has_uv, col, vdir in pieces:
        ob.hide_render = False
        info = ensure_uvs_and_export(ob, has_uv, col, vdir, clay_preview=True)
        ob.hide_render = True
        metrics_meshes[ob.name] = info
        saved_mesh_data[ob.name] = ob.data.copy()
        total_tris += info["triangles"]

    print(f"TOTAL UNIQUE TRIANGLES: {total_tris}")
    assert metrics_meshes["LumiBody"]["triangles"] < 3500
    assert metrics_meshes["LumiBodyInlay"]["triangles"] < 3000
    assert metrics_meshes["LumiEyeShade"]["triangles"] < 300, f"LumiEyeShade tris: {metrics_meshes['LumiEyeShade']['triangles']}"
    assert metrics_meshes["LumiEyeShine"]["triangles"] < 300, f"LumiEyeShine tris: {metrics_meshes['LumiEyeShine']['triangles']}"
    for k, v in metrics_meshes.items():
        if k not in ("LumiBody", "LumiBodyInlay"):
            assert v["triangles"] < 1200, f"{k} exceeded 1200 tris: {v['triangles']}"
    assert total_tris < 12000, f"Total triangles {total_tris} >= 12000"

    metrics = {
        "total_triangles": total_tris,
        "meshes": metrics_meshes,
        "placements": placements,
        "textures": {
            "LumiBodyPaint.png": [1024, 1024],
            "LumiEarPaint.png": [512, 1024],
        },
    }
    (OUT / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    render_look_shots(saved_mesh_data, placements)
    print("Round build complete!")


def run_fix2():
    """Export ONLY the 3 new FIX2 pieces + their previews + LumiLookFine_preview.png + metrics.json update.

    Does NOT overwrite or modify any existing FBX, texture, or preview file.
    """
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build base meshes in memory only (needed for mirroring LumiEar/LumiEarInlay and for LumiLookFine_preview)
    body_ob = build_lumi_body()
    body_inlay_ob = build_lumi_body_inlay()
    heart_ob = build_lumi_heart()
    eyes_ob, _ = build_lumi_eyes()
    eye_shade_ob = build_lumi_eye_shade()
    eye_shine_ob = build_lumi_eye_shine()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Build the 3 new FIX2 pieces
    orbit_fine_ob = build_lumi_orbit_fine()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")

    all_scene_obs = [
        body_ob, body_inlay_ob, heart_ob, eyes_ob, eye_shade_ob, eye_shine_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, arm_ob, jewels_ob, ear_ring_ob,
        star4_ob, star5_ob, orbit_fine_ob, ear_left_ob, ear_inlay_left_ob,
    ]
    for ob in all_scene_obs:
        ob.hide_render = True

    skin_col = (0.36, 0.62, 0.68)
    inlay_col = (0.94, 0.72, 0.22)

    new_pieces = [
        (orbit_fine_ob, False, inlay_col, (0.30, -0.70, 0.85)),
        (ear_left_ob, True, skin_col, (-0.35, -1.0, 0.18)),
        (ear_inlay_left_ob, False, inlay_col, (-0.35, -1.0, 0.18)),
    ]

    new_metrics = {}
    for ob, has_uv, col, vdir in new_pieces:
        ob.hide_render = False
        info = ensure_uvs_and_export(ob, has_uv, col, vdir, clay_preview=True)
        ob.hide_render = True
        new_metrics[ob.name] = info

    assert new_metrics["LumiOrbitFine"]["triangles"] < 1200, f"LumiOrbitFine tris: {new_metrics['LumiOrbitFine']['triangles']}"

    # Update metrics.json preserving all existing entries intact
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    assert new_metrics["LumiEarLeft"]["triangles"] == metrics["meshes"]["LumiEar"]["triangles"]
    assert new_metrics["LumiEarInlayLeft"]["triangles"] == metrics["meshes"]["LumiEarInlay"]["triangles"]

    metrics["meshes"]["LumiOrbitFine"] = new_metrics["LumiOrbitFine"]
    metrics["meshes"]["LumiEarLeft"] = new_metrics["LumiEarLeft"]
    metrics["meshes"]["LumiEarInlayLeft"] = new_metrics["LumiEarInlayLeft"]

    left_ear_src = metrics["placements"]["LumiEar"]["left"]
    metrics["placements"]["LumiEarLeft"] = {
        "position": list(left_ear_src["position"]),
        "rotation_rad": list(left_ear_src["rotation_rad"]),
        "rotation_deg": list(left_ear_src["rotation_deg"]),
        "scale": [1.0, 1.0, 1.0],
    }
    metrics["placements"]["LumiEarInlayLeft"] = {
        "position": list(left_ear_src["position"]),
        "rotation_rad": list(left_ear_src["rotation_rad"]),
        "rotation_deg": list(left_ear_src["rotation_deg"]),
        "scale": [1.0, 1.0, 1.0],
        "note": "Uses identical transform to LumiEarLeft",
    }
    metrics["placements"]["LumiOrbitFine"] = {
        "note": "Drop-in replacement for LumiOrbit using the exact same gold and turquoise placements",
    }
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    # Render front look preview using the two fine rings and true left ear (scale [1,1,1])
    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}
    render_look_shots(saved_mesh_data, metrics["placements"], only_fine_front=True)
    print("FIX2 export and look render complete!")


def make_flat_game_skin_material(name: str, tex_path: Path | None, fallback_srgb=(0.68, 0.90, 0.93), alpha=0.90, em_strength=0.60):
    """FIX3 game-like flat material: painted colour texture as base colour AND emission 0.6, alpha 0.9.

    NO transmission, NO refraction, NO glossy highlights, NO Fresnel cheat!
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    princ = nt.nodes.new("ShaderNodeBsdfPrincipled")
    princ.inputs["Roughness"].default_value = 1.0
    if "Specular IOR Level" in princ.inputs:
        princ.inputs["Specular IOR Level"].default_value = 0.0
    if "Coat Weight" in princ.inputs:
        princ.inputs["Coat Weight"].default_value = 0.0
    if "Transmission Weight" in princ.inputs:
        princ.inputs["Transmission Weight"].default_value = 0.0
    if "Emission Strength" in princ.inputs:
        princ.inputs["Emission Strength"].default_value = em_strength

    if tex_path is not None and tex_path.exists():
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(str(tex_path), check_existing=False)
        tex.extension = "REPEAT"
        nt.links.new(tex.outputs["Color"], princ.inputs["Base Color"])
        if "Emission Color" in princ.inputs:
            nt.links.new(tex.outputs["Color"], princ.inputs["Emission Color"])
    else:
        lin = srgb_to_linear(np.array(fallback_srgb, dtype=np.float32))
        col4 = (float(lin[0]), float(lin[1]), float(lin[2]), 1.0)
        princ.inputs["Base Color"].default_value = col4
        if "Emission Color" in princ.inputs:
            princ.inputs["Emission Color"].default_value = col4

    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    transp.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)

    mix = nt.nodes.new("ShaderNodeMixShader")
    mix.inputs["Fac"].default_value = alpha
    nt.links.new(transp.outputs["BSDF"], mix.inputs[1])
    nt.links.new(princ.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return mat


def make_flat_game_emissive(name: str, hex_col: str, strength: float = 1.0):
    """Flat Roblox-style Neon/emissive inlay material (no bloom, exact sRGB color)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    lin = srgb_to_linear(hex_srgb(hex_col))
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (float(lin[0]), float(lin[1]), float(lin[2]), 1.0)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def render_look_painted_triptych(
    meshes: dict[str, bpy.types.Mesh],
    placements: dict,
    body_tex_name: str = "LumiBodyColor.png",
    out_name: str = "LumiLookPainted_preview.png",
    arm_srgb=(0.56, 0.85, 0.90),
):
    """FIX3/FIX4: Flat game-like Front + Three-Quarter + Back side-by-side render (NO glass/refraction/gloss/bloom)."""
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Disable compositor bloom completely!
    scene.compositing_node_group = None

    mat_body = make_flat_game_skin_material("FlatBody", OUT / body_tex_name, alpha=0.90, em_strength=0.60)
    mat_ear = make_flat_game_skin_material("FlatEar", OUT / "LumiEarColor.png", alpha=0.90, em_strength=0.60)
    mat_arm = make_flat_game_skin_material("FlatArm", None, fallback_srgb=arm_srgb, alpha=0.90, em_strength=0.60)
    mat_ivory = make_flat_game_emissive("FlatIvory", "#FFFBF0", strength=1.0)
    mat_ear_inlay = make_flat_game_emissive("FlatEarInlay", "#E0FCFA", strength=0.95)
    mat_gold = make_flat_game_emissive("FlatGold", "#F5C443", strength=1.0)
    mat_turq = make_flat_game_emissive("FlatTurq", "#58E6F5", strength=1.0)
    mat_eyes = make_flat_game_emissive("FlatEyes", "#DDF9FC", strength=0.95)
    mat_eye_shade = make_flat_game_emissive("FlatEyeShade", "#48A6BC", strength=0.85)
    mat_eye_shine = make_flat_game_emissive("FlatEyeShine", "#FFFFFF", strength=1.05)
    mat_rose = make_flat_game_emissive("FlatRose", "#FFA3BA", strength=0.95)
    mat_heart = make_flat_game_emissive("FlatHeart", "#FFE074", strength=1.0)

    def spawn_companion_at(offset_x: float, yaw_deg: float, tag: str):
        parent = bpy.data.objects.new(f"Root_{tag}", None)
        parent.location = Vector((offset_x, 0.0, 0.0))
        parent.rotation_euler = Euler((0.0, 0.0, math.radians(yaw_deg)), "XYZ")
        scene.collection.objects.link(parent)

        def sp(key, name, mat, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
            data = meshes[key].copy()
            data.materials.clear()
            data.materials.append(mat)
            ob = bpy.data.objects.new(f"{tag}_{name}", data)
            ob.parent = parent
            ob.location = Vector(loc)
            ob.rotation_euler = Euler(rot, "XYZ")
            ob.scale = Vector(scale)
            scene.collection.objects.link(ob)
            return ob

        p = placements
        sp("LumiBody", "Body", mat_body)
        sp("LumiBodyInlay2", "Inlay2", mat_ivory)
        sp("LumiEyeShade", "EyeShade", mat_eye_shade)
        sp("LumiEyeShine", "EyeShine", mat_eye_shine)
        sp("LumiCheeks", "Cheeks", mat_rose)
        sp("LumiJewels", "Jewels", mat_gold)
        sp("LumiEyes", "Eyes", mat_eyes, loc=p["LumiEyes"]["position"], rot=p["LumiEyes"]["rotation_rad"])
        sp("LumiHeart", "Heart", mat_heart, loc=p["LumiHeart"]["position"], rot=p["LumiHeart"]["rotation_rad"])

        ep_r = p["LumiEar"]["right"]
        sp("LumiEar", "EarR", mat_ear, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        sp("LumiEarInlay", "EarInlayR", mat_ear_inlay, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        ep_l = p["LumiEarLeft"]
        sp("LumiEarLeft", "EarL", mat_ear, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
        sp("LumiEarInlayLeft", "EarInlayL", mat_ear_inlay, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])

        er = p["LumiEarRing"]
        sp("LumiEarRing", "EarRing", mat_gold, loc=er["position"], rot=er["rotation_rad"])

        for side_key in ("right", "left"):
            ap = p["LumiArm"][side_key]
            sp("LumiArm", f"Arm_{side_key}", mat_arm, loc=ap["position"], rot=ap["rotation_rad"], scale=ap["scale"])

        o_gold = p["LumiOrbit"]["gold"]
        o_turq = p["LumiOrbit"]["turquoise"]
        sp("LumiOrbitFine", "OrbitGold", mat_gold, loc=o_gold["position"], rot=o_gold["rotation_rad"], scale=[o_gold["scale"]] * 3)
        sp("LumiOrbitFine", "OrbitTurq", mat_turq, loc=o_turq["position"], rot=o_turq["rotation_rad"], scale=[o_turq["scale"]] * 3)

        for idx, (orb, ang, star_key, mat, s_sz) in enumerate([
            (o_gold, -0.22, "LumiStarFive", mat_gold, 0.36),
            (o_gold, pi - 0.18, "LumiStarFive", mat_gold, 0.32),
            (o_turq, pi + 0.25, "LumiStarFour", mat_turq, 0.36),
            (o_turq, 0.32, "LumiStarFour", mat_ivory, 0.32),
        ]):
            rm = Euler(orb["rotation_rad"], "XYZ").to_matrix()
            spos = Vector(orb["position"]) + rm @ (Vector((cos(ang), sin(ang), 0.0)) * orb["scale"])
            sp(star_key, f"OrbitStar_{idx}", mat, loc=spos, rot=(0, 0, 0.15 * idx), scale=(s_sz, s_sz, s_sz))

        for idx, (skey, mat, loc, rot, sc) in enumerate([
            ("LumiStarFour", mat_ivory, (-1.85, -0.35, 1.55), (0.0, 0.0, 0.12), 0.42),
            ("LumiStarFive", mat_gold, (1.88, -0.20, 1.15), (0.08, -0.12, -0.10), 0.34),
            ("LumiStarFive", mat_gold, (-2.05, 0.10, 0.25), (-0.08, 0.12, 0.18), 0.32),
            ("LumiStarFour", mat_turq, (1.92, -0.30, -0.45), (0.05, 0.10, -0.18), 0.36),
        ]):
            sp(skey, f"LooseStar_{idx}", mat, loc=loc, rot=rot, scale=(sc, sc, sc))

    # Three side-by-side copies: Front (0°), Three-Quarter (-38°), Back (180°)
    spawn_companion_at(-4.8, 0.0, "Front")
    spawn_companion_at(0.0, -38.0, "ThreeQuarter")
    spawn_companion_at(+4.8, 180.0, "Back")

    # World: Night-blue #0B0C22 (pure flat background, soft diffuse ambient for the 0.4 diffuse component)
    scene.world.use_nodes = True
    wnt = scene.world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    lp = wnt.nodes.new("ShaderNodeLightPath")
    bg_cam = wnt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Color"].default_value = (0.0036, 0.0040, 0.0165, 1.0)
    bg_cam.inputs["Strength"].default_value = 1.0
    bg_amb = wnt.nodes.new("ShaderNodeBackground")
    bg_amb.inputs["Color"].default_value = (0.72, 0.80, 0.92, 1.0)
    bg_amb.inputs["Strength"].default_value = 0.25  # balanced Roblox-style ambient (so 0.6 emission + 0.4 diffuse = ~1.0!)
    mix_bg = wnt.nodes.new("ShaderNodeMixShader")
    nt_links = wnt.links
    nt_links.new(lp.outputs["Is Camera Ray"], mix_bg.inputs["Fac"])
    nt_links.new(bg_amb.outputs["Background"], mix_bg.inputs[1])
    nt_links.new(bg_cam.outputs["Background"], mix_bg.inputs[2])
    nt_links.new(mix_bg.outputs["Shader"], wout.inputs["Surface"])

    # Gentle soft front sun light (no specular since Roughness=1, Specular=0!)
    ld = bpy.data.lights.new("GameSun", type="SUN")
    ld.energy = 0.40
    ld.color = (0.95, 0.97, 1.0)
    lo = bpy.data.objects.new("GameSun", ld)
    lo.rotation_euler = Euler((math.radians(52.0), 0.0, math.radians(-18.0)), "XYZ")
    scene.collection.objects.link(lo)

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 4
    scene.cycles.transparent_max_bounces = 8
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.0

    cam_data = bpy.data.cameras.new("PaintedCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = 15.2
    cam = bpy.data.objects.new("PaintedCam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = Vector((0.0, -14.0, 2.0))
    cam.rotation_euler = (Vector((0.0, 0.0, 0.62)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    scene.render.resolution_x = 1800
    scene.render.resolution_y = 760
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / out_name)
    bpy.ops.render.render(write_still=True)


def run_fix3():
    """FIX3: Produce LumiBodyColor.png, LumiEarColor.png, LumiBodyInlay2.fbx, previews & flat game look render.

    Does NOT modify any existing FBX or the two existing textures (LumiBodyPaint.png, LumiEarPaint.png).
    """
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build base meshes in memory only (NO export of existing meshes!)
    body_ob = build_lumi_body()
    heart_ob = build_lumi_heart()
    eyes_ob, _ = build_lumi_eyes()
    eye_shade_ob = build_lumi_eye_shade()
    eye_shine_ob = build_lumi_eye_shine()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_fine_ob = build_lumi_orbit_fine()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Build new cleaner inlay mesh
    inlay2_ob = build_lumi_body_inlay2()

    # Paint the two full-colour textures + their flat previews
    generate_body_color_texture()
    generate_ear_color_texture()

    all_scene_obs = [
        body_ob, inlay2_ob, heart_ob, eyes_ob, eye_shade_ob, eye_shine_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, ear_left_ob, ear_inlay_left_ob,
        arm_ob, jewels_ob, ear_ring_ob, orbit_fine_ob, star4_ob, star5_ob,
    ]
    for ob in all_scene_obs:
        ob.hide_render = True

    # Export ONLY LumiBodyInlay2.fbx and render its clay preview
    inlay2_ob.hide_render = False
    inlay2_info = ensure_uvs_and_export(inlay2_ob, False, (0.94, 0.72, 0.22), (0.35, -1.0, 0.22), clay_preview=True)
    inlay2_ob.hide_render = True
    assert inlay2_info["triangles"] < 3000, f"LumiBodyInlay2 tris {inlay2_info['triangles']} >= 3000"

    # Update metrics.json preserving all existing entries
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    metrics["meshes"]["LumiBodyInlay2"] = inlay2_info
    metrics["textures"]["LumiBodyColor.png"] = [1024, 1024]
    metrics["textures"]["LumiEarColor.png"] = [512, 1024]
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    # Render flat Roblox-like triptych (Front | Three-Quarter | Back)
    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}
    render_look_painted_triptych(saved_mesh_data, metrics["placements"])
    print("FIX3 export, textures, and flat look render complete!")


def run_fix4():
    """FIX4: Produce LumiBodyColor2.png and LumiLookPainted2_preview.png WITHOUT changing any FBX or existing texture."""
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build meshes in memory ONLY (zero FBX exports, zero changes to existing textures!)
    body_ob = build_lumi_body()
    inlay2_ob = build_lumi_body_inlay2()
    heart_ob = build_lumi_heart()
    eyes_ob, _ = build_lumi_eyes()
    eye_shade_ob = build_lumi_eye_shade()
    eye_shine_ob = build_lumi_eye_shine()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_fine_ob = build_lumi_orbit_fine()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Paint LumiBodyColor2.png ONLY
    generate_body_color2_texture()

    # Update metrics.json cleanly to record LumiBodyColor2.png
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    metrics["textures"]["LumiBodyColor2.png"] = [1024, 1024]
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    all_scene_obs = [
        body_ob, inlay2_ob, heart_ob, eyes_ob, eye_shade_ob, eye_shine_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, ear_left_ob, ear_inlay_left_ob,
        arm_ob, jewels_ob, ear_ring_ob, orbit_fine_ob, star4_ob, star5_ob,
    ]
    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}

    # Render flat game-like triptych using LumiBodyColor2.png (pale frosted arms matching #CBEFF0!)
    render_look_painted_triptych(
        saved_mesh_data,
        metrics["placements"],
        body_tex_name="LumiBodyColor2.png",
        out_name="LumiLookPainted2_preview.png",
        arm_srgb=(0.80, 0.94, 0.95),
    )
    print("FIX4 texture and flat look render complete!")


def render_look_eyes2_preview(meshes: dict[str, bpy.types.Mesh], placements: dict):
    """FIX5: Flat game-like face close-up + whole companion front (14-stud readable) side by side."""
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    scene.compositing_node_group = None

    mat_body = make_flat_game_skin_material("FlatBody2", OUT / "LumiBodyColor2.png", alpha=0.90, em_strength=0.60)
    mat_ear = make_flat_game_skin_material("FlatEar2", OUT / "LumiEarColor.png", alpha=0.90, em_strength=0.60)
    mat_arm = make_flat_game_skin_material("FlatArm2", None, fallback_srgb=(0.80, 0.94, 0.95), alpha=0.90, em_strength=0.60)
    mat_ivory = make_flat_game_emissive("FlatIvory2", "#FFFBF0", strength=1.0)
    mat_ear_inlay = make_flat_game_emissive("FlatEarInlay2", "#E0FCFA", strength=0.95)
    mat_gold = make_flat_game_emissive("FlatGold2", "#F5C443", strength=1.0)
    mat_turq = make_flat_game_emissive("FlatTurq2", "#58E6F5", strength=1.0)
    # Exact FIX5 eye colours: luminous pale aqua-white base (brighter than frosted face!), exact #2F8FA3 shade, pure white shine!
    mat_eyes2 = make_flat_game_emissive("FlatEyes2", "#E4FCFD", strength=0.98)
    mat_shade2 = make_flat_game_emissive("FlatShade2", "#2F8FA3", strength=1.00)
    mat_shine2 = make_flat_game_emissive("FlatShine2", "#FFFFFF", strength=1.25)
    mat_rose = make_flat_game_emissive("FlatRose2", "#FFA3BA", strength=0.95)
    mat_heart = make_flat_game_emissive("FlatHeart2", "#FFE074", strength=1.0)

    def sp(key, name, mat, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        data = meshes[key].copy()
        data.materials.clear()
        data.materials.append(mat)
        ob = bpy.data.objects.new(name, data)
        ob.location = Vector(loc)
        ob.rotation_euler = Euler(rot, "XYZ")
        ob.scale = Vector(scale)
        scene.collection.objects.link(ob)
        return ob

    p = placements
    sp("LumiBody", "Body", mat_body)
    sp("LumiBodyInlay2", "Inlay2", mat_ivory)
    # All three new eye pieces sit at body origin (0, 0, 0)!
    sp("LumiEyes2", "Eyes2", mat_eyes2)
    sp("LumiEyeShade2", "EyeShade2", mat_shade2)
    sp("LumiEyeShine2", "EyeShine2", mat_shine2)
    sp("LumiCheeks", "Cheeks", mat_rose)
    sp("LumiJewels", "Jewels", mat_gold)
    sp("LumiHeart", "Heart", mat_heart, loc=p["LumiHeart"]["position"], rot=p["LumiHeart"]["rotation_rad"])

    ep_r = p["LumiEar"]["right"]
    sp("LumiEar", "EarR", mat_ear, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
    sp("LumiEarInlay", "EarInlayR", mat_ear_inlay, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
    ep_l = p["LumiEarLeft"]
    sp("LumiEarLeft", "EarL", mat_ear, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
    sp("LumiEarInlayLeft", "EarInlayL", mat_ear_inlay, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])

    er = p["LumiEarRing"]
    sp("LumiEarRing", "EarRing", mat_gold, loc=er["position"], rot=er["rotation_rad"])

    for side_key in ("right", "left"):
        ap = p["LumiArm"][side_key]
        sp("LumiArm", f"Arm_{side_key}", mat_arm, loc=ap["position"], rot=ap["rotation_rad"], scale=ap["scale"])

    o_gold = p["LumiOrbit"]["gold"]
    o_turq = p["LumiOrbit"]["turquoise"]
    sp("LumiOrbitFine", "OrbitGold", mat_gold, loc=o_gold["position"], rot=o_gold["rotation_rad"], scale=[o_gold["scale"]] * 3)
    sp("LumiOrbitFine", "OrbitTurq", mat_turq, loc=o_turq["position"], rot=o_turq["rotation_rad"], scale=[o_turq["scale"]] * 3)

    for idx, (orb, ang, star_key, mat, s_sz) in enumerate([
        (o_gold, -0.22, "LumiStarFive", mat_gold, 0.36),
        (o_gold, pi - 0.18, "LumiStarFive", mat_gold, 0.32),
        (o_turq, pi + 0.25, "LumiStarFour", mat_turq, 0.36),
        (o_turq, 0.32, "LumiStarFour", mat_ivory, 0.32),
    ]):
        rm = Euler(orb["rotation_rad"], "XYZ").to_matrix()
        spos = Vector(orb["position"]) + rm @ (Vector((cos(ang), sin(ang), 0.0)) * orb["scale"])
        sp(star_key, f"OrbitStar_{idx}", mat, loc=spos, rot=(0, 0, 0.15 * idx), scale=(s_sz, s_sz, s_sz))

    for idx, (skey, mat, loc, rot, sc) in enumerate([
        ("LumiStarFour", mat_ivory, (-1.85, -0.35, 1.55), (0.0, 0.0, 0.12), 0.42),
        ("LumiStarFive", mat_gold, (1.88, -0.20, 1.15), (0.08, -0.12, -0.10), 0.34),
        ("LumiStarFive", mat_gold, (-2.05, 0.10, 0.25), (-0.08, 0.12, 0.18), 0.32),
        ("LumiStarFour", mat_turq, (1.92, -0.30, -0.45), (0.05, 0.10, -0.18), 0.36),
    ]):
        sp(skey, f"LooseStar_{idx}", mat, loc=loc, rot=rot, scale=(sc, sc, sc))

    # World: Night-blue #0B0C22 + flat Roblox-like ambient
    scene.world.use_nodes = True
    wnt = scene.world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    lp = wnt.nodes.new("ShaderNodeLightPath")
    bg_cam = wnt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Color"].default_value = (0.0036, 0.0040, 0.0165, 1.0)
    bg_cam.inputs["Strength"].default_value = 1.0
    bg_amb = wnt.nodes.new("ShaderNodeBackground")
    bg_amb.inputs["Color"].default_value = (0.72, 0.80, 0.92, 1.0)
    bg_amb.inputs["Strength"].default_value = 0.12
    mix_bg = wnt.nodes.new("ShaderNodeMixShader")
    wnt.links.new(lp.outputs["Is Camera Ray"], mix_bg.inputs["Fac"])
    wnt.links.new(bg_amb.outputs["Background"], mix_bg.inputs[1])
    wnt.links.new(bg_cam.outputs["Background"], mix_bg.inputs[2])
    wnt.links.new(mix_bg.outputs["Shader"], wout.inputs["Surface"])

    ld = bpy.data.lights.new("GameSun", type="SUN")
    ld.energy = 0.16
    ld.color = (0.95, 0.97, 1.0)
    lo = bpy.data.objects.new("GameSun", ld)
    lo.rotation_euler = Euler((math.radians(52.0), 0.0, math.radians(-18.0)), "XYZ")
    scene.collection.objects.link(lo)

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 4
    scene.cycles.transparent_max_bounces = 8
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.0

    cam_data = bpy.data.cameras.new("EyesCam")
    cam = bpy.data.objects.new("EyesCam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    # Panel A: Face close-up (800 x 900)
    cam_data.type = "PERSP"
    cam_data.lens = 65.0
    cam.location = Vector((0.0, -4.4, 0.85))
    cam.rotation_euler = (Vector((0.0, -0.35, 0.62)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.render.resolution_x = 800
    scene.render.resolution_y = 900
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    p_face = "/tmp/lumi_eyes2_face.png"
    scene.render.filepath = p_face
    bpy.ops.render.render(write_still=True)

    # Panel B: Whole companion from the front at 14 studs (800 x 900)
    cam_data.lens = 58.0
    cam.location = Vector((0.0, -14.0, 1.40))
    cam.rotation_euler = (Vector((0.0, 0.0, 0.55)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    p_front = "/tmp/lumi_eyes2_front14.png"
    scene.render.filepath = p_front
    bpy.ops.render.render(write_still=True)

    # Stitch Panel A | Panel B side by side directly into LumiLookEyes2_preview.png inside Blender
    img_a = bpy.data.images.load(p_face, check_existing=False)
    img_b = bpy.data.images.load(p_front, check_existing=False)
    w, h = img_a.size[0], img_a.size[1]
    arr_a = np.array(img_a.pixels[:], dtype=np.float32).reshape((h, w, 4))
    arr_b = np.array(img_b.pixels[:], dtype=np.float32).reshape((h, w, 4))
    combined = np.concatenate([arr_a, arr_b], axis=1)
    out_img = bpy.data.images.new("LumiLookEyes2_preview.png", width=w * 2, height=h, alpha=False)
    out_img.pixels.foreach_set(combined.ravel())
    out_img.filepath_raw = str(OUT / "LumiLookEyes2_preview.png")
    out_img.file_format = "PNG"
    out_img.save()
    for im in (img_a, img_b, out_img):
        bpy.data.images.remove(im)


def run_fix5():
    """FIX5: Export ONLY LumiEyes2.fbx, LumiEyeShade2.fbx, LumiEyeShine2.fbx + previews + metrics.json.

    Does NOT touch any existing FBX or texture!
    """
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build supporting meshes in memory only (no export of existing meshes!)
    body_ob = build_lumi_body()
    inlay2_ob = build_lumi_body_inlay2()
    heart_ob = build_lumi_heart()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_fine_ob = build_lumi_orbit_fine()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Build the 3 new FIX5 eye pieces (all with origin at body centre (0,0,0)!)
    eyes2_ob, eye2_center = build_lumi_eyes2()
    shade2_ob = build_lumi_eye_shade2()
    shine2_ob = build_lumi_eye_shine2()

    all_scene_obs = [
        body_ob, inlay2_ob, heart_ob, eyes2_ob, shade2_ob, shine2_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, ear_left_ob, ear_inlay_left_ob,
        arm_ob, jewels_ob, ear_ring_ob, orbit_fine_ob, star4_ob, star5_ob,
    ]
    for ob in all_scene_obs:
        ob.hide_render = True

    inlay_col = (0.94, 0.72, 0.22)
    teal_col = (0.18, 0.56, 0.64)

    new_eye_pieces = [
        (eyes2_ob, False, inlay_col, (0.20, -1.0, 0.15)),
        (shade2_ob, False, teal_col, (0.20, -1.0, 0.15)),
        (shine2_ob, False, inlay_col, (0.20, -1.0, 0.15)),
    ]

    new_metrics = {}
    for ob, has_uv, col, vdir in new_eye_pieces:
        ob.hide_render = False
        info = ensure_uvs_and_export(ob, has_uv, col, vdir, clay_preview=True)
        ob.hide_render = True
        new_metrics[ob.name] = info

    assert new_metrics["LumiEyes2"]["triangles"] < 800, f"LumiEyes2 tris: {new_metrics['LumiEyes2']['triangles']}"
    assert new_metrics["LumiEyeShade2"]["triangles"] < 300, f"LumiEyeShade2 tris: {new_metrics['LumiEyeShade2']['triangles']}"
    assert new_metrics["LumiEyeShine2"]["triangles"] < 300, f"LumiEyeShine2 tris: {new_metrics['LumiEyeShine2']['triangles']}"

    # Update metrics.json preserving all existing entries
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    metrics["meshes"]["LumiEyes2"] = new_metrics["LumiEyes2"]
    metrics["meshes"]["LumiEyeShade2"] = new_metrics["LumiEyeShade2"]
    metrics["meshes"]["LumiEyeShine2"] = new_metrics["LumiEyeShine2"]

    blink_pivot = [round(eye2_center.x, 4), round(eye2_center.y, 4), round(eye2_center.z, 4)]
    metrics["placements"]["LumiEyes2"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "blink_pivot": blink_pivot,
        "note": "Exported in place at body centre (0,0,0); squash vertically around blink_pivot for blinking",
    }
    metrics["placements"]["LumiEyeShade2"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "blink_pivot": blink_pivot,
    }
    metrics["placements"]["LumiEyeShine2"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "blink_pivot": blink_pivot,
    }
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}
    render_look_eyes2_preview(saved_mesh_data, metrics["placements"])
    print("FIX5 export and panels complete!")


def render_look_eyes3_preview(meshes: dict[str, bpy.types.Mesh], placements: dict):
    """FIX6: Flat game-like face close-up + whole companion front (14 studs) with LumiEyeRim2 + LumiEyeShade3."""
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    scene.compositing_node_group = None

    mat_body = make_flat_game_skin_material("FlatBody3", OUT / "LumiBodyColor2.png", alpha=0.90, em_strength=0.60)
    mat_ear = make_flat_game_skin_material("FlatEar3", OUT / "LumiEarColor.png", alpha=0.90, em_strength=0.60)
    mat_arm = make_flat_game_skin_material("FlatArm3", None, fallback_srgb=(0.80, 0.94, 0.95), alpha=0.90, em_strength=0.60)
    mat_ivory = make_flat_game_emissive("FlatIvory3", "#FFFBF0", strength=1.0)
    mat_ear_inlay = make_flat_game_emissive("FlatEarInlay3", "#E0FCFA", strength=0.95)
    mat_gold = make_flat_game_emissive("FlatGold3", "#F5C443", strength=1.0)
    mat_turq = make_flat_game_emissive("FlatTurq3", "#58E6F5", strength=1.0)
    # Exact FIX6 eye colours:
    # eye base flat pale aqua-white emission, rim flat medium teal #2F8FA3,
    # shade flat light aqua-teal #7CCFD9, shine flat white #FFFFFF
    mat_eyes2 = make_flat_game_emissive("FlatEyes2_F6", "#EBFEFF", strength=1.00)
    mat_rim2 = make_flat_game_emissive("FlatRim2_F6", "#2F8FA3", strength=1.00)
    mat_shade3 = make_flat_game_emissive("FlatShade3_F6", "#7CCFD9", strength=1.00)
    mat_shine2 = make_flat_game_emissive("FlatShine2_F6", "#FFFFFF", strength=1.22)
    mat_rose = make_flat_game_emissive("FlatRose3", "#FFA3BA", strength=0.95)
    mat_heart = make_flat_game_emissive("FlatHeart3", "#FFE074", strength=1.0)

    def sp(key, name, mat, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        data = meshes[key].copy()
        data.materials.clear()
        data.materials.append(mat)
        ob = bpy.data.objects.new(name, data)
        ob.location = Vector(loc)
        ob.rotation_euler = Euler(rot, "XYZ")
        ob.scale = Vector(scale)
        scene.collection.objects.link(ob)
        return ob

    p = placements
    sp("LumiBody", "Body", mat_body)
    sp("LumiBodyInlay2", "Inlay2", mat_ivory)
    # All eye pieces sit at body origin (0, 0, 0)!
    sp("LumiEyes2", "Eyes2", mat_eyes2)
    sp("LumiEyeRim2", "EyeRim2", mat_rim2)
    sp("LumiEyeShade3", "EyeShade3", mat_shade3)
    sp("LumiEyeShine2", "EyeShine2", mat_shine2)
    sp("LumiCheeks", "Cheeks", mat_rose)
    sp("LumiJewels", "Jewels", mat_gold)
    sp("LumiHeart", "Heart", mat_heart, loc=p["LumiHeart"]["position"], rot=p["LumiHeart"]["rotation_rad"])

    ep_r = p["LumiEar"]["right"]
    sp("LumiEar", "EarR", mat_ear, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
    sp("LumiEarInlay", "EarInlayR", mat_ear_inlay, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
    ep_l = p["LumiEarLeft"]
    sp("LumiEarLeft", "EarL", mat_ear, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
    sp("LumiEarInlayLeft", "EarInlayL", mat_ear_inlay, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])

    er = p["LumiEarRing"]
    sp("LumiEarRing", "EarRing", mat_gold, loc=er["position"], rot=er["rotation_rad"])

    for side_key in ("right", "left"):
        ap = p["LumiArm"][side_key]
        sp("LumiArm", f"Arm_{side_key}", mat_arm, loc=ap["position"], rot=ap["rotation_rad"], scale=ap["scale"])

    o_gold = p["LumiOrbit"]["gold"]
    o_turq = p["LumiOrbit"]["turquoise"]
    sp("LumiOrbitFine", "OrbitGold", mat_gold, loc=o_gold["position"], rot=o_gold["rotation_rad"], scale=[o_gold["scale"]] * 3)
    sp("LumiOrbitFine", "OrbitTurq", mat_turq, loc=o_turq["position"], rot=o_turq["rotation_rad"], scale=[o_turq["scale"]] * 3)

    for idx, (orb, ang, star_key, mat, s_sz) in enumerate([
        (o_gold, -0.22, "LumiStarFive", mat_gold, 0.36),
        (o_gold, pi - 0.18, "LumiStarFive", mat_gold, 0.32),
        (o_turq, pi + 0.25, "LumiStarFour", mat_turq, 0.36),
        (o_turq, 0.32, "LumiStarFour", mat_ivory, 0.32),
    ]):
        rm = Euler(orb["rotation_rad"], "XYZ").to_matrix()
        spos = Vector(orb["position"]) + rm @ (Vector((cos(ang), sin(ang), 0.0)) * orb["scale"])
        sp(star_key, f"OrbitStar_{idx}", mat, loc=spos, rot=(0, 0, 0.15 * idx), scale=(s_sz, s_sz, s_sz))

    for idx, (skey, mat, loc, rot, sc) in enumerate([
        ("LumiStarFour", mat_ivory, (-1.85, -0.35, 1.55), (0.0, 0.0, 0.12), 0.42),
        ("LumiStarFive", mat_gold, (1.88, -0.20, 1.15), (0.08, -0.12, -0.10), 0.34),
        ("LumiStarFive", mat_gold, (-2.05, 0.10, 0.25), (-0.08, 0.12, 0.18), 0.32),
        ("LumiStarFour", mat_turq, (1.92, -0.30, -0.45), (0.05, 0.10, -0.18), 0.36),
    ]):
        sp(skey, f"LooseStar_{idx}", mat, loc=loc, rot=rot, scale=(sc, sc, sc))

    # World: Night-blue #0B0C22 + flat Roblox-like ambient
    scene.world.use_nodes = True
    wnt = scene.world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    lp = wnt.nodes.new("ShaderNodeLightPath")
    bg_cam = wnt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Color"].default_value = (0.0036, 0.0040, 0.0165, 1.0)
    bg_cam.inputs["Strength"].default_value = 1.0
    bg_amb = wnt.nodes.new("ShaderNodeBackground")
    bg_amb.inputs["Color"].default_value = (0.72, 0.80, 0.92, 1.0)
    bg_amb.inputs["Strength"].default_value = 0.14
    mix_bg = wnt.nodes.new("ShaderNodeMixShader")
    wnt.links.new(lp.outputs["Is Camera Ray"], mix_bg.inputs["Fac"])
    wnt.links.new(bg_amb.outputs["Background"], mix_bg.inputs[1])
    wnt.links.new(bg_cam.outputs["Background"], mix_bg.inputs[2])
    wnt.links.new(mix_bg.outputs["Shader"], wout.inputs["Surface"])

    ld = bpy.data.lights.new("GameSun", type="SUN")
    ld.energy = 0.18
    ld.color = (0.95, 0.97, 1.0)
    lo = bpy.data.objects.new("GameSun", ld)
    lo.rotation_euler = Euler((math.radians(52.0), 0.0, math.radians(-18.0)), "XYZ")
    scene.collection.objects.link(lo)

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 4
    scene.cycles.transparent_max_bounces = 8
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.0

    cam_data = bpy.data.cameras.new("Eyes3Cam")
    cam = bpy.data.objects.new("Eyes3Cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    # Panel A: Face close-up (800 x 900)
    cam_data.type = "PERSP"
    cam_data.lens = 65.0
    cam.location = Vector((0.0, -4.4, 0.85))
    cam.rotation_euler = (Vector((0.0, -0.35, 0.62)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.render.resolution_x = 800
    scene.render.resolution_y = 900
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    p_face = "/tmp/lumi_eyes3_face.png"
    scene.render.filepath = p_face
    bpy.ops.render.render(write_still=True)

    # Panel B: Whole companion from the front at 14 studs (800 x 900)
    cam_data.lens = 58.0
    cam.location = Vector((0.0, -14.0, 1.40))
    cam.rotation_euler = (Vector((0.0, 0.0, 0.55)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    p_front = "/tmp/lumi_eyes3_front14.png"
    scene.render.filepath = p_front
    bpy.ops.render.render(write_still=True)

    # Stitch Panel A | Panel B side by side directly into LumiLookEyes3_preview.png inside Blender
    img_a = bpy.data.images.load(p_face, check_existing=False)
    img_b = bpy.data.images.load(p_front, check_existing=False)
    w, h = img_a.size[0], img_a.size[1]
    arr_a = np.array(img_a.pixels[:], dtype=np.float32).reshape((h, w, 4))
    arr_b = np.array(img_b.pixels[:], dtype=np.float32).reshape((h, w, 4))
    combined = np.concatenate([arr_a, arr_b], axis=1)
    out_img = bpy.data.images.new("LumiLookEyes3_preview.png", width=w * 2, height=h, alpha=False)
    out_img.pixels.foreach_set(combined.ravel())
    out_img.filepath_raw = str(OUT / "LumiLookEyes3_preview.png")
    out_img.file_format = "PNG"
    out_img.save()
    for im in (img_a, img_b, out_img):
        bpy.data.images.remove(im)


def run_fix6():
    """FIX6: Export ONLY LumiEyeRim2.fbx and LumiEyeShade3.fbx + previews + metrics.json.

    Does NOT touch LumiEyes2, LumiEyeShine2, or any existing FBX or texture!
    """
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build supporting meshes in memory only (NO export of any existing mesh!)
    body_ob = build_lumi_body()
    inlay2_ob = build_lumi_body_inlay2()
    heart_ob = build_lumi_heart()
    eyes2_ob, eye2_center = build_lumi_eyes2()
    shine2_ob = build_lumi_eye_shine2()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_fine_ob = build_lumi_orbit_fine()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Build the 2 new FIX6 eye pieces (both with origin at body centre (0,0,0)!)
    rim2_ob = build_lumi_eye_rim2()
    shade3_ob = build_lumi_eye_shade3()

    all_scene_obs = [
        body_ob, inlay2_ob, heart_ob, eyes2_ob, rim2_ob, shade3_ob, shine2_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, ear_left_ob, ear_inlay_left_ob,
        arm_ob, jewels_ob, ear_ring_ob, orbit_fine_ob, star4_ob, star5_ob,
    ]
    for ob in all_scene_obs:
        ob.hide_render = True

    teal_col = (0.18, 0.56, 0.64)
    aqua_col = (0.49, 0.81, 0.85)

    new_pieces = [
        (rim2_ob, False, teal_col, (0.20, -1.0, 0.15)),
        (shade3_ob, False, aqua_col, (0.20, -1.0, 0.15)),
    ]

    new_metrics = {}
    for ob, has_uv, col, vdir in new_pieces:
        ob.hide_render = False
        info = ensure_uvs_and_export(ob, has_uv, col, vdir, clay_preview=True)
        ob.hide_render = True
        new_metrics[ob.name] = info

    assert new_metrics["LumiEyeRim2"]["triangles"] < 400, f"LumiEyeRim2 tris: {new_metrics['LumiEyeRim2']['triangles']}"
    assert new_metrics["LumiEyeShade3"]["triangles"] < 300, f"LumiEyeShade3 tris: {new_metrics['LumiEyeShade3']['triangles']}"

    # Update metrics.json preserving all existing entries
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    metrics["meshes"]["LumiEyeRim2"] = new_metrics["LumiEyeRim2"]
    metrics["meshes"]["LumiEyeShade3"] = new_metrics["LumiEyeShade3"]

    blink_pivot = [round(eye2_center.x, 4), round(eye2_center.y, 4), round(eye2_center.z, 4)]
    metrics["placements"]["LumiEyeRim2"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "blink_pivot": blink_pivot,
        "note": "Exported in place at body centre (0,0,0); thin 0.035-stud outline ring hugging LumiEyes2",
    }
    metrics["placements"]["LumiEyeShade3"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "blink_pivot": blink_pivot,
        "note": "Exported in place at body centre (0,0,0); soft lower-40% aqua water-pool shade replacing LumiEyeShade2",
    }
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}
    render_look_eyes3_preview(saved_mesh_data, metrics["placements"])
    print("FIX6 export and panels complete!")


def render_look_inlay3_triptych(meshes: dict[str, bpy.types.Mesh], placements: dict):
    """FIX7: Flat game-like Front | Three-Quarter | Back render with LumiBodyColor2, new eyes+rim, LumiBodyInlay3."""
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    scene.compositing_node_group = None

    mat_body = make_flat_game_skin_material("FlatBody_F7", OUT / "LumiBodyColor2.png", alpha=0.90, em_strength=0.60)
    mat_ear = make_flat_game_skin_material("FlatEar_F7", OUT / "LumiEarColor.png", alpha=0.90, em_strength=0.60)
    mat_arm = make_flat_game_skin_material("FlatArm_F7", None, fallback_srgb=(0.80, 0.94, 0.95), alpha=0.90, em_strength=0.60)
    mat_ivory = make_flat_game_emissive("FlatIvory_F7", "#FFFDF4", strength=1.10)
    mat_ear_inlay = make_flat_game_emissive("FlatEarInlay_F7", "#E0FCFA", strength=0.95)
    mat_gold = make_flat_game_emissive("FlatGold_F7", "#F5C443", strength=1.0)
    mat_turq = make_flat_game_emissive("FlatTurq_F7", "#58E6F5", strength=1.0)
    # New eyes with rim + soft aqua lower pool + white shine!
    mat_eyes2 = make_flat_game_emissive("FlatEyes2_F7", "#EBFEFF", strength=1.00)
    mat_rim2 = make_flat_game_emissive("FlatRim2_F7", "#2F8FA3", strength=1.00)
    mat_shade3 = make_flat_game_emissive("FlatShade3_F7", "#7CCFD9", strength=1.00)
    mat_shine2 = make_flat_game_emissive("FlatShine2_F7", "#FFFFFF", strength=1.22)
    mat_rose = make_flat_game_emissive("FlatRose_F7", "#FFA3BA", strength=0.95)
    mat_heart = make_flat_game_emissive("FlatHeart_F7", "#FFE074", strength=1.0)

    def spawn_companion_at(offset_x: float, yaw_deg: float, tag: str):
        parent = bpy.data.objects.new(f"Root_{tag}", None)
        parent.location = Vector((offset_x, 0.0, 0.0))
        parent.rotation_euler = Euler((0.0, 0.0, math.radians(yaw_deg)), "XYZ")
        scene.collection.objects.link(parent)

        def sp(key, name, mat, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
            data = meshes[key].copy()
            data.materials.clear()
            data.materials.append(mat)
            ob = bpy.data.objects.new(f"{tag}_{name}", data)
            ob.parent = parent
            ob.location = Vector(loc)
            ob.rotation_euler = Euler(rot, "XYZ")
            ob.scale = Vector(scale)
            scene.collection.objects.link(ob)
            return ob

        p = placements
        sp("LumiBody", "Body", mat_body)
        sp("LumiBodyInlay3", "Inlay3", mat_ivory)
        sp("LumiEyes2", "Eyes2", mat_eyes2)
        sp("LumiEyeRim2", "EyeRim2", mat_rim2)
        sp("LumiEyeShade3", "EyeShade3", mat_shade3)
        sp("LumiEyeShine2", "EyeShine2", mat_shine2)
        sp("LumiCheeks", "Cheeks", mat_rose)
        sp("LumiJewels", "Jewels", mat_gold)
        sp("LumiHeart", "Heart", mat_heart, loc=p["LumiHeart"]["position"], rot=p["LumiHeart"]["rotation_rad"])

        ep_r = p["LumiEar"]["right"]
        sp("LumiEar", "EarR", mat_ear, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        sp("LumiEarInlay", "EarInlayR", mat_ear_inlay, loc=ep_r["position"], rot=ep_r["rotation_rad"], scale=ep_r["scale"])
        ep_l = p["LumiEarLeft"]
        sp("LumiEarLeft", "EarL", mat_ear, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])
        sp("LumiEarInlayLeft", "EarInlayL", mat_ear_inlay, loc=ep_l["position"], rot=ep_l["rotation_rad"], scale=ep_l["scale"])

        er = p["LumiEarRing"]
        sp("LumiEarRing", "EarRing", mat_gold, loc=er["position"], rot=er["rotation_rad"])

        for side_key in ("right", "left"):
            ap = p["LumiArm"][side_key]
            sp("LumiArm", f"Arm_{side_key}", mat_arm, loc=ap["position"], rot=ap["rotation_rad"], scale=ap["scale"])

        o_gold = p["LumiOrbit"]["gold"]
        o_turq = p["LumiOrbit"]["turquoise"]
        sp("LumiOrbitFine", "OrbitGold", mat_gold, loc=o_gold["position"], rot=o_gold["rotation_rad"], scale=[o_gold["scale"]] * 3)
        sp("LumiOrbitFine", "OrbitTurq", mat_turq, loc=o_turq["position"], rot=o_turq["rotation_rad"], scale=[o_turq["scale"]] * 3)

        for idx, (orb, ang, star_key, mat, s_sz) in enumerate([
            (o_gold, -0.22, "LumiStarFive", mat_gold, 0.36),
            (o_gold, pi - 0.18, "LumiStarFive", mat_gold, 0.32),
            (o_turq, pi + 0.25, "LumiStarFour", mat_turq, 0.36),
            (o_turq, 0.32, "LumiStarFour", mat_ivory, 0.32),
        ]):
            rm = Euler(orb["rotation_rad"], "XYZ").to_matrix()
            spos = Vector(orb["position"]) + rm @ (Vector((cos(ang), sin(ang), 0.0)) * orb["scale"])
            sp(star_key, f"OrbitStar_{idx}", mat, loc=spos, rot=(0, 0, 0.15 * idx), scale=(s_sz, s_sz, s_sz))

        for idx, (skey, mat, loc, rot, sc) in enumerate([
            ("LumiStarFour", mat_ivory, (-1.85, -0.35, 1.55), (0.0, 0.0, 0.12), 0.42),
            ("LumiStarFive", mat_gold, (1.88, -0.20, 1.15), (0.08, -0.12, -0.10), 0.34),
            ("LumiStarFive", mat_gold, (-2.05, 0.10, 0.25), (-0.08, 0.12, 0.18), 0.32),
            ("LumiStarFour", mat_turq, (1.92, -0.30, -0.45), (0.05, 0.10, -0.18), 0.36),
        ]):
            sp(skey, f"LooseStar_{idx}", mat, loc=loc, rot=rot, scale=(sc, sc, sc))

    # Front (0 deg), Three-Quarter (-38 deg), Back (180 deg) side by side
    spawn_companion_at(-4.8, 0.0, "Front")
    spawn_companion_at(0.0, -38.0, "ThreeQuarter")
    spawn_companion_at(+4.8, 180.0, "Back")

    scene.world.use_nodes = True
    wnt = scene.world.node_tree
    wnt.nodes.clear()
    wout = wnt.nodes.new("ShaderNodeOutputWorld")
    lp = wnt.nodes.new("ShaderNodeLightPath")
    bg_cam = wnt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Color"].default_value = (0.0036, 0.0040, 0.0165, 1.0)
    bg_cam.inputs["Strength"].default_value = 1.0
    bg_amb = wnt.nodes.new("ShaderNodeBackground")
    bg_amb.inputs["Color"].default_value = (0.72, 0.80, 0.92, 1.0)
    bg_amb.inputs["Strength"].default_value = 0.14
    mix_bg = wnt.nodes.new("ShaderNodeMixShader")
    wnt.links.new(lp.outputs["Is Camera Ray"], mix_bg.inputs["Fac"])
    wnt.links.new(bg_amb.outputs["Background"], mix_bg.inputs[1])
    wnt.links.new(bg_cam.outputs["Background"], mix_bg.inputs[2])
    wnt.links.new(mix_bg.outputs["Shader"], wout.inputs["Surface"])

    ld = bpy.data.lights.new("GameSun", type="SUN")
    ld.energy = 0.18
    ld.color = (0.95, 0.97, 1.0)
    lo = bpy.data.objects.new("GameSun", ld)
    lo.rotation_euler = Euler((math.radians(52.0), 0.0, math.radians(-18.0)), "XYZ")
    scene.collection.objects.link(lo)

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 4
    scene.cycles.transparent_max_bounces = 8
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.0

    cam_data = bpy.data.cameras.new("Inlay3Cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = 15.2
    cam = bpy.data.objects.new("Inlay3Cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = Vector((0.0, -14.0, 2.0))
    cam.rotation_euler = (Vector((0.0, 0.0, 0.62)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    scene.render.resolution_x = 1800
    scene.render.resolution_y = 760
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / "LumiLookInlay3_preview.png")
    bpy.ops.render.render(write_still=True)


def run_fix7():
    """FIX7: Export ONLY LumiBodyInlay3.fbx + clay preview + LumiLookInlay3_preview.png + metrics.json.

    Does NOT modify ANY existing FBX or texture!
    """
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    # Build supporting meshes in memory only (NO export of any existing mesh!)
    body_ob = build_lumi_body()
    heart_ob = build_lumi_heart()
    eyes2_ob, _ = build_lumi_eyes2()
    rim2_ob = build_lumi_eye_rim2()
    shade3_ob = build_lumi_eye_shade3()
    shine2_ob = build_lumi_eye_shine2()
    cheeks_ob = build_lumi_cheeks()
    ear_ob = build_lumi_ear()
    ear_inlay_ob = build_lumi_ear_inlay()
    ear_left_ob = build_mirrored_yz_mesh(ear_ob, "LumiEarLeft")
    ear_inlay_left_ob = build_mirrored_yz_mesh(ear_inlay_ob, "LumiEarInlayLeft")
    arm_ob = build_lumi_arm()
    jewels_ob = build_lumi_jewels()
    ear_ring_ob = build_lumi_ear_ring()
    orbit_fine_ob = build_lumi_orbit_fine()
    star4_ob = build_lumi_star_four()
    star5_ob = build_lumi_star_five()

    # Build ONLY the new FIX7 inlay piece (origin at body centre (0,0,0)!)
    inlay3_ob = build_lumi_body_inlay3()

    all_scene_obs = [
        body_ob, inlay3_ob, heart_ob, eyes2_ob, rim2_ob, shade3_ob, shine2_ob,
        cheeks_ob, ear_ob, ear_inlay_ob, ear_left_ob, ear_inlay_left_ob,
        arm_ob, jewels_ob, ear_ring_ob, orbit_fine_ob, star4_ob, star5_ob,
    ]
    for ob in all_scene_obs:
        ob.hide_render = True

    inlay3_ob.hide_render = False
    inlay3_info = ensure_uvs_and_export(inlay3_ob, False, (0.94, 0.72, 0.22), (0.35, -1.0, 0.22), clay_preview=True)
    inlay3_ob.hide_render = True
    assert inlay3_info["triangles"] < 3400, f"LumiBodyInlay3 tris {inlay3_info['triangles']} >= 3400"

    # Update metrics.json preserving all existing entries
    metrics_path = OUT / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))
    metrics["meshes"]["LumiBodyInlay3"] = inlay3_info
    metrics["placements"]["LumiBodyInlay3"] = {
        "position": [0.0, 0.0, 0.0],
        "rotation_rad": [0.0, 0.0, 0.0],
        "rotation_deg": [0.0, 0.0, 0.0],
        "note": "Drop-in replacement for LumiBodyInlay2 at body centre (0,0,0), ~1% proud of LumiBody",
    }
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    saved_mesh_data = {ob.name: ob.data.copy() for ob in all_scene_obs}
    render_look_inlay3_triptych(saved_mesh_data, metrics["placements"])
    print("FIX7 export and triptych render complete!")


if __name__ == "__main__":
    extra_args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if "--fix7" in extra_args or "fix7" in extra_args:
        run_fix7()
    elif "--fix6" in extra_args or "fix6" in extra_args:
        run_fix6()
    elif "--fix5" in extra_args or "fix5" in extra_args:
        run_fix5()
    elif "--fix4" in extra_args or "fix4" in extra_args:
        run_fix4()
    elif "--fix3" in extra_args or "fix3" in extra_args:
        run_fix3()
    elif "--fix2" in extra_args or "fix2" in extra_args:
        run_fix2()
    else:
        main()
