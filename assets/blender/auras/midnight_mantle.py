"""Build Manteau de Minuit (Midnight Mantle) aura meshes, textures, metrics, and renders.

Run headless with Blender 5.3:
  flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 \
      --python /home/thxo/.cache/astreia-night/cand/mantle/sculpt.py

Blender (X, Y, Z) -> Roblox (X, Z, -Y) using astral_clock.py FBX settings.
Internally all sculptural coordinates are authored in Roblox space:
  +X = right, +Y = up (ground = 0, shoulders = 4.3), +Z = back (-Z = front).
"""

import json
import math
from math import atan2, cos, exp, pi, sin, sqrt, tau
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector
import numpy as np

OUT = Path("/home/thxo/.cache/astreia-night/cand/mantle")
PREFIX = "MidnightMantle"

# World joint anchors in Roblox coordinates (X right, Y up, Z back)
YOKE_ORIGIN = Vector((0.0, 4.30, 0.00))
FALL_ORIGIN = Vector((0.0, 2.58, 0.92))
TRAIN_ORIGIN = Vector((0.0, 0.42, 3.05))
WING_ORIGIN_R = Vector((1.12, 4.24, 0.16))
WING_ORIGIN_L = Vector((-1.12, 4.24, 0.16))
CLASP_ORIGIN = Vector((0.0, 4.04, -0.54))
CROWN_ORIGIN = Vector((0.0, 5.95, 0.00))


def clamp(v, lo, hi):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(e0, e1, x):
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def rbx_to_bl(p):
    """Convert Roblox (X right, Y up, Z back) -> Blender (X, -Z, Y)."""
    return Vector((p.x, -p.z, p.y))


def rbx_rot_matrix(rx_deg=0.0, ry_deg=0.0, rz_deg=0.0):
    """Build 3x3 rotation matrix in Roblox space: Ry(ry) @ Rx(rx) @ Rz(rz)."""
    mx = Matrix.Rotation(math.radians(rx_deg), 3, "X")
    my = Matrix.Rotation(math.radians(ry_deg), 3, "Y")
    mz = Matrix.Rotation(math.radians(rz_deg), 3, "Z")
    return my @ mx @ mz


def rbx_mat_to_bl_mat(rot_rbx, pos_rbx):
    """Convert a Roblox transform (3x3 rot, Vector pos) to a Blender 4x4 Matrix."""
    P = Matrix((
        (1.0, 0.0, 0.0),
        (0.0, 0.0, -1.0),
        (0.0, 1.0, 0.0),
    ))
    rot_bl = P @ rot_rbx @ P.transposed()
    m = rot_bl.to_4x4()
    m.translation = rbx_to_bl(pos_rbx)
    return m


# ---------------------------------------------------------------------------
# Continuous Cloak Back Surface (Yoke -> Fall -> Train) in Roblox world coords
# Smooth couture catenary profile + lush organ-pipe folds + 7-lobe scalloped hem
# ---------------------------------------------------------------------------

# (t, y, z, half_width)
BACK_STATIONS = (
    (0.00, 4.38, 0.24, 1.14),
    (0.08, 3.84, 0.46, 1.30),
    (0.16, 3.18, 0.69, 1.50),
    (0.23, 2.58, 0.92, 1.72),   # Waist joint
    (0.32, 1.78, 1.38, 2.10),
    (0.42, 1.04, 2.06, 2.54),
    (0.52, 0.48, 2.94, 2.96),   # Smooth sweeping catenary curve onto floor!
    (0.60, 0.24, 4.10, 3.30),
    (0.70, 0.14, 5.85, 3.60),
    (0.82, 0.12, 8.15, 3.84),
    (0.92, 0.11, 10.05, 3.96),
    (1.00, 0.10, 11.45, 4.00),  # Train = ~9 studs long (z: 2.65..11.85), 8 studs wide!
)


def sample_stations(table, t):
    """Shape-preserving cubic interpolation through station tuples (t, v1, v2, ...)."""
    t = clamp(t, table[0][0], table[-1][0])
    n_pts = len(table)

    def slope(a, b, c, k):
        if a is b or b is c:
            return 0.0
        dl = (b[k] - a[k]) / (b[0] - a[0])
        dr = (c[k] - b[k]) / (c[0] - b[0])
        return 2.0 * dl * dr / (dl + dr) if dl * dr > 0.0 else 0.0

    idx = n_pts - 2
    for i in range(n_pts - 1):
        if t <= table[i + 1][0] + 1e-9:
            idx = i
            break
    a, b = table[idx], table[idx + 1]
    h = b[0] - a[0]
    u = (t - a[0]) / h
    r = u * u * (3.0 - 2.0 * u)
    out = []
    for k in range(1, len(a)):
        m0 = slope(table[max(0, idx - 1)], a, b, k)
        m1 = slope(a, b, table[min(n_pts - 1, idx + 2)], k)
        val = a[k] * (1.0 - r) + b[k] * r + h * u * (1.0 - u) * ((1.0 - u) * m0 - u * m1)
        out.append(val)
    return tuple(out)


def back_surface(s, t, layer_offset=0.0):
    """Evaluate continuous cloak surface in Roblox world coords.

    s in [-1, 1] (left to right), t in [0, 1] (shoulder to scalloped train hem).
    """
    y, z, w = sample_stations(BACK_STATIONS, t)

    # Shoulder wrap: hugs organically over the shoulders near t=0, opens smoothly downward
    sh_wrap = 1.0 - smoothstep(0.0, 0.25, t)
    z -= 0.42 * sh_wrap * (s * s)
    y -= 0.19 * sh_wrap * (s * s)

    # Calm velvet back-dome in the celestial chart zone so sun, orbits, comet & galaxy read with crisp geometry
    # Deep dramatic organ-pipe pleats dominate the outer flanks and gracefully swell across the middle!
    upper_calm = 1.0 - 0.72 * exp(-((s / 0.56) ** 2)) * (1.0 - smoothstep(0.44, 0.62, t))
    train_calm = 1.0 - 0.55 * exp(-((s / 0.62) ** 2)) * smoothstep(0.56, 0.74, t)
    fold_calm = upper_calm * train_calm

    # 5 majestic broad organ-pipe flutes (cos(4*pi*s): crests at s = 0, +-0.5, +-1.0)
    # Plus subtle secondary royal pleat shimmer on outer train scallops
    pipe = cos(4.0 * pi * s) + 0.14 * cos(8.0 * pi * s) * smoothstep(0.20, 0.50, t) * (1.0 - smoothstep(0.55, 0.80, t))
    # Deep organ-pipe fold envelope: starts at shoulders, deepest on Fall, lush soft waves on Train
    amp_fall = smoothstep(0.02, 0.34, t) * (1.0 - 0.45 * smoothstep(0.56, 0.96, t))
    fold_amp = (0.04 + 0.27 * amp_fall) * fold_calm
    # Subtle broad velvet crown across center back so the chart curves like a regal tapestry
    center_arch = 0.11 * (1.0 - s * s) * smoothstep(0.05, 0.35, t) * (1.0 - 0.55 * smoothstep(0.56, 0.95, t))
    # Raised rolled edges along left/right hems
    edge_roll = 0.055 * smoothstep(0.06, 0.35, t) * smoothstep(0.84, 1.0, abs(s))

    # Transition fold displacement smoothly from +Z (vertical Fall) to +Y (horizontal Train)
    ground_blend = smoothstep(0.40, 0.66, t)
    z += (1.0 - 0.85 * ground_blend) * (fold_amp * pipe + center_arch + edge_roll)
    y += (0.14 + 0.80 * ground_blend) * (fold_amp * (0.52 + 0.48 * pipe) + center_arch * 0.6 + edge_roll)

    # Train royal rounded corners + 7 graceful scalloped lobes along the trailing hem!
    hem_blend = smoothstep(0.56, 1.0, t)
    corner_curve = -1.05 * (s * s) * hem_blend
    scallop_wave = 0.5 + 0.5 * cos(6.0 * pi * s)
    scallop_ext = 0.50 * (scallop_wave ** 1.3) * (smoothstep(0.70, 1.0, t) ** 1.35)
    scallop_ext *= (1.0 + 0.20 * exp(-((s / 0.24) ** 2)))
    z += corner_curve + scallop_ext

    # Keep train gracefully hovering just above floor (y >= 0.075)
    if t > 0.56:
        y = max(y, 0.075)

    p = Vector((w * s, y, z))
    if abs(layer_offset) > 1e-7:
        n = back_normal(s, t)
        p = p + n * layer_offset
    return p


def back_normal(s, t):
    eps_s = 0.0025
    eps_t = 0.0018
    p_s1 = back_surface(min(1.0, s + eps_s), t, 0.0)
    p_s0 = back_surface(max(-1.0, s - eps_s), t, 0.0)
    p_t1 = back_surface(s, min(1.0, t + eps_t), 0.0)
    p_t0 = back_surface(s, max(0.0, t - eps_t), 0.0)
    ts = (p_s1 - p_s0).normalized()
    tt = (p_t1 - p_t0).normalized()
    n = ts.cross(tt).normalized()
    if n.z * 0.5 + n.y * 0.5 < 0:
        n = -n
    return n


def back_frame(s, t, layer_offset=0.0):
    eps_s = 0.0025
    eps_t = 0.0018
    p = back_surface(s, t, layer_offset)
    p_s1 = back_surface(min(1.0, s + eps_s), t, layer_offset)
    p_s0 = back_surface(max(-1.0, s - eps_s), t, layer_offset)
    p_t1 = back_surface(s, min(1.0, t + eps_t), layer_offset)
    p_t0 = back_surface(s, max(0.0, t - eps_t), layer_offset)
    ts = (p_s1 - p_s0).normalized()
    tt = (p_t1 - p_t0).normalized()
    n = ts.cross(tt).normalized()
    if n.z * 0.5 + n.y * 0.5 < 0:
        n = -n
    return p, ts, tt, n


def back_metric_to_st(s0, t0, dx, d_down):
    """Map metric offsets (dx right, d_down along cloak downward/back) from (s0, t0) to (s, t).

    Evaluates horizontal metric scale AT the destination t so circles stay mathematically
    round even as the cloak flares wider from shoulders to train!
    """
    eps_s, eps_t = 0.005, 0.004
    p0 = back_surface(s0, t0)
    p_t = back_surface(s0, min(0.99, t0 + eps_t))
    scale_t = (p_t - p0).length / eps_t
    t = clamp(t0 + d_down / max(scale_t, 1.0), 0.015, 0.985)
    # Recompute horizontal scale at destination t!
    pt0 = back_surface(s0, t)
    pt_s = back_surface(min(0.98, s0 + eps_s), t)
    scale_s = (pt_s - pt0).length / eps_s
    s = clamp(s0 + dx / max(scale_s, 0.5), -0.96, 0.96)
    return s, t


def back_uv(s, t, p_world):
    """Shared continuous back UV projection across Yoke, Fall, and Train."""
    u = clamp(0.5 + p_world.x / 8.8, 0.02, 0.98)
    v = clamp(0.94 - 0.90 * t, 0.02, 0.98)
    return (u, v)


# ---------------------------------------------------------------------------
# High Open Storybook Collar Surface (in Roblox world coords, part of Yoke)
# ---------------------------------------------------------------------------

def collar_surface(s, tc):
    """High dramatic open storybook collar standing behind the neck in two sweeping points."""
    max_ang = math.radians(124.0)
    ang = s * max_ang

    # Two iconic sculpted wing-like points behind ears/shoulders (|s| ~ 0.56)
    peak = exp(-((abs(s) - 0.55) / 0.23) ** 2)
    front_taper = 1.0 - 0.84 * smoothstep(0.66, 1.0, abs(s))
    center_dip = -0.22 * exp(-((s / 0.22) ** 2))

    col_height = (0.76 + 0.72 * peak + center_dip) * front_taper + 0.14 * (1.0 - front_taper)

    # Base seats cleanly into the Yoke shoulder neckline
    base_r = 0.72 + 0.08 * (1.0 - abs(s))
    flare = tc * (0.28 + 0.30 * peak) * front_taper + (tc ** 2) * 0.11 * front_taper
    r = base_r + flare + 0.05 * (tc ** 3) * front_taper

    x = r * sin(ang)
    z_center = -0.10
    z = z_center + r * cos(ang)
    y_base = 4.22 - 0.22 * smoothstep(0.55, 1.0, abs(s))
    y = y_base + tc * col_height

    flute = 0.024 * sin(tc * pi) * cos(5.0 * pi * s) * front_taper
    x += flute * sin(ang)
    z += flute * cos(ang)
    return Vector((x, y, z))


def collar_frame(s, tc):
    eps = 0.003
    p = collar_surface(s, tc)
    ps = (collar_surface(min(1.0, s + eps), tc) - collar_surface(max(-1.0, s - eps), tc)).normalized()
    pt = (collar_surface(s, min(1.0, tc + eps)) - collar_surface(s, max(0.0, tc - eps))).normalized()
    n = pt.cross(ps).normalized()
    radial = Vector((p.x, 0.0, p.z + 0.10))
    if radial.length > 1e-4 and n.dot(radial) < 0:
        n = -n
    return p, ps, pt, n


# ---------------------------------------------------------------------------
# Wing Side-Panel Surface (in Wing local Roblox coords, origin at shoulder)
# Symmetric around Z = 0 so RotY(180 deg) mirrors Right -> Left cleanly!
# ---------------------------------------------------------------------------

def wing_bounds_x(v):
    """Return (x_inner, x_outer) width bounds along wing length v in [0, 1].

    Rounded graceful shoulder cap at v=0, sweeping arch along +X leading edge,
    5 lush crescent-feathered scallops along -X trailing edge, tapering to tip at y=-8.75.
    """
    # Smoothly rounded shoulder root taper at very top (v < 0.08) so top isn't a flat bar
    root_round = smoothstep(0.0, 0.075, v) ** 0.55
    x_outer = (
        0.18 + 0.42 * root_round
        + 1.72 * sin(pi * (v ** 0.72))
        + 0.28 * sin(2.0 * pi * v) * (1.0 - v)
        - 0.12 * (v ** 2)
    )
    base_inner = -0.14 - 0.34 * root_round - 0.88 * sin(pi * (v ** 0.82)) + 0.48 * (v ** 1.8)
    sc_mask = smoothstep(0.14, 0.28, v) * (1.0 - smoothstep(0.88, 1.0, v))
    scallop = -0.38 * ((0.5 + 0.5 * cos(10.0 * pi * v)) ** 1.35) * sc_mask
    x_inner = base_inner + scallop
    return x_inner, x_outer


def wing_surface(u, v):
    """Wing mid-surface in Wing local Roblox coords (length = 9.0 studs)."""
    x_in, x_out = wing_bounds_x(v)
    x = 0.5 * (x_in + x_out) + 0.5 * (x_out - x_in) * u
    # Round shoulder crown slightly upward at center u=0, v=0
    crown_y = 0.16 * (1.0 - u * u) * (1.0 - smoothstep(0.0, 0.12, v))
    y = 0.18 + crown_y - 8.95 * v
    y += 0.26 * (1.0 - u) * 0.5 * (v ** 2.2) * (1.0 - v) * 3.0
    return Vector((x, y, 0.0))


def wing_half_thickness(u, v):
    base = 0.036
    rib_env = smoothstep(0.06, 0.24, v) * (1.0 - 0.45 * smoothstep(0.86, 1.0, v))
    ribs = 0.044 * rib_env * (0.5 + 0.5 * cos(4.0 * pi * u))
    edge_roll = 0.022 * smoothstep(0.76, 1.0, abs(u))
    tip_taper = 1.0 - 0.35 * smoothstep(0.92, 1.0, v)
    return (base + ribs + edge_roll) * tip_taper


def wing_uv(u, v, p_local):
    uu = clamp(0.04 + 0.92 * ((p_local.x + 1.55) / 3.90), 0.02, 0.98)
    vv = clamp(0.04 + 0.92 * (1.0 - v), 0.02, 0.98)
    return (uu, vv)


# ---------------------------------------------------------------------------
# Mesh Builder (Manifold, Mixed Smooth/Flat Shading, Validated UVs)
# ---------------------------------------------------------------------------

class MeshBuilder:
    def __init__(self, origin_rbx=Vector((0, 0, 0))):
        self.origin = origin_rbx
        self.verts = []
        self.faces = []
        self.uvs = []
        self.smooth = []

    def add_vert(self, p_rbx, uv=(0.5, 0.5)):
        local = p_rbx - self.origin
        bl = rbx_to_bl(local)
        self.verts.append((bl.x, bl.y, bl.z))
        self.uvs.append((clamp(uv[0], 0.0, 1.0), clamp(uv[1], 0.0, 1.0)))
        return len(self.verts) - 1

    def add_face(self, idxs, is_smooth=True):
        self.faces.append(tuple(idxs))
        self.smooth.append(is_smooth)

    def add_cloth_shell(self, rows, cols, eval_frame, half_thick_fn, uv_fn):
        grids = []
        for sign in (1, -1):
            grid = []
            for j in range(rows + 1):
                v = j / rows
                row = []
                for i in range(cols + 1):
                    u = 2.0 * i / cols - 1.0
                    p, ts, tt, n = eval_frame(u, v)
                    ht = half_thick_fn(u, v)
                    edge_d = max(abs(u), abs(2.0 * v - 1.0))
                    edge_boost = 1.0 + 0.18 * smoothstep(0.88, 1.0, edge_d)
                    pos = p + n * (sign * ht * edge_boost)
                    row.append(self.add_vert(pos, uv_fn(u, v, p)))
                grid.append(row)
            grids.append(grid)

            for j in range(rows):
                for i in range(cols):
                    if sign == 1:
                        self.add_face((grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]), True)
                    else:
                        self.add_face((grid[j][i], grid[j + 1][i], grid[j + 1][i + 1], grid[j][i + 1]), True)

        def border_indices(grid):
            top = grid[0][:-1]
            right = [r[-1] for r in grid[:-1]]
            bottom = grid[-1][:0:-1]
            left = [r[0] for r in grid[:0:-1]]
            return top + right + bottom + left

        def border_uv_params():
            pts = []
            for i in range(cols):
                pts.append((2.0 * i / cols - 1.0, 0.0))
            for j in range(rows):
                pts.append((1.0, j / rows))
            for i in range(cols, 0, -1):
                pts.append((2.0 * i / cols - 1.0, 1.0))
            for j in range(rows, 0, -1):
                pts.append((-1.0, j / rows))
            return pts

        b_out = border_indices(grids[0])
        b_in = border_indices(grids[1])
        b_params = border_uv_params()
        b_mid = []
        for u, v in b_params:
            p, ts, tt, n = eval_frame(u, v)
            ht = half_thick_fn(u, v)
            out_dir = Vector((0, 0, 0))
            if abs(u + 1.0) < 1e-6:
                out_dir -= ts
            elif abs(u - 1.0) < 1e-6:
                out_dir += ts
            if abs(v) < 1e-6:
                out_dir -= tt
            elif abs(v - 1.0) < 1e-6:
                out_dir += tt
            if out_dir.length > 1e-6:
                out_dir.normalize()
            pos = p + out_dir * (ht * 0.55)
            b_mid.append(self.add_vert(pos, uv_fn(u, v, p)))

        n_b = len(b_params)
        for k in range(n_b):
            kn = (k + 1) % n_b
            self.add_face((b_out[k], b_out[kn], b_mid[kn], b_mid[k]), True)
            self.add_face((b_mid[k], b_mid[kn], b_in[kn], b_in[k]), True)

    def add_tube(self, points, radii, sides=6, closed=False, is_smooth=True, up_hint=Vector((0, 1, 0))):
        n_pts = len(points)
        if n_pts < 2:
            return
        rings = []
        prev_n = None
        for i in range(n_pts):
            p = points[i]
            if closed:
                t = (points[(i + 1) % n_pts] - points[(i - 1) % n_pts])
            else:
                t = (points[min(i + 1, n_pts - 1)] - points[max(i - 1, 0)])
            if t.length < 1e-7:
                t = Vector((1, 0, 0))
            else:
                t.normalize()
            if prev_n is None:
                ref = up_hint if abs(t.dot(up_hint)) < 0.92 else Vector((1, 0, 0))
                if abs(t.dot(ref)) > 0.92:
                    ref = Vector((0, 0, 1))
                b = t.cross(ref).normalized()
                n = b.cross(t).normalized()
            else:
                n = prev_n - t * prev_n.dot(t)
                if n.length < 1e-6:
                    ref = Vector((0, 1, 0)) if abs(t.y) < 0.9 else Vector((1, 0, 0))
                    n = t.cross(ref).normalized()
                else:
                    n.normalize()
                b = t.cross(n).normalized()
            prev_n = n
            r = radii[i] if isinstance(radii, (list, tuple)) else radii
            ring = []
            for j in range(sides):
                ang = tau * j / sides
                off = n * (r * cos(ang)) + b * (r * sin(ang))
                ring.append(self.add_vert(p + off, (j / sides, i / max(1, n_pts - 1))))
            rings.append(ring)

        count = n_pts if closed else n_pts - 1
        for i in range(count):
            a = rings[i]
            b = rings[(i + 1) % n_pts]
            for j in range(sides):
                jn = (j + 1) % sides
                self.add_face((a[j], a[jn], b[jn], b[j]), is_smooth)
        if not closed:
            t0 = (points[1] - points[0]).normalized()
            r0 = radii[0] if isinstance(radii, (list, tuple)) else radii
            c0 = self.add_vert(points[0] - t0 * (r0 * 0.45), (0.5, 0.0))
            for j in range(sides):
                jn = (j + 1) % sides
                self.add_face((rings[0][jn], rings[0][j], c0), is_smooth)

            t1 = (points[-1] - points[-2]).normalized()
            r1 = radii[-1] if isinstance(radii, (list, tuple)) else radii
            c1 = self.add_vert(points[-1] + t1 * (r1 * 0.45), (0.5, 1.0))
            for j in range(sides):
                jn = (j + 1) % sides
                self.add_face((rings[-1][j], rings[-1][jn], c1), is_smooth)

    def add_sphere(self, center, radius, u_seg=12, v_seg=8, is_smooth=True):
        top = self.add_vert(center + Vector((0, radius, 0)), (0.5, 1.0))
        bot = self.add_vert(center - Vector((0, radius, 0)), (0.5, 0.0))
        rings = []
        for j in range(1, v_seg):
            phi = pi * j / v_seg
            y = radius * cos(phi)
            rr = radius * sin(phi)
            ring = []
            for i in range(u_seg):
                th = tau * i / u_seg
                p = center + Vector((rr * cos(th), y, rr * sin(th)))
                ring.append(self.add_vert(p, (i / u_seg, 1.0 - j / v_seg)))
            rings.append(ring)
        for i in range(u_seg):
            inext = (i + 1) % u_seg
            self.add_face((top, rings[0][inext], rings[0][i]), is_smooth)
            self.add_face((bot, rings[-1][i], rings[-1][inext]), is_smooth)
        for j in range(len(rings) - 1):
            a, b = rings[j], rings[j + 1]
            for i in range(u_seg):
                inext = (i + 1) % u_seg
                self.add_face((a[i], a[inext], b[inext], b[i]), is_smooth)

    def add_star4(self, center, right, up, normal, rx, ry, depth, waist=0.26, is_smooth=False):
        # Orthonormalize frame so stars are never skewed on curved folds
        N = normal.normalized()
        R = (right - N * right.dot(N)).normalized()
        U = N.cross(R).normalized()
        if U.dot(up) < 0:
            U = -U
        ring = []
        for i in range(8):
            ang = i * pi / 4.0
            scale = 1.0 if i % 2 == 0 else waist
            p = center + R * (cos(ang) * rx * scale) + U * (sin(ang) * ry * scale)
            ring.append(self.add_vert(p, (0.5 + 0.45 * cos(ang), 0.5 + 0.45 * sin(ang))))
        top = self.add_vert(center + N * depth, (0.5, 0.5))
        bot = self.add_vert(center - N * depth, (0.5, 0.5))
        for i in range(8):
            inext = (i + 1) % 8
            self.add_face((ring[i], ring[inext], top), is_smooth)
            self.add_face((ring[inext], ring[i], bot), is_smooth)

    def add_star8(self, center, right, up, normal, r_long, r_short, r_valley, depth,
                  diag_long=True, is_smooth=False):
        """Eight-pointed starburst with short alternating rays (no dominant vertical/horizontal pair)."""
        N = normal.normalized()
        R = (right - N * right.dot(N)).normalized()
        U = N.cross(R).normalized()
        if U.dot(up) < 0:
            U = -U
        ring = []
        for i in range(16):
            ang = i * pi / 8.0
            if i % 2 == 1:
                rad = r_valley
            else:
                is_diag = (i % 4 == 2)
                rad = r_long if (is_diag == diag_long) else r_short
            p = center + R * (cos(ang) * rad) + U * (sin(ang) * rad)
            ring.append(self.add_vert(p, (0.5 + 0.45 * cos(ang), 0.5 + 0.45 * sin(ang))))
        top = self.add_vert(center + N * depth, (0.5, 0.5))
        bot = self.add_vert(center - N * depth, (0.5, 0.5))
        for i in range(16):
            inext = (i + 1) % 16
            self.add_face((ring[i], ring[inext], top), is_smooth)
            self.add_face((ring[inext], ring[i], bot), is_smooth)

    def add_faceted_orb(self, center, radius, subdivisions=1):
        """Geodesic faceted celestial orb (subdivided icosahedron, flat-shaded, manifold)."""
        phi = (1.0 + sqrt(5.0)) * 0.5
        raw_verts = [
            Vector((-1,  phi, 0)), Vector(( 1,  phi, 0)), Vector((-1, -phi, 0)), Vector(( 1, -phi, 0)),
            Vector(( 0, -1,  phi)), Vector(( 0,  1,  phi)), Vector(( 0, -1, -phi)), Vector(( 0,  1, -phi)),
            Vector(( phi, 0, -1)), Vector(( phi, 0,  1)), Vector((-phi, 0, -1)), Vector((-phi, 0,  1)),
        ]
        unit_verts = [v.normalized() for v in raw_verts]
        tris = [
            (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
            (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
            (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
            (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
        ]
        for _ in range(subdivisions):
            mid_cache = {}
            new_tris = []

            def midpoint(a, b):
                key = (a, b) if a < b else (b, a)
                if key not in mid_cache:
                    unit_verts.append((unit_verts[a] + unit_verts[b]).normalized())
                    mid_cache[key] = len(unit_verts) - 1
                return mid_cache[key]

            for a, b, c in tris:
                ab = midpoint(a, b)
                bc = midpoint(b, c)
                ca = midpoint(c, a)
                new_tris.extend(((a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)))
            tris = new_tris

        v_idxs = []
        for u in unit_verts:
            uv_u = 0.5 + atan2(u.z, u.x) / tau
            uv_v = 0.5 + math.asin(clamp(u.y, -1.0, 1.0)) / pi
            v_idxs.append(self.add_vert(center + u * radius, (uv_u, uv_v)))
        for a, b, c in tris:
            self.add_face((v_idxs[a], v_idxs[b], v_idxs[c]), False)

    def add_flame_drop(self, base_pos, axis_up, height, max_r, sides=10, is_smooth=True):
        """Slim sculpted celestial flame-shaped drop (full lower teardrop belly tapering to a crisp flame tip)."""
        U = axis_up.normalized()
        ref = Vector((1, 0, 0)) if abs(U.x) < 0.9 else Vector((0, 0, 1))
        R = U.cross(ref).normalized()
        B = U.cross(R).normalized()

        fracs = (0.05, 0.14, 0.26, 0.42, 0.60, 0.78, 0.91)
        raw_r = [sin(pi * (f ** 0.52)) * (1.0 - 0.36 * f) for f in fracs]
        peak = max(raw_r)
        radii = [max_r * (rv / peak) for rv in raw_r]

        v_bot = self.add_vert(base_pos, (0.5, 0.0))
        v_top = self.add_vert(base_pos + U * height, (0.5, 1.0))
        rings = []
        for f, rr in zip(fracs, radii):
            c = base_pos + U * (height * f)
            ring = []
            for j in range(sides):
                ang = tau * j / sides
                p = c + R * (rr * cos(ang)) + B * (rr * sin(ang))
                ring.append(self.add_vert(p, (j / sides, f)))
            rings.append(ring)

        for j in range(sides):
            jn = (j + 1) % sides
            self.add_face((v_bot, rings[0][jn], rings[0][j]), is_smooth)
            self.add_face((rings[-1][j], rings[-1][jn], v_top), is_smooth)
        for k in range(len(rings) - 1):
            a, b = rings[k], rings[k + 1]
            for j in range(sides):
                jn = (j + 1) % sides
                self.add_face((a[j], a[jn], b[jn], b[j]), is_smooth)

    def add_collar_bezel(self, center, axis_up, radius, half_h, sides=8):
        """Small faceted bicone collar ring where a finial seats onto a spire tip."""
        U = axis_up.normalized()
        ref = Vector((1, 0, 0)) if abs(U.x) < 0.9 else Vector((0, 0, 1))
        R = U.cross(ref).normalized()
        B = U.cross(R).normalized()
        v_top = self.add_vert(center + U * half_h, (0.5, 1.0))
        v_bot = self.add_vert(center - U * half_h, (0.5, 0.0))
        ring = []
        for j in range(sides):
            ang = tau * j / sides
            p = center + R * (radius * cos(ang)) + B * (radius * sin(ang))
            ring.append(self.add_vert(p, (j / sides, 0.5)))
        for j in range(sides):
            jn = (j + 1) % sides
            self.add_face((ring[j], ring[jn], v_top), False)
            self.add_face((ring[jn], ring[j], v_bot), False)

    def add_crescent(self, center, right, up, normal, r_outer, r_inner, inner_shift,
                     depth, segs=24, rot_angle=0.0, is_smooth=True):
        N = normal.normalized()
        R0 = (right - N * right.dot(N)).normalized()
        U0 = N.cross(R0).normalized()
        if U0.dot(up) < 0:
            U0 = -U0
        ca, sa = cos(rot_angle), sin(rot_angle)
        R = R0 * ca + U0 * sa
        U = -R0 * sa + U0 * ca

        d = inner_shift
        x_int = (r_outer * r_outer - r_inner * r_inner + d * d) / (2.0 * d)
        x_int = clamp(x_int, -r_outer * 0.98, r_outer * 0.98)
        y_int = sqrt(max(1e-6, r_outer * r_outer - x_int * x_int))

        a_out_top = atan2(y_int, x_int)
        a_out_bot = tau - a_out_top
        a_in_top = atan2(y_int, x_int - d)
        a_in_bot = tau - a_in_top

        tip_top = self.add_vert(center + R * x_int + U * y_int, (0.5, 1.0))
        tip_bot = self.add_vert(center + R * x_int - U * y_int, (0.5, 0.0))

        rings = []
        for k in range(1, segs):
            f = k / segs
            ao = a_out_top + (a_out_bot - a_out_top) * f
            ai = a_in_top + (a_in_bot - a_in_top) * f
            p_out = center + R * (r_outer * cos(ao)) + U * (r_outer * sin(ao))
            p_in = center + R * (d + r_inner * cos(ai)) + U * (r_inner * sin(ai))
            p_mid = (p_out + p_in) * 0.5
            h = depth * (sin(pi * f) ** 0.72)
            v_out = self.add_vert(p_out, (0.1, f))
            v_top = self.add_vert(p_mid + N * h, (0.5, f))
            v_in = self.add_vert(p_in, (0.9, f))
            v_bot = self.add_vert(p_mid - N * h, (0.5, f))
            rings.append((v_out, v_top, v_in, v_bot))

        r0 = rings[0]
        for j in range(4):
            jn = (j + 1) % 4
            self.add_face((tip_top, r0[j], r0[jn]), is_smooth)
        for k in range(len(rings) - 1):
            a, b = rings[k], rings[k + 1]
            for j in range(4):
                jn = (j + 1) % 4
                self.add_face((a[j], b[j], b[jn], a[jn]), is_smooth)
        rl = rings[-1]
        for j in range(4):
            jn = (j + 1) % 4
            self.add_face((rl[j], tip_bot, rl[jn]), is_smooth)

    def add_disc(self, center, right, up, normal, radius, depth, segs=20, dome=True):
        N = normal.normalized()
        R = (right - N * right.dot(N)).normalized()
        U = N.cross(R).normalized()
        if U.dot(up) < 0:
            U = -U
        top_c = self.add_vert(center + N * depth, (0.5, 0.5))
        bot_c = self.add_vert(center - N * depth, (0.5, 0.5))
        r_mid = []
        r_rim = []
        for i in range(segs):
            ang = tau * i / segs
            d = R * cos(ang) + U * sin(ang)
            r_rim.append(self.add_vert(center + d * radius, (0.5 + 0.5 * cos(ang), 0.5 + 0.5 * sin(ang))))
            if dome:
                r_mid.append((
                    self.add_vert(center + d * (radius * 0.65) + N * (depth * 0.82), (0.5, 0.5)),
                    self.add_vert(center + d * (radius * 0.65) - N * (depth * 0.82), (0.5, 0.5)),
                ))
        for i in range(segs):
            inext = (i + 1) % segs
            if dome:
                self.add_face((top_c, r_mid[i][0], r_mid[inext][0]), True)
                self.add_face((r_mid[i][0], r_rim[i], r_rim[inext], r_mid[inext][0]), True)
                self.add_face((bot_c, r_mid[inext][1], r_mid[i][1]), True)
                self.add_face((r_mid[inext][1], r_rim[inext], r_rim[i], r_mid[i][1]), True)
            else:
                self.add_face((top_c, r_rim[i], r_rim[inext]), True)
                self.add_face((bot_c, r_rim[inext], r_rim[i]), True)

    def add_half_or_gibbous(self, center, right, up, normal, radius, depth, term_x, sign=1.0, segs=18):
        """Sculpted moon phase with semicircular limb + clean elliptic terminator (term_x in [-0.2, 0.75]).

        term_x = 0.0 -> crisp exact half-moon (D-shape);
        term_x = 0.52 -> plump gibbous moon!
        """
        N = normal.normalized()
        R = (right - N * right.dot(N)).normalized()
        U = N.cross(R).normalized()
        if U.dot(up) < 0:
            U = -U
        # Limb on -sign side (full semicircle), terminator on +sign side (scaled by term_x)
        cx_center = -sign * radius * (0.35 - 0.35 * term_x)
        top_c = self.add_vert(center + R * cx_center + N * depth, (0.5, 0.5))
        bot_c = self.add_vert(center + R * cx_center - N * depth, (0.5, 0.5))
        rim = []
        for i in range(segs):
            ang = tau * i / segs
            cx, cy = cos(ang), sin(ang)
            if cx * sign > 0:
                cx *= term_x
            p = center + R * (cx * radius) + U * (cy * radius)
            rim.append(self.add_vert(p, (0.5 + 0.45 * cx, 0.5 + 0.45 * cy)))
        for i in range(segs):
            inext = (i + 1) % segs
            self.add_face((top_c, rim[i], rim[inext]), True)
            self.add_face((bot_c, rim[inext], rim[i]), True)

    def add_moon_phase(self, center, right, up, normal, radius, phase_idx, depth, segs=16):
        """7 unmistakable sculpted lunar phases:
        0=wax crescent, 1=first quarter (half), 2=wax gibbous, 3=full, 4=wan gibbous, 5=last quarter, 6=wan crescent."""
        p = phase_idx % 7
        if p == 0:
            self.add_crescent(center, right, up, normal, radius, radius * 0.84, radius * 0.46, depth, segs, 0.0, True)
        elif p == 6:
            self.add_crescent(center, right, up, normal, radius, radius * 0.84, radius * 0.46, depth, segs, pi, True)
        elif p == 3:
            self.add_disc(center, right, up, normal, radius, depth, segs=max(16, segs), dome=True)
        elif p == 1:
            self.add_half_or_gibbous(center, right, up, normal, radius, depth, term_x=0.05, sign=1.0, segs=segs)
        elif p == 5:
            self.add_half_or_gibbous(center, right, up, normal, radius, depth, term_x=0.05, sign=-1.0, segs=segs)
        elif p == 2:
            self.add_half_or_gibbous(center, right, up, normal, radius, depth, term_x=0.52, sign=1.0, segs=segs)
        else:
            self.add_half_or_gibbous(center, right, up, normal, radius, depth, term_x=0.52, sign=-1.0, segs=segs)

    def add_ringed_planet(self, center, right, up, normal, radius, ring_r_in, ring_r_out,
                          tilt_deg=28.0, u_seg=16, v_seg=10, ring_segs=32):
        self.add_sphere(center, radius, u_seg=u_seg, v_seg=v_seg, is_smooth=True)
        tilt = math.radians(tilt_deg)
        r_axis = (right * cos(0.35) + up * sin(0.35)).normalized()
        u_axis = (normal * cos(tilt) + up * sin(tilt)).normalized()
        v_axis = r_axis.cross(u_axis).normalized()
        u_axis = v_axis.cross(r_axis).normalized()
        ring_n = r_axis.cross(u_axis).normalized()

        segs = ring_segs
        half_h = max(0.018, (ring_r_out - ring_r_in) * 0.22)
        rings = []
        for i in range(segs):
            ang = tau * i / segs
            d = r_axis * cos(ang) + u_axis * sin(ang)
            rm = 0.5 * (ring_r_in + ring_r_out)
            rings.append([
                self.add_vert(center + d * ring_r_in, (i / segs, 0.0)),
                self.add_vert(center + d * rm + ring_n * half_h, (i / segs, 0.25)),
                self.add_vert(center + d * ring_r_out, (i / segs, 0.5)),
                self.add_vert(center + d * rm - ring_n * half_h, (i / segs, 0.75)),
            ])
        for i in range(segs):
            a = rings[i]
            b = rings[(i + 1) % segs]
            for j in range(4):
                jn = (j + 1) % 4
                self.add_face((a[j], b[j], b[jn], a[jn]), True)

    def add_surface_curve(self, st_points, radii, surface_fn, proud=0.058, sides=6, closed=False):
        pts = []
        for s, t in st_points:
            p, ts, tt, n = surface_fn(s, t)
            pts.append(p + n * proud)
        self.add_tube(pts, radii, sides=sides, closed=closed, is_smooth=True)

    def build_object(self, name, max_tris=9000):
        data = bpy.data.meshes.new(name)
        data.from_pydata(self.verts, [], self.faces)
        assert not data.validate(), f"Mesh validation failed: {name}"
        assert len(data.polygons) == len(self.smooth)
        for poly, sm in zip(data.polygons, self.smooth):
            poly.use_smooth = sm

        uv_layer = data.uv_layers.new(name="UVMap")
        for loop in data.loops:
            uv_layer.uv[loop.index].vector = self.uvs[loop.vertex_index]

        bm = bmesh.new()
        bm.from_mesh(data)
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        non_man = [e for e in bm.edges if not (e.is_manifold and e.is_contiguous)]
        assert len(non_man) == 0, f"{name}: {len(non_man)} non-manifold/non-contiguous edges"
        bad_area = [f for f in bm.faces if f.calc_area() <= 1e-9]
        assert len(bad_area) == 0, f"{name}: {len(bad_area)} degenerate faces"
        bm.to_mesh(data)
        bm.free()

        data.calc_loop_triangles()
        tris = len(data.loop_triangles)
        assert 0 < tris < max_tris, f"{name}: {tris} tris (limit {max_tris})"

        ob = bpy.data.objects.new(name, data)
        bpy.context.collection.objects.link(ob)
        return ob, tris


# ---------------------------------------------------------------------------
# Piece Builders
# ---------------------------------------------------------------------------

def yoke_t_end(s):
    """Graceful royal scalloped lower hem of the Yoke draping over the Fall."""
    return 0.258 + 0.025 * cos(pi * s) + 0.008 * cos(3.0 * pi * s)


def build_yoke():
    """MidnightMantleYoke (skin): shoulders + upper back + high twin-pointed storybook collar."""
    mb = MeshBuilder(YOKE_ORIGIN)

    def yoke_frame(u, v):
        t_max = yoke_t_end(u)
        t = v * t_max
        overlap_lift = 0.038 * smoothstep(0.16, 0.26, t)
        return back_frame(u, t, layer_offset=overlap_lift)

    def yoke_uv(u, v, p):
        t = v * yoke_t_end(u)
        return back_uv(u, t, p)

    mb.add_cloth_shell(22, 32, yoke_frame, lambda u, v: 0.036, yoke_uv)

    def col_uv(u, v, p):
        uu = clamp(0.5 + p.x / 3.4, 0.12, 0.88)
        vv = clamp(0.92 + 0.06 * v, 0.91, 0.98)
        return (uu, vv)

    mb.add_cloth_shell(14, 40, collar_frame, lambda u, v: 0.036 + 0.010 * smoothstep(0.75, 1.0, v), col_uv)

    return mb.build_object(PREFIX + "Yoke", max_tris=9000)


def build_yoke_inlay():
    """MidnightMantleYokeInlay: sculpted shoulder crescent pauldrons, collar & hem moon-phase border, crisp rayed sun."""
    mb = MeshBuilder(YOKE_ORIGIN)

    def yf(s, t):
        overlap_lift = 0.038 * smoothstep(0.16, 0.26, t)
        return back_frame(s, t, layer_offset=overlap_lift)

    proud = 0.062

    # 1. High Collar golden rim piping + double-sided inner border rail + moon phases & stars
    col_top = [collar_surface(-1.0 + 2.0 * i / 48, 1.0) for i in range(49)]
    col_top_n = [collar_frame(-1.0 + 2.0 * i / 48, 1.0)[3] for i in range(49)]
    mb.add_tube([p + n * 0.016 for p, n in zip(col_top, col_top_n)], 0.044, sides=6)

    for face_sign in (1.0, -1.0):
        col_rail = []
        for i in range(45):
            s = -0.96 + 1.92 * i / 44
            p, ps, pt, n = collar_frame(s, 0.70)
            col_rail.append(p + n * (face_sign * 0.054))
        mb.add_tube(col_rail, 0.028, sides=5)

        collar_slots = (-0.70, -0.54, -0.36, -0.18, 0.0, 0.18, 0.36, 0.54, 0.70)
        for idx, s in enumerate(collar_slots):
            p, ps, pt, n = collar_frame(s, 0.85)
            pos = p + n * (face_sign * 0.058)
            n_use = n * face_sign
            if idx % 2 == 0:
                mb.add_moon_phase(pos, ps, pt, n_use, 0.105, idx // 2 + 1, 0.030, segs=12)
            else:
                mb.add_star4(pos, ps, pt, n_use, 0.11, 0.14, 0.032, waist=0.28)

    # 2. Yoke lower hem double piping & side borders (cleanly mitered corners!)
    hem_pts = [(-1.0 + 2.0 * i / 40, yoke_t_end(-1.0 + 2.0 * i / 40)) for i in range(41)]
    mb.add_surface_curve(hem_pts, 0.048, yf, proud=proud, sides=6)
    hem_inner = [(-0.83 + 1.66 * i / 34, yoke_t_end(-0.83 + 1.66 * i / 34) - 0.022) for i in range(35)]
    mb.add_surface_curve(hem_inner, 0.028, yf, proud=proud, sides=5)

    for sign in (-1.0, 1.0):
        side_pts = [(sign * 0.99, 0.02 + (yoke_t_end(sign) - 0.02) * i / 16) for i in range(17)]
        mb.add_surface_curve(side_pts, 0.048, yf, proud=proud, sides=6)
        t_in_end = yoke_t_end(sign * 0.83) - 0.022
        side_in = [(sign * 0.83, 0.05 + (t_in_end - 0.05) * i / 14) for i in range(15)]
        mb.add_surface_curve(side_in, 0.028, yf, proud=proud, sides=5)
        for k, t_m in enumerate((0.095, 0.155, 0.215)):
            p, ts, tt, n = yf(sign * 0.91, t_m)
            pos = p + n * (proud + 0.010)
            if k % 2 == 0:
                mb.add_moon_phase(pos, ts, -tt, n, 0.105, k + (0 if sign < 0 else 4), 0.032, segs=12)
            else:
                mb.add_star4(pos, ts, -tt, n, 0.095, 0.12, 0.032)

    # 3. Sculpted Crescent Moon Shoulder Pauldrons — flatly hugging the rounded shoulder domes!
    for sign in (-1.0, 1.0):
        p_sh, ts_sh, tt_sh, n_sh = yf(sign * 0.84, 0.030)
        N = (n_sh * 0.62 + Vector((sign * 0.30, 0.82, 0.22))).normalized()
        U = (Vector((0.0, 0.18, 1.0)) - N * Vector((0.0, 0.18, 1.0)).dot(N)).normalized()
        R = U.cross(N).normalized()
        if R.x * sign < 0:
            R = -R
        sh_c = p_sh + N * 0.068 + Vector((sign * 0.04, 0.04, -0.01))
        mb.add_crescent(sh_c, R, U, N, r_outer=0.50, r_inner=0.365, inner_shift=0.21,
                        depth=0.088, segs=24, rot_angle=math.radians(-12.0 if sign > 0 else 12.0), is_smooth=True)
        star_pos = sh_c + R * 0.15 + N * 0.02
        mb.add_star4(star_pos, R, U, N, 0.17, 0.20, 0.048, waist=0.26)

    # 4. Great Metric-Round Rayed Sun at the Shoulder Blades (center s=0, t=0.128)
    sun_s, sun_t = 0.0, 0.128
    sun_p, sun_ts, sun_tt, sun_n = yf(sun_s, sun_t)
    sun_c = sun_p + sun_n * (proud + 0.014)
    sun_up = (-sun_tt).normalized()
    sun_rt = sun_up.cross(sun_n).normalized()

    mb.add_disc(sun_c, sun_rt, sun_up, sun_n, radius=0.27, depth=0.068, segs=24, dome=True)
    mb.add_star4(sun_c + sun_n * 0.048, sun_rt, sun_up, sun_n, 0.18, 0.18, 0.038, waist=0.30, is_smooth=False)

    halo_r = 0.36
    halo_pts = []
    for i in range(36):
        ang = tau * i / 36
        ss, tt = back_metric_to_st(sun_s, sun_t, halo_r * cos(ang), halo_r * sin(ang))
        p, _, _, n = yf(ss, clamp(tt, 0.02, 0.24))
        halo_pts.append(p + n * (proud + 0.016))
    mb.add_tube(halo_pts, 0.042, sides=6, closed=True)

    # 16 alternating sculpted rays anchored solidly into the halo ring (metric-round, generously proud!)
    for i in range(16):
        ang = tau * i / 16
        is_long = (i % 2 == 0)
        r0 = halo_r - 0.03
        r1 = 0.90 if is_long else 0.62
        rm = r0 + (r1 - r0) * 0.32

        s0, t0 = back_metric_to_st(sun_s, sun_t, r0 * cos(ang), r0 * sin(ang))
        sm, tm = back_metric_to_st(sun_s, sun_t, rm * cos(ang), rm * sin(ang))
        s1, t1 = back_metric_to_st(sun_s, sun_t, r1 * cos(ang), r1 * sin(ang))

        p0, _, _, n0 = yf(clamp(s0, -0.80, 0.80), clamp(t0, 0.02, 0.244))
        pm, _, _, nm = yf(clamp(sm, -0.80, 0.80), clamp(tm, 0.02, 0.244))
        p1, _, _, n1 = yf(clamp(s1, -0.80, 0.80), clamp(t1, 0.02, 0.244))
        q0 = p0 + n0 * (proud + 0.024)
        qm = pm + nm * (proud + 0.038)
        q1 = p1 + n1 * (proud + 0.028)

        ray_dir = (q1 - q0).normalized()
        side_dir = ray_dir.cross(nm).normalized()
        w_base = 0.074 if is_long else 0.052
        h_mid = 0.048 if is_long else 0.036

        v_base = mb.add_vert(q0)
        v_tip = mb.add_vert(q1)
        v_l = mb.add_vert(qm - side_dir * w_base)
        v_r = mb.add_vert(qm + side_dir * w_base)
        v_top = mb.add_vert(qm + nm * h_mid)
        v_bot = mb.add_vert(qm - nm * (h_mid * 0.35))
        ring_v = (v_l, v_top, v_r, v_bot)
        for j in range(4):
            jn = (j + 1) % 4
            mb.add_face((v_base, ring_v[j], ring_v[jn]), False)
            mb.add_face((ring_v[j], v_tip, ring_v[jn]), False)

        if is_long:
            sb, tb = back_metric_to_st(sun_s, sun_t, (r1 + 0.12) * cos(ang), (r1 + 0.12) * sin(ang))
            pb, _, _, nb = yf(clamp(sb, -0.78, 0.78), clamp(tb, 0.02, 0.242))
            mb.add_sphere(pb + nb * (proud + 0.028), 0.044, u_seg=8, v_seg=6)

    # 5. Delicate star accents along lower scalloped yoke hem
    for idx, s in enumerate((-0.66, -0.44, -0.22, 0.0, 0.22, 0.44, 0.66)):
        t_h = yoke_t_end(s) - 0.011
        p, ts, tt, n = yf(s, t_h)
        pos = p + n * (proud + 0.008)
        if idx % 2 == 1:
            mb.add_star4(pos, ts, -tt, n, 0.085, 0.10, 0.028)
        else:
            mb.add_sphere(pos, 0.042, u_seg=8, v_seg=6)

    return mb.build_object(PREFIX + "YokeInlay", max_tris=9000)


def build_fall():
    """MidnightMantleFall (skin): waist to ground with deep lush organ-pipe folds."""
    mb = MeshBuilder(FALL_ORIGIN)
    t0, t1 = 0.185, 0.570

    def fall_frame(u, v):
        t = t0 + (t1 - t0) * v
        lift = -0.014 * (1.0 - smoothstep(0.185, 0.275, t)) + 0.036 * smoothstep(0.49, 0.570, t)
        return back_frame(u, t, layer_offset=lift)

    def fall_uv(u, v, p):
        t = t0 + (t1 - t0) * v
        return back_uv(u, t, p)

    mb.add_cloth_shell(26, 36, fall_frame, lambda u, v: 0.036, fall_uv)
    return mb.build_object(PREFIX + "Fall", max_tris=9000)


def build_fall_inlay():
    """MidnightMantleFallInlay: perfectly smooth metric-round concentric orbits with ringed planet, flowing constellations, moon-phase borders."""
    mb = MeshBuilder(FALL_ORIGIN)
    t0, t1 = 0.185, 0.570

    def ff(s, t):
        lift = -0.014 * (1.0 - smoothstep(0.185, 0.275, t)) + 0.036 * smoothstep(0.49, 0.570, t)
        return back_frame(s, t, layer_offset=lift)

    proud = 0.068  # Generously proud so zero segments ever dip into velvet folds!

    # 1. Wide moon-phase borders along left & right side hems of the Fall
    for sign in (-1.0, 1.0):
        outer_pts = [(sign * 0.99, 0.25 + (t1 - 0.25) * i / 28) for i in range(29)]
        inner_pts = [(sign * 0.81, 0.26 + (t1 - 0.27) * i / 26) for i in range(27)]
        mb.add_surface_curve(outer_pts, 0.052, ff, proud=proud, sides=6)
        mb.add_surface_curve(inner_pts, 0.032, ff, proud=proud, sides=5)

        for k in range(7):
            tm = 0.28 + 0.044 * k
            p, ts, tt, n = ff(sign * 0.90, tm)
            pos = p + n * (proud + 0.012)
            if k % 2 == 0:
                mb.add_moon_phase(pos, ts, -tt, n, 0.14, (k // 2 + (0 if sign < 0 else 3)) % 7, 0.038, segs=14)
            else:
                mb.add_star4(pos, ts, -tt, n, 0.12, 0.15, 0.036)

    # 2. Silky Metric-Round Concentric Orbit Rings with Planets on mid Fall (zero clamping!)
    orb_s0, orb_t0 = 0.0, 0.410
    cp, cts, ctt, cn = ff(orb_s0, orb_t0)
    mb.add_star4(cp + cn * (proud + 0.018), cts, -ctt, cn, 0.24, 0.28, 0.058, waist=0.25)

    # Three perfectly circular metric-space concentric orbits (radii: 0.45, 0.82, 1.18 studs — 100% unclamped!)
    orbits = (
        (0.45, 0.038, 44),
        (0.82, 0.044, 56),
        (1.18, 0.042, 68),
    )
    for r_studs, tr, segs in orbits:
        pts = []
        for i in range(segs):
            ang = tau * i / segs
            ss, tt = back_metric_to_st(orb_s0, orb_t0, r_studs * cos(ang), r_studs * sin(ang))
            p, _, _, n = ff(clamp(ss, -0.78, 0.78), clamp(tt, 0.255, 0.562))
            pts.append(p + n * (proud + 0.014))
        mb.add_tube(pts, tr, sides=5, closed=True)

    # Hero Ringed Planet perched dramatically on the middle orbit (upper-right!)
    ang_sat = math.radians(-30.0)
    s_sat, t_sat = back_metric_to_st(orb_s0, orb_t0, 0.82 * cos(ang_sat), 0.82 * sin(ang_sat))
    ps, pts_t, ptt_t, pn = ff(s_sat, t_sat)
    mb.add_ringed_planet(ps + pn * (proud + 0.10), pts_t, -ptt_t, pn,
                         radius=0.18, ring_r_in=0.26, ring_r_out=0.39, tilt_deg=26.0,
                         u_seg=14, v_seg=8, ring_segs=28)

    # Crescent-crowned moon planet on outer orbit (lower-left!)
    ang_p2 = math.radians(144.0)
    s2, t2 = back_metric_to_st(orb_s0, orb_t0, 1.18 * cos(ang_p2), 1.18 * sin(ang_p2))
    p2, ts2, tt2, n2 = ff(s2, t2)
    mb.add_sphere(p2 + n2 * (proud + 0.08), 0.135, u_seg=12, v_seg=8)
    mb.add_crescent(p2 + n2 * (proud + 0.13), ts2, -tt2, n2, 0.22, 0.17, 0.095, 0.038, segs=16, rot_angle=0.5)

    # Inner orbit planet (upper-left) + outer orbit planet (lower-right)
    ang_p3 = math.radians(-145.0)
    s3, t3 = back_metric_to_st(orb_s0, orb_t0, 0.45 * cos(ang_p3), 0.45 * sin(ang_p3))
    p3, _, _, n3 = ff(s3, t3)
    mb.add_sphere(p3 + n3 * (proud + 0.058), 0.10, u_seg=10, v_seg=7)

    ang_p4 = math.radians(36.0)
    s4, t4 = back_metric_to_st(orb_s0, orb_t0, 1.18 * cos(ang_p4), 1.18 * sin(ang_p4))
    p4, _, _, n4 = ff(s4, t4)
    mb.add_sphere(p4 + n4 * (proud + 0.065), 0.115, u_seg=10, v_seg=7)

    # Cardinal 4-point compass stars seated directly on the outer orbit ring!
    for ang_deg in (0, 90, 180, 270):
        a = math.radians(ang_deg)
        sc, tc = back_metric_to_st(orb_s0, orb_t0, 1.18 * cos(a), 1.18 * sin(a))
        pc, ts, tt, n = ff(sc, tc)
        mb.add_star4(pc + n * (proud + 0.024), ts, -tt, n, 0.14, 0.16, 0.040)

    # 3. Flowing Constellation Figures (bead stars + crisp lines) framing the orbits!
    constellations = (
        ((-0.73, 0.30), (-0.64, 0.37), (-0.72, 0.45), (-0.54, 0.51), (-0.68, 0.55), (-0.36, 0.558)),
        ((0.73, 0.30), (0.64, 0.37), (0.72, 0.45), (0.54, 0.51), (0.68, 0.55), (0.36, 0.558)),
    )
    for nodes in constellations:
        for a, b in zip(nodes, nodes[1:]):
            seg_pts = [(a[0] + (b[0] - a[0]) * k / 8, a[1] + (b[1] - a[1]) * k / 8) for k in range(9)]
            mb.add_surface_curve(seg_pts, 0.028, ff, proud=proud + 0.010, sides=5)
        for idx, (sn, tn) in enumerate(nodes):
            p, ts, tt, n = ff(sn, tn)
            pos = p + n * (proud + 0.022)
            if idx % 2 == 1:
                mb.add_star4(pos, ts, -tt, n, 0.145, 0.175, 0.042)
            else:
                mb.add_sphere(pos, 0.072, u_seg=10, v_seg=6)

    return mb.build_object(PREFIX + "FallInlay", max_tris=9000)


def build_train():
    """MidnightMantleTrain (skin): 9 studs long, 8 wide, lush radiating waves & 7-lobe scalloped hem."""
    mb = MeshBuilder(TRAIN_ORIGIN)
    t0, t1 = 0.495, 1.00

    def train_frame(u, v):
        t = t0 + (t1 - t0) * v
        lift = -0.014 * (1.0 - smoothstep(0.495, 0.585, t))
        return back_frame(u, t, layer_offset=lift)

    def train_uv(u, v, p):
        t = t0 + (t1 - t0) * v
        return back_uv(u, t, p)

    mb.add_cloth_shell(34, 48, train_frame, lambda u, v: 0.036, train_uv)
    return mb.build_object(PREFIX + "Train", max_tris=9000)


def build_train_inlay():
    """MidnightMantleTrainInlay: wide moon-phase scalloped border, sweeping 3-strand comet, silky 4-arm spiral galaxy."""
    mb = MeshBuilder(TRAIN_ORIGIN)
    t0, t1 = 0.495, 1.00

    def tf(s, t):
        lift = -0.014 * (1.0 - smoothstep(0.495, 0.585, t))
        return back_frame(s, t, layer_offset=lift)

    proud = 0.064

    # 1. Wide Scalloped Hem Border (double golden piping + clear Phases of the Moon & stars)
    outer_hem = [(-1.0 + 2.0 * i / 72, 0.996) for i in range(73)]
    inner_hem = [(-0.96 + 1.92 * i / 64, 0.930) for i in range(65)]
    mb.add_surface_curve(outer_hem, 0.062, tf, proud=proud, sides=6)
    mb.add_surface_curve(inner_hem, 0.036, tf, proud=proud, sides=5)

    for sign in (-1.0, 1.0):
        s_out = [(sign * 0.995, 0.555 + (0.996 - 0.555) * i / 28) for i in range(29)]
        s_in = [(sign * 0.870, 0.565 + (0.930 - 0.565) * i / 24) for i in range(25)]
        mb.add_surface_curve(s_out, 0.058, tf, proud=proud, sides=6)
        mb.add_surface_curve(s_in, 0.034, tf, proud=proud, sides=5)
        for k in range(7):
            tm = 0.60 + 0.050 * k
            p, ts, tt, n = tf(sign * 0.932, tm)
            pos = p + n * (proud + 0.014)
            if k % 2 == 0:
                mb.add_moon_phase(pos, ts, -tt, n, 0.165, (k // 2 + (1 if sign < 0 else 4)) % 7, 0.044, segs=14)
            else:
                mb.add_star4(pos, ts, -tt, n, 0.145, 0.185, 0.042)

    # 7 distinct moon phases across the scalloped trailing hem (wax crescent -> full -> wan crescent) + 6 stars!
    moon_s_list = (-0.80, -0.54, -0.27, 0.0, 0.27, 0.54, 0.80)
    for idx, sm in enumerate(moon_s_list):
        p, ts, tt, n = tf(sm, 0.964)
        pos = p + n * (proud + 0.016)
        mb.add_moon_phase(pos, ts, -tt, n, 0.215, idx, 0.050, segs=16)
        if idx < len(moon_s_list) - 1:
            s_mid = 0.5 * (sm + moon_s_list[idx + 1])
            ps, tss, tts, ns = tf(s_mid, 0.960)
            mb.add_star4(ps + ns * (proud + 0.016), tss, -tts, ns, 0.155, 0.195, 0.044)

    # 2. Sweeping Comet across the Train with THREE CLEARLY SEPARATED, GRACEFUL TAIL STRANDS!
    head_s, head_t = 0.48, 0.69
    hp, hts, htt, hn = tf(head_s, head_t)
    hpos = hp + hn * (proud + 0.024)
    # Radiant 8-point starburst comet nucleus + gleaming orb + sleek parabolic coma arc
    mb.add_star4(hpos, hts, -htt, hn, 0.44, 0.44, 0.082, waist=0.22)
    mb.add_star4(hpos + hn * 0.015, (hts - htt).normalized(), (hts + htt).normalized(), hn, 0.28, 0.28, 0.062, waist=0.26)
    mb.add_sphere(hpos + hn * 0.02, 0.14, u_seg=12, v_seg=8)

    # Sleek parabolic coma bow hugging the leading (+s) side of the comet head
    coma_pts = []
    for i in range(19):
        u_c = -1.0 + 2.0 * i / 18  # -1..+1
        dx = 0.36 - 0.56 * (u_c * u_c)
        dy = 0.52 * u_c
        ss, tt = back_metric_to_st(head_s, head_t, dx, dy)
        p, _, _, n = tf(clamp(ss, -0.86, 0.86), clamp(tt, 0.56, 0.91))
        coma_pts.append(p + n * (proud + 0.016))
    mb.add_tube(coma_pts, [0.044 * (1.0 - 0.55 * abs(-1.0 + 2.0 * i / 18)) for i in range(19)], sides=5)

    # Three distinct graceful diverging tail ribbons sweeping diagonally from the comet head!
    # Fan immediately out in metric space so there is clean negative space between all three strands!
    strand_specs = (
        (-4.10, -0.92, -0.36, 0.050),  # Upper sweeping ribbon (curves gracefully up-left)
        (-4.55, -0.32, -0.05, 0.066),  # Hero central glowing ribbon
        (-3.85,  0.34,  0.30, 0.048),  # Lower sweeping ribbon (curves gracefully down-left)
    )
    for dx_end, dy_end, bow, r_base in strand_specs:
        pts = []
        rads = []
        n_steps = 32
        for i in range(n_steps + 1):
            f = i / n_steps
            dx = -0.18 + dx_end * (f ** 0.94)
            # Immediate smooth fan separation via sin(pi*f/2) + graceful S-sweep
            dy = dy_end * (f ** 0.80) + bow * sin(pi * f) + 0.08 * sin(2.0 * pi * f)
            ss, tt = back_metric_to_st(head_s, head_t, dx, dy)
            p, _, _, n = tf(clamp(ss, -0.85, 0.85), clamp(tt, 0.56, 0.91))
            pts.append(p + n * (proud + 0.014))
            rads.append(r_base * ((1.0 - f) ** 0.72) + 0.020)
        mb.add_tube(pts, rads, sides=5)

    # Sparkling comet dust stars & beads along the three-strand wake
    for (dx, dy, is_star) in (
        (-1.10, -0.58, True), (-2.15, -0.78, False), (-3.25, -0.95, True),
        (-1.55,  0.22, True), (-2.75,  0.40, False), (-3.55, -0.05, False),
        (-0.85,  0.48, False),
    ):
        ss, tt = back_metric_to_st(head_s, head_t, dx, dy)
        p, ts, tt_v, n = tf(clamp(ss, -0.84, 0.84), clamp(tt, 0.56, 0.91))
        if is_star:
            mb.add_star4(p + n * (proud + 0.018), ts, -tt_v, n, 0.135, 0.165, 0.038)
        else:
            mb.add_sphere(p + n * (proud + 0.018), 0.062, u_seg=8, v_seg=6)

    # 3. Grand Silky 4-Arm Galaxy Spiral near the end of the Train!
    gal_s, gal_t = -0.02, 0.835
    gp, gts, gtt, gn = tf(gal_s, gal_t)
    gpos = gp + gn * (proud + 0.026)
    # Rich layered starburst core + delicate inner galactic halo ring
    mb.add_star4(gpos, gts, -gtt, gn, 0.42, 0.42, 0.080, waist=0.25)
    mb.add_star4(gpos + gn * 0.012, (gts - gtt).normalized(), (gts + gtt).normalized(), gn, 0.25, 0.25, 0.062, waist=0.28)
    mb.add_sphere(gpos + gn * 0.024, 0.16, u_seg=12, v_seg=8)

    # 4 graceful sweeping logarithmic spiral arms in TRUE METRIC space
    for arm in range(4):
        is_primary = (arm % 2 == 0)
        base_ang = arm * pi / 2.0 + 0.32
        n_seg = 30 if is_primary else 24
        max_theta = 3.85 if is_primary else 2.85
        r_max = 1.72 if is_primary else 1.18

        pts = []
        rads = []
        for i in range(n_seg + 1):
            f = i / n_seg
            th = base_ang + max_theta * f
            rr = 0.16 + (r_max - 0.16) * (f ** 1.12)
            dx = rr * 1.18 * cos(th)
            dy = rr * 0.84 * sin(th)
            ss, tt = back_metric_to_st(gal_s, gal_t, dx, dy)
            p, _, _, n = tf(clamp(ss, -0.84, 0.84), clamp(tt, 0.72, 0.918))
            pts.append(p + n * (proud + 0.016))
            r_arm = (0.064 if is_primary else 0.044) * ((1.0 - f) ** 0.72) + 0.018
            rads.append(r_arm)
        mb.add_tube(pts, rads, sides=5)

        for frac in (0.34, 0.64, 0.92):
            th = base_ang + max_theta * frac
            rr = 0.16 + (r_max - 0.16) * (frac ** 1.12)
            ss, tt = back_metric_to_st(gal_s, gal_t, rr * 1.18 * cos(th), rr * 0.84 * sin(th))
            p, ts, tt_v, n = tf(clamp(ss, -0.84, 0.84), clamp(tt, 0.72, 0.918))
            if is_primary and frac > 0.55:
                mb.add_star4(p + n * (proud + 0.022), ts, -tt_v, n, 0.14, 0.16, 0.040)
            else:
                mb.add_sphere(p + n * (proud + 0.022), 0.062, u_seg=8, v_seg=6)

    # 4. Rich Organic Celestial Constellations framing lower-left and lower-right Train!
    train_constellations = (
        ((-0.78, 0.74), (-0.64, 0.79), (-0.75, 0.855), (-0.58, 0.895), (-0.42, 0.885)),
        ((0.78, 0.75), (0.65, 0.81), (0.76, 0.875), (0.58, 0.90), (0.44, 0.875)),
    )
    for nodes in train_constellations:
        for a, b in zip(nodes, nodes[1:]):
            seg = [(a[0] + (b[0] - a[0]) * k / 6, a[1] + (b[1] - a[1]) * k / 6) for k in range(7)]
            mb.add_surface_curve(seg, 0.028, tf, proud=proud + 0.008, sides=5)
        for idx, (sn, tn) in enumerate(nodes):
            p, ts, tt_v, n = tf(sn, tn)
            if idx in (1, 3):
                mb.add_star4(p + n * (proud + 0.020), ts, -tt_v, n, 0.16, 0.19, 0.044)
            else:
                mb.add_sphere(p + n * (proud + 0.020), 0.068, u_seg=8, v_seg=6)

    return mb.build_object(PREFIX + "TrainInlay", max_tris=9000)


def build_wing():
    """MidnightMantleWing (skin): 9-stud double-sided wing of night, rounded shoulder, 5 feathered scallops."""
    mb = MeshBuilder(Vector((0.0, 0.0, 0.0)))

    def wf(u, v):
        p = wing_surface(u, v)
        eps = 0.003
        pu = (wing_surface(min(1.0, u + eps), v) - wing_surface(max(-1.0, u - eps), v)).normalized()
        pv = (wing_surface(u, min(1.0, v + eps)) - wing_surface(u, max(0.0, v - eps))).normalized()
        return p, pu, pv, Vector((0.0, 0.0, 1.0))

    mb.add_cloth_shell(36, 20, wf, wing_half_thickness, wing_uv)
    return mb.build_object(PREFIX + "Wing", max_tris=9000)


def build_wing_inlay():
    """MidnightMantleWingInlay: clean uncluttered double-sided astral wing embroidery (both +Z and -Z faces!)."""
    mb = MeshBuilder(Vector((0.0, 0.0, 0.0)))

    # 1. Perimeter piping wrapping leading arch, rounded shoulder cap, and scalloped trailing hem
    top_pts = [wing_surface(-1.0 + 2.0 * i / 12, 0.0) for i in range(13)]
    lead_pts = [wing_surface(1.0, i / 34) for i in range(35)]
    trail_pts = [wing_surface(-1.0, i / 42) for i in range(43)]
    mb.add_tube(top_pts, 0.052, sides=6)
    mb.add_tube(lead_pts, [0.068 * (1.0 - 0.35 * i / 34) + 0.025 for i in range(35)], sides=6)
    mb.add_tube(trail_pts, [0.056 * (1.0 - 0.26 * i / 42) + 0.024 for i in range(43)], sides=6)

    # Faceted wingtip star jewel at the 9-stud tip
    tip_p = wing_surface(0.0, 1.0)
    mb.add_star4(tip_p, Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1)), 0.28, 0.42, 0.085, waist=0.25)

    # 2. Clean symmetric double-sided embroidery on BOTH +Z and -Z faces
    for z_sign in (1.0, -1.0):
        n_vec = Vector((0.0, 0.0, z_sign))
        rt_vec = Vector((1.0, 0.0, 0.0))
        up_vec = Vector((0.0, 1.0, 0.0))

        def w_pt(u, v, extra=0.022):
            p = wing_surface(u, v)
            z_off = wing_half_thickness(u, v) + extra
            return Vector((p.x, p.y, z_sign * z_off))

        # Inner border rails cleanly framing moon-phase hem & leading arch
        mb.add_tube([w_pt(-0.62, 0.10 + 0.84 * i / 30, 0.020) for i in range(31)], 0.030, sides=5)
        mb.add_tube([w_pt(0.76, 0.06 + 0.88 * i / 26, 0.020) for i in range(27)], 0.030, sides=5)

        # Wide moon-phase border along the 5 scalloped trailing lobes!
        for k in range(9):
            vv = 0.14 + 0.088 * k
            pos = w_pt(-0.81, vv, 0.024)
            if k % 2 == 0:
                mb.add_moon_phase(pos, rt_vec, up_vec, n_vec, 0.155, k // 2 + 1, 0.038, segs=12)
            else:
                mb.add_star4(pos, rt_vec, up_vec, n_vec, 0.13, 0.16, 0.038)

        # Clean non-overlapping golden wing ribs framing the open celestial emblem bays!
        # 1) Sweeping outer leading rib from shoulder root down to wingtip
        rib_out = [w_pt(0.54 + 0.14 * sin(pi * i / 22) - 0.35 * (i / 22) ** 2, 0.03 + 0.90 * i / 22, 0.020)
                   for i in range(23)]
        mb.add_tube(rib_out, [0.036 * (1.0 - 0.45 * i / 22) + 0.016 for i in range(23)], sides=5)
        # 2) Sweeping inner secondary rib curving cleanly left of the crescent moon, ending above the planet!
        rib_in = [w_pt(-0.22 - 0.16 * sin(pi * i / 14), 0.05 + 0.34 * i / 14, 0.020)
                  for i in range(15)]
        mb.add_tube(rib_in, [0.034 * (1.0 - 0.42 * i / 14) + 0.015 for i in range(15)], sides=5)
        mb.add_sphere(w_pt(-0.22, 0.39, 0.024), 0.050, u_seg=8, v_seg=5)

        # Hero Crescent Moon & Star emblem seated cleanly in the spacious upper wing bay!
        c_pos = w_pt(0.20, 0.26, 0.028)
        mb.add_crescent(c_pos, rt_vec, up_vec, n_vec, 0.48, 0.36, 0.21, 0.062, segs=22, rot_angle=-0.20)
        mb.add_star4(c_pos + Vector((0.16, 0.02, z_sign * 0.016)), rt_vec, up_vec, n_vec, 0.22, 0.26, 0.052)

        # Miniature Ringed Planet emblem cleanly proud in the open mid-wing bay (full unbroken Saturn ring!)
        p_pos = w_pt(-0.02, 0.48, 0.088)
        mb.add_ringed_planet(p_pos, rt_vec, up_vec, n_vec, radius=0.145,
                             ring_r_in=0.22, ring_r_out=0.33, tilt_deg=11.0,
                             u_seg=10, v_seg=6, ring_segs=24)

        # Clean Constellation arc down the lower wing blade (zero collisions!)
        w_nodes = (
            (0.28, 0.56), (-0.06, 0.65), (0.20, 0.74),
            (-0.16, 0.82), (0.04, 0.91),
        )
        for a, b in zip(w_nodes, w_nodes[1:]):
            seg = [w_pt(a[0] + (b[0] - a[0]) * k / 5, a[1] + (b[1] - a[1]) * k / 5, 0.020) for k in range(6)]
            mb.add_tube(seg, 0.026, sides=5)
        for idx, (un, vn) in enumerate(w_nodes):
            pos = w_pt(un, vn, 0.026)
            if idx % 2 == 1:
                mb.add_star4(pos, rt_vec, up_vec, n_vec, 0.15, 0.18, 0.042)
            else:
                mb.add_sphere(pos, 0.068, u_seg=8, v_seg=6)

    return mb.build_object(PREFIX + "WingInlay", max_tris=9000)


def build_clasp():
    """MidnightMantleClasp: refined glowing throat clasp — faceted 4-point star inside a crescent, connected filigree scrolls."""
    mb = MeshBuilder(Vector((0.0, 0.0, 0.0)))
    rt = Vector((1, 0, 0))
    up = Vector((0, 1, 0))
    fwd = Vector((0, 0, -1))

    # Sculpted cradling crescent moon
    mb.add_crescent(Vector((0.0, -0.02, 0.0)), rt, up, fwd,
                    r_outer=0.34, r_inner=0.24, inner_shift=0.155, depth=0.088,
                    segs=32, rot_angle=math.radians(90.0), is_smooth=True)

    # Tight outer crescent halo framing the base
    arc_pts = [
        Vector((0.40 * sin(a), -0.03 - 0.39 * cos(a), 0.010))
        for a in [math.radians(-76.0 + 152.0 * i / 26) for i in range(27)]
    ]
    mb.add_tube(arc_pts, [0.034 * (max(0.0, sin(pi * i / 26)) ** 0.55) + 0.012 for i in range(27)], sides=6)

    # Radiant faceted 4-point star nestled cleanly inside the crescent
    mb.add_star4(Vector((0.0, 0.075, -0.018)), rt, up, fwd, 0.27, 0.33, 0.080, waist=0.25, is_smooth=False)
    d1 = (rt + up).normalized()
    d2 = (-rt + up).normalized()
    mb.add_star4(Vector((0.0, 0.075, -0.018)), d1, d2, fwd, 0.135, 0.135, 0.088, waist=0.32, is_smooth=False)

    # Graceful connected left & right collar-fastening scrolls (pure haute-joaillerie silhouette!)
    for sign in (-1.0, 1.0):
        scroll = [
            Vector((sign * (0.28 + 0.28 * f), 0.03 + 0.10 * sin(pi * f), 0.04 * f))
            for f in [i / 10 for i in range(11)]
        ]
        mb.add_tube(scroll, [0.036 * (1.0 - 0.28 * i / 10) for i in range(11)], sides=6)
        mb.add_sphere(Vector((sign * 0.56, 0.03, 0.04)), 0.052, u_seg=10, v_seg=8)
        # Tiny faceted diamond star bead seated on the scroll crest
        mb.add_star4(Vector((sign * 0.42, 0.15, 0.01)), rt, up, fwd, 0.065, 0.080, 0.032, waist=0.30)

    return mb.build_object(PREFIX + "Clasp", max_tris=2500)


def build_crown():
    """MidnightMantleCrown: radius 1.1 double circlet, 7 varied celestial finials (8-point starburst, flame drops, crescents, faceted orbs), front crescent, tilted orbit ring with 3 planets."""
    mb = MeshBuilder(Vector((0.0, 0.0, 0.0)))

    # 1. Thin Double Circlet (radius 1.10, 32 segments >= 24)
    segs = 32
    for y_band, r_band, tube_r in ((-0.14, 1.06, 0.036), (0.07, 1.10, 0.040)):
        pts = [Vector((r_band * sin(tau * i / segs), y_band, -r_band * cos(tau * i / segs))) for i in range(segs)]
        mb.add_tube(pts, tube_r, sides=5, closed=True)

    # Delicate Gothic/celestial chevron filigree arches between the two circlets (7 bays = 14 diagonals)
    for i in range(14):
        a0 = tau * i / 14
        a1 = tau * (i + 1) / 14
        am = 0.5 * (a0 + a1)
        p_lo0 = Vector((1.06 * sin(a0), -0.14, -1.06 * cos(a0)))
        p_hi = Vector((1.10 * sin(am), 0.07, -1.10 * cos(am)))
        p_lo1 = Vector((1.06 * sin(a1), -0.14, -1.06 * cos(a1)))
        mb.add_tube([p_lo0, p_hi, p_lo1], 0.022, sides=4)

    # 2. Seven Tapered Spires of Alternating Height, topped with Varied Non-Cross Celestial Finials:
    #    idx 0 (front, tallest): 8-pointed radiant starburst (short alternating rays, diagonal longest)
    #    idx 1, 6 (front flanks): slim faceted flame-shaped drops
    #    idx 2, 5 (tall sides): tiny crescents lying on their back (upward lunar cups)
    #    idx 3, 4 (back pair): small geodesic faceted orbs
    spire_heights = (0.96, 0.54, 0.76, 0.48, 0.48, 0.76, 0.54)
    for idx in range(7):
        ang = tau * idx / 7.0
        h = spire_heights[idx]
        r_dir = Vector((sin(ang), 0.0, -cos(ang)))
        t_dir = Vector((cos(ang), 0.0, sin(ang)))
        up_dir = Vector((0.0, 1.0, 0.0))

        # Front spire sits slightly behind the crescent moon (r = 1.08 vs crescent at 1.21) so crescent reads 100% cleanly!
        r_base = 1.08 if idx == 0 else 1.10
        base_c = r_dir * r_base + Vector((0.0, 0.06, 0.0))
        mid_c = r_dir * (r_base + 0.03 + 0.04 * (h / 0.94)) + Vector((0.0, 0.06 + h * 0.45, 0.0))
        tip_c = r_dir * (r_base + 0.06 + 0.06 * (h / 0.94)) + Vector((0.0, 0.06 + h, 0.0))

        w0 = 0.088 if idx == 0 else (0.076 if h > 0.60 else 0.062)
        w1 = w0 * 0.48
        d0 = 0.044
        d1 = 0.030

        b_ring = [
            mb.add_vert(base_c - t_dir * w0),
            mb.add_vert(base_c + r_dir * d0),
            mb.add_vert(base_c + t_dir * w0),
            mb.add_vert(base_c - r_dir * d0),
        ]
        m_ring = [
            mb.add_vert(mid_c - t_dir * w1),
            mb.add_vert(mid_c + r_dir * d1),
            mb.add_vert(mid_c + t_dir * w1),
            mb.add_vert(mid_c - r_dir * d1),
        ]
        v_bot = mb.add_vert(base_c - up_dir * 0.08)
        v_tip = mb.add_vert(tip_c)
        for j in range(4):
            jn = (j + 1) % 4
            mb.add_face((v_bot, b_ring[jn], b_ring[j]), False)
            mb.add_face((b_ring[j], b_ring[jn], m_ring[jn], m_ring[j]), False)
            mb.add_face((m_ring[j], m_ring[jn], v_tip), False)

        # Varied celestial finials — none can read as a cross from any angle!
        if idx == 0:
            # Front tallest: 8-pointed starburst (short alternating rays, diagonals longest), seated cleanly onto spire
            star_pos = tip_c + up_dir * 0.129
            mb.add_star8(star_pos, t_dir, up_dir, r_dir,
                         r_long=0.192, r_short=0.150, r_valley=0.088, depth=0.056,
                         diag_long=True, is_smooth=False)
        elif idx in (1, 6):
            # Front flanks: slim sculpted flame-shaped drops seated cleanly onto spire tips
            mb.add_flame_drop(tip_c - up_dir * 0.028, up_dir, height=0.275, max_r=0.064,
                              sides=10, is_smooth=True)
        elif idx in (2, 5):
            # Tall side spires: slim vertical socket + tiny crescent lying on its back (upward lunar cup)
            mb.add_collar_bezel(tip_c - up_dir * 0.012, up_dir, radius=0.026, half_h=0.024, sides=8)
            cres_pos = tip_c + up_dir * 0.122
            mb.add_crescent(cres_pos, t_dir, up_dir, r_dir,
                            r_outer=0.150, r_inner=0.106, inner_shift=0.072, depth=0.044,
                            segs=18, rot_angle=math.radians(90.0), is_smooth=True)
        else:
            # Back pair (idx 3, 4): slim vertical socket + small geodesic faceted orb
            mb.add_collar_bezel(tip_c - up_dir * 0.012, up_dir, radius=0.025, half_h=0.022, sides=8)
            orb_pos = tip_c + up_dir * 0.066
            mb.add_faceted_orb(orb_pos, radius=0.084, subdivisions=1)

    # 3. Bold Sculpted Crescent Moon mounted proud on the Front (-Z) cradling an 8-point starburst jewel!
    front_c = Vector((0.0, 0.18, -1.21))
    mb.add_crescent(front_c, Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, -1)),
                    r_outer=0.36, r_inner=0.25, inner_shift=0.17, depth=0.075,
                    segs=24, rot_angle=math.radians(90.0), is_smooth=True)
    mb.add_star8(front_c + Vector((0.0, 0.11, -0.025)), Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, -1)),
                 r_long=0.135, r_short=0.105, r_valley=0.058, depth=0.044, diag_long=True, is_smooth=False)

    # 4. Thin Tilted Orbit Ring around the Crown carrying Three Tiny Planets!
    orb_r = 1.52
    tilt_m = rbx_rot_matrix(rx_deg=20.0, ry_deg=10.0, rz_deg=-15.0)
    orb_center = Vector((0.0, 0.28, 0.0))
    orb_segs = 32
    orb_pts = [
        orb_center + tilt_m @ Vector((orb_r * cos(tau * i / orb_segs), 0.0, orb_r * sin(tau * i / orb_segs)))
        for i in range(orb_segs)
    ]
    mb.add_tube(orb_pts, 0.032, sides=5, closed=True)

    planet_specs = (
        (math.radians(-42.0), 0.12, True),    # Front-right mini ringed planet!
        (math.radians(148.0), 0.095, False),  # Back-left planet
        (math.radians(-142.0), 0.075, False), # Front-left tiny moon-planet
    )
    for ang, pr, has_ring in planet_specs:
        pos = orb_center + tilt_m @ Vector((orb_r * cos(ang), 0.0, orb_r * sin(ang)))
        if has_ring:
            mb.add_ringed_planet(pos, Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, -1)),
                                 radius=pr, ring_r_in=pr * 1.48, ring_r_out=pr * 2.18, tilt_deg=30.0,
                                 u_seg=10, v_seg=6, ring_segs=24)
        else:
            mb.add_sphere(pos, pr, u_seg=8, v_seg=5)

    return mb.build_object(PREFIX + "Crown", max_tris=5000)


def build_star():
    """MidnightMantleStar: faceted 4-point celestial star (~1 unit across), crisp long tapering rays."""
    mb = MeshBuilder(Vector((0.0, 0.0, 0.0)))
    rt = Vector((1, 0, 0))
    up = Vector((0, 1, 0))
    fwd = Vector((0, 0, 1))

    outer_ring = []
    inner_ring = []
    for i in range(8):
        ang = i * pi / 4.0
        is_ray = (i % 2 == 0)
        r_out = 0.50 if is_ray else 0.145
        r_in = 0.18 if is_ray else 0.105
        z_in = 0.075 if is_ray else 0.058
        outer_ring.append(mb.add_vert(Vector((r_out * cos(ang), r_out * sin(ang), 0.0)),
                                      (0.5 + 0.5 * cos(ang), 0.5 + 0.5 * sin(ang))))
        inner_ring.append((
            mb.add_vert(Vector((r_in * cos(ang), r_in * sin(ang), z_in)),
                        (0.5 + 0.25 * cos(ang), 0.5 + 0.25 * sin(ang))),
            mb.add_vert(Vector((r_in * cos(ang), r_in * sin(ang), -z_in)),
                        (0.5 + 0.25 * cos(ang), 0.5 + 0.25 * sin(ang))),
        ))
    c_top = mb.add_vert(Vector((0.0, 0.0, 0.135)), (0.5, 0.5))
    c_bot = mb.add_vert(Vector((0.0, 0.0, -0.135)), (0.5, 0.5))

    for i in range(8):
        inext = (i + 1) % 8
        mb.add_face((c_top, inner_ring[i][0], inner_ring[inext][0]), False)
        mb.add_face((inner_ring[i][0], outer_ring[i], outer_ring[inext], inner_ring[inext][0]), False)
        mb.add_face((c_bot, inner_ring[inext][1], inner_ring[i][1]), False)
        mb.add_face((inner_ring[inext][1], outer_ring[inext], outer_ring[i], inner_ring[i][1]), False)

    d1 = (rt + up).normalized()
    d2 = (-rt + up).normalized()
    mb.add_star4(Vector((0, 0, 0)), d1, d2, fwd, 0.24, 0.24, 0.068, waist=0.30, is_smooth=False)

    return mb.build_object(PREFIX + "Star", max_tris=2500)


# ---------------------------------------------------------------------------
# Procedural Night-Sky Textures (MidnightMantleCloth.png & WingCloth.png)
# ---------------------------------------------------------------------------

def _value_noise(h, w, gh, gw, rng):
    grid = rng.random((gh + 1, gw + 1)).astype(np.float32)
    y = np.linspace(0, gh, h, endpoint=False, dtype=np.float32)
    x = np.linspace(0, gw, w, endpoint=False, dtype=np.float32)
    yi = np.floor(y).astype(np.int32)
    xi = np.floor(x).astype(np.int32)
    yf = y - yi
    xf = x - xi
    yf = yf * yf * (3.0 - 2.0 * yf)
    xf = xf * xf * (3.0 - 2.0 * xf)
    v00 = grid[yi[:, None], xi[None, :]]
    v10 = grid[yi[:, None], (xi + 1)[None, :]]
    v01 = grid[(yi + 1)[:, None], xi[None, :]]
    v11 = grid[(yi + 1)[:, None], (xi + 1)[None, :]]
    top = v00 * (1.0 - xf[None, :]) + v10 * xf[None, :]
    bot = v01 * (1.0 - xf[None, :]) + v11 * xf[None, :]
    return top * (1.0 - yf[:, None]) + bot * yf[:, None]


def _fbm(h, w, octaves, seed):
    rng = np.random.default_rng(seed)
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 0.5
    tot = 0.0
    for gh, gw in octaves:
        acc += amp * _value_noise(h, w, gh, gw, rng)
        tot += amp
        amp *= 0.52
    return acc / tot


def _paint_sky_texture(filepath, width, height, seed, is_wing=False):
    """Generate rich storybook night-sky cloth texture (white=bright light, black=invisible)."""
    rng = np.random.default_rng(seed)
    u = np.linspace(0.0, 1.0, width, dtype=np.float32)[None, :]
    v = np.linspace(0.0, 1.0, height, dtype=np.float32)[:, None]

    octs = [(4, 4), (9, 9), (19, 19), (38, 38), (76, 76)] if not is_wing else [(8, 4), (16, 8), (32, 16), (64, 32)]
    n1 = _fbm(height, width, octs, seed + 1)
    n2 = _fbm(height, width, octs, seed + 2)
    dust = _fbm(height, width, octs, seed + 3)

    # Diagonal Milky Way flowing smoothly from upper-left shoulder to far lower-right corner!
    if not is_wing:
        mw_u = 0.34 + 0.48 * (1.0 - v) + 0.065 * np.sin(v * 4.5 + 0.5) + 0.11 * (n1 - 0.5)
        dist = np.abs(u - mw_u)
        mw_band = np.exp(-((dist / 0.165) ** 2))
        mw_core = np.exp(-((dist / 0.062) ** 2))
    else:
        mw_u = 0.35 + 0.34 * (1.0 - v) + 0.075 * np.sin(v * 4.2) + 0.11 * (n1 - 0.5)
        dist = np.abs(u - mw_u)
        mw_band = np.exp(-((dist / 0.24) ** 2))
        mw_core = np.exp(-((dist / 0.09) ** 2))

    # Organic cosmic dust rifts
    rift = 1.0 - 0.55 * np.clip((dust - 0.45) * 3.0, 0.0, 1.0) * mw_core

    # Soft painterly fold shading (5 broad velvet drapes — NO sharp pinstripes!)
    if not is_wing:
        s_approx = (u - 0.5) / (0.18 + 0.32 * (1.0 - v))
        fold_shade = 0.84 + 0.16 * np.cos(4.0 * np.pi * np.clip(s_approx, -1.0, 1.0))
    else:
        fold_shade = 0.85 + 0.15 * np.cos(4.0 * np.pi * (2.0 * u - 1.0))

    r = np.zeros((height, width), dtype=np.float32)
    g = np.zeros((height, width), dtype=np.float32)
    b = np.zeros((height, width), dtype=np.float32)

    neb_violet = np.clip((n2 - 0.30) * 1.9, 0.0, 1.0) ** 1.5
    neb_blue = np.clip((n1 - 0.34) * 2.0, 0.0, 1.0) ** 1.4
    neb_rose = np.clip((dust - 0.52) * 2.2, 0.0, 1.0) ** 1.7 * mw_band

    # Deep indigo-violet night base + nebula clouds + subtle rose/turquoise storybook glow
    r += 0.012 + 0.15 * neb_violet + 0.04 * neb_blue + 0.18 * neb_rose
    g += 0.012 + 0.05 * neb_violet + 0.12 * neb_blue + 0.06 * neb_rose
    b += 0.038 + 0.28 * neb_violet + 0.32 * neb_blue + 0.16 * neb_rose

    # Luminous Milky Way river
    mw_wisp = mw_band * (0.42 + 0.85 * n1) * rift
    r += 0.28 * mw_wisp + 0.38 * mw_core * rift * (0.45 + 0.55 * n2)
    g += 0.32 * mw_wisp + 0.36 * mw_core * rift * (0.45 + 0.55 * n2)
    b += 0.62 * mw_wisp + 0.48 * mw_core * rift * (0.45 + 0.55 * n2)

    r *= fold_shade
    g *= fold_shade
    b *= fold_shade

    n_small = 1500 if not is_wing else 780
    n_med = 240 if not is_wing else 130
    n_hero = 16 if not is_wing else 9

    def stamp_star(cx, cy, rad_px, col, intensity, cross=False):
        x0 = max(0, int(cx - rad_px * 3.8))
        x1 = min(width, int(cx + rad_px * 3.8) + 1)
        y0 = max(0, int(cy - rad_px * 3.8))
        y1 = min(height, int(cy + rad_px * 3.8) + 1)
        if x1 <= x0 or y1 <= y0:
            return
        yy, xx = np.mgrid[y0:y1, x0:x1]
        dx = (xx - cx).astype(np.float32)
        dy = (yy - cy).astype(np.float32)
        d2 = (dx * dx + dy * dy) / (rad_px * rad_px)
        glow = np.exp(-d2 * 0.90) + 0.32 * np.exp(-d2 * 0.16)
        if cross:
            flare_h = np.exp(-np.abs(dx) / (rad_px * 2.4)) * np.exp(-((dy / (rad_px * 0.25)) ** 2))
            flare_v = np.exp(-np.abs(dy) / (rad_px * 2.4)) * np.exp(-((dx / (rad_px * 0.25)) ** 2))
            glow = glow + 1.25 * (flare_h + flare_v)
        r[y0:y1, x0:x1] += glow * col[0] * intensity
        g[y0:y1, x0:x1] += glow * col[1] * intensity
        b[y0:y1, x0:x1] += glow * col[2] * intensity

    star_palette = (
        (1.00, 0.96, 0.84),  # Ivory
        (0.74, 0.88, 1.00),  # Star blue
        (1.00, 0.84, 0.52),  # Celestial gold
        (0.94, 0.76, 1.00),  # Rose-violet
        (0.68, 0.95, 0.98),  # Turquoise
    )

    for _ in range(n_small):
        cy = rng.uniform(4, height - 4)
        if rng.random() < 0.56:
            vv = cy / height
            mu = (0.34 + 0.48 * (1.0 - vv)) if not is_wing else (0.35 + 0.34 * (1.0 - vv))
            cx = np.clip(rng.normal(mu, 0.14), 0.01, 0.99) * width
        else:
            cx = rng.uniform(4, width - 4)
        col = star_palette[rng.integers(0, len(star_palette))]
        stamp_star(cx, cy, rng.uniform(0.7, 1.3), col, rng.uniform(0.35, 0.82), cross=False)

    for _ in range(n_med):
        cy = rng.uniform(8, height - 8)
        cx = rng.uniform(8, width - 8)
        col = star_palette[rng.integers(0, len(star_palette))]
        stamp_star(cx, cy, rng.uniform(1.5, 2.7), col, rng.uniform(0.65, 1.0), cross=False)

    for _ in range(n_hero):
        cy = rng.uniform(28, height - 28)
        vv = cy / height
        mu = (0.34 + 0.48 * (1.0 - vv)) if not is_wing else (0.35 + 0.34 * (1.0 - vv))
        cx = np.clip(rng.normal(mu, 0.26), 0.06, 0.94) * width
        col = star_palette[rng.integers(0, 3)]
        stamp_star(cx, cy, rng.uniform(3.2, 5.0), col, rng.uniform(0.85, 1.1), cross=True)

    rgba = np.ones((height, width, 4), dtype=np.float32)
    rgba[:, :, 0] = np.clip(r, 0.0, 1.0)
    rgba[:, :, 1] = np.clip(g, 0.0, 1.0)
    rgba[:, :, 2] = np.clip(b, 0.0, 1.0)

    img = bpy.data.images.new(filepath.stem, width=width, height=height, alpha=True)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = str(filepath)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    print(f"Saved texture {filepath.name} ({width}x{height})", flush=True)


def generate_textures():
    _paint_sky_texture(OUT / f"{PREFIX}Cloth.png", 1024, 1024, seed=4201, is_wing=False)
    _paint_sky_texture(OUT / f"{PREFIX}WingCloth.png", 512, 1024, seed=4202, is_wing=True)


# ---------------------------------------------------------------------------
# FBX Export & Clay Previews
# ---------------------------------------------------------------------------

def get_world_bounds(objs):
    pts = [ob.matrix_world @ Vector(c) for ob in objs for c in ob.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def export_fbx(ob, color, tris):
    mat = bpy.data.materials.new(ob.name)
    mat.diffuse_color = (*color, 1.0)
    ob.data.materials.clear()
    ob.data.materials.append(mat)

    assert ob.location.length < 1e-6
    assert ob.rotation_euler.to_quaternion().angle < 1e-6
    assert (Vector(ob.scale) - Vector((1, 1, 1))).length < 1e-6
    assert len(ob.data.uv_layers) == 1
    assert all(-1e-6 <= uv <= 1.0 + 1e-6 for item in ob.data.uv_layers.active.uv for uv in item.vector)

    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)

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

    lo, hi = get_world_bounds([ob])
    ext = hi - lo
    ctr = (lo + hi) * 0.5
    rbx_size = (round(ext.x, 4), round(ext.z, 4), round(ext.y, 4))
    rbx_center = (round(ctr.x, 4), round(ctr.z, 4), round(-ctr.y, 4))
    print(f"{ob.name}: {tris} tris | Roblox size {rbx_size} | center {rbx_center}", flush=True)
    return rbx_size, rbx_center


def render_clay_preview(objs, name, direction, res_x=1100, res_y=770, ortho_pad=1.18):
    scene = bpy.context.scene
    for o in bpy.context.collection.objects:
        if o.type == "MESH":
            o.hide_render = o not in objs
    bpy.context.view_layer.update()

    lo, hi = get_world_bounds(objs)
    center = (lo + hi) * 0.5
    ext = hi - lo
    cam_dir = Vector(direction).normalized()
    cam_pos = center + cam_dir * max(ext.length, 1.0) * 3.0
    cam_rot = (center - cam_pos).to_track_quat("-Z", "Y").to_matrix()
    cam_right = cam_rot.col[0]
    cam_up = cam_rot.col[1]
    corners = [ob.matrix_world @ Vector(c) - center for ob in objs for c in ob.bound_box]
    span_x = max(abs(c.dot(cam_right)) for c in corners) * 2.0
    span_y = max(abs(c.dot(cam_up)) for c in corners) * 2.0
    aspect = res_x / res_y
    ortho_scale = max(span_x, span_y * aspect) * ortho_pad

    if not scene.camera:
        cam_data = bpy.data.cameras.new("PreviewCam")
        cam_ob = bpy.data.objects.new("PreviewCam", cam_data)
        scene.collection.objects.link(cam_ob)
        scene.camera = cam_ob
    cam = scene.camera
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = ortho_scale
    cam.data.clip_start = 0.05
    cam.data.clip_end = 500.0
    cam.location = cam_pos
    cam.rotation_euler = cam_rot.to_euler()

    scene.render.engine = "BLENDER_WORKBENCH"
    scene.view_settings.view_transform = "Standard"
    scene.compositing_node_group = None
    shading = scene.display.shading
    shading.light = "STUDIO"
    shading.color_type = "MATERIAL"
    shading.show_cavity = True
    shading.cavity_type = "BOTH"
    shading.cavity_ridge_factor = 0.72
    shading.cavity_valley_factor = 0.82
    shading.background_type = "WORLD"
    scene.world.use_nodes = False
    scene.world.color = (0.016, 0.020, 0.045)
    scene.render.resolution_x = res_x
    scene.render.resolution_y = res_y
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / f"{name}_preview.png")
    bpy.ops.render.render(write_still=True)


# ---------------------------------------------------------------------------
# 5-Stud Grey Reference Figure
# ---------------------------------------------------------------------------

def build_reference_figure():
    mb = MeshBuilder(Vector((0, 0, 0)))

    def add_box(cx, cy, cz, sx, sy, sz):
        hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
        v = [
            mb.add_vert(Vector((cx - hx, cy - hy, cz - hz))),
            mb.add_vert(Vector((cx + hx, cy - hy, cz - hz))),
            mb.add_vert(Vector((cx + hx, cy + hy, cz - hz))),
            mb.add_vert(Vector((cx - hx, cy + hy, cz - hz))),
            mb.add_vert(Vector((cx - hx, cy - hy, cz + hz))),
            mb.add_vert(Vector((cx + hx, cy - hy, cz + hz))),
            mb.add_vert(Vector((cx + hx, cy + hy, cz + hz))),
            mb.add_vert(Vector((cx - hx, cy + hy, cz + hz))),
        ]
        for f in (
            (0, 3, 2, 1), (4, 5, 6, 7),
            (0, 1, 5, 4), (2, 3, 7, 6),
            (0, 4, 7, 3), (1, 2, 6, 5),
        ):
            mb.add_face([v[k] for k in f], False)

    add_box(-0.27, 1.02, 0.0, 0.44, 2.04, 0.52)
    add_box(0.27, 1.02, 0.0, 0.44, 2.04, 0.52)
    add_box(0.0, 3.17, 0.0, 1.12, 2.24, 0.60)
    add_box(-0.79, 3.15, 0.0, 0.42, 2.18, 0.46)
    add_box(0.79, 3.15, 0.0, 0.42, 2.18, 0.46)
    mb.add_sphere(Vector((0.0, 4.68, 0.0)), 0.37, u_seg=18, v_seg=12, is_smooth=True)

    ob, _ = mb.build_object("ReferenceFigure", max_tris=20000)
    return ob


# ---------------------------------------------------------------------------
# Look Renders (EEVEE: Translucent Luminous Glass + Rich Glowing Gold + Bloom)
# ---------------------------------------------------------------------------

def make_skin_material(name, tex_path):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    mix = nt.nodes.new("ShaderNodeMixShader")
    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    add_sh = nt.nodes.new("ShaderNodeAddShader")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    emis = nt.nodes.new("ShaderNodeEmission")
    tex = nt.nodes.new("ShaderNodeTexImage")
    img = bpy.data.images.load(str(tex_path), check_existing=True)
    tex.image = img

    bsdf.inputs["Base Color"].default_value = (0.032, 0.022, 0.16, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.20
    bsdf.inputs["Specular IOR Level"].default_value = 0.72

    fresnel = nt.nodes.new("ShaderNodeLayerWeight")
    fresnel.inputs["Blend"].default_value = 0.28
    math_mix = nt.nodes.new("ShaderNodeMath")
    math_mix.operation = "MULTIPLY_ADD"
    math_mix.inputs[1].default_value = 0.32
    math_mix.inputs[2].default_value = 0.35  # ~35% opaque glass center

    emis.inputs["Strength"].default_value = 2.05
    nt.links.new(tex.outputs["Color"], emis.inputs["Color"])
    nt.links.new(bsdf.outputs["BSDF"], add_sh.inputs[0])
    nt.links.new(emis.outputs["Emission"], add_sh.inputs[1])

    nt.links.new(fresnel.outputs["Facing"], math_mix.inputs[0])
    nt.links.new(math_mix.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(transp.outputs["BSDF"], mix.inputs[1])
    nt.links.new(add_sh.outputs["Shader"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])

    mat.surface_render_method = "BLENDED"
    return mat


def make_inlay_material(name, base_col=(1.0, 0.70, 0.16), emis_col=(1.0, 0.64, 0.14), strength=2.15):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*base_col, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.88
    bsdf.inputs["Roughness"].default_value = 0.24
    bsdf.inputs["Emission Color"].default_value = (*emis_col, 1.0)
    bsdf.inputs["Emission Strength"].default_value = strength
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_grey_figure_material():
    mat = bpy.data.materials.new("FigureGrey")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (0.34, 0.36, 0.42, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.55
    return mat


def setup_look_scene():
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 48
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0

    # Night-blue background #0B0C22
    world = scene.world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.0034, 0.0038, 0.0168, 1.0)
    bg.inputs["Strength"].default_value = 1.0

    # Soft golden bloom in Blender 5.3 compositor
    nt = bpy.data.node_groups.new("LookBloom", "CompositorNodeTree")
    nt.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    scene.compositing_node_group = nt
    rl = nt.nodes.new("CompositorNodeRLayers")
    glare = nt.nodes.new("CompositorNodeGlare")
    glare.inputs["Type"].default_value = "Bloom"
    glare.inputs["Quality"].default_value = "High"
    glare.inputs["Threshold"].default_value = 1.10
    glare.inputs["Strength"].default_value = 0.34
    glare.inputs["Size"].default_value = 0.62
    out = nt.nodes.new("NodeGroupOutput")
    nt.links.new(rl.outputs["Image"], glare.inputs["Image"])
    nt.links.new(glare.outputs["Image"], out.inputs["Image"])

    for name, loc_rbx, energy, col, size in (
        ("KeyLight", (9.0, 12.0, 10.0), 1500.0, (0.76, 0.84, 1.0), 8.0),
        ("FrontFill", (-7.0, 8.0, -11.0), 1050.0, (0.72, 0.68, 1.0), 8.0),
        ("RimLight", (0.0, 11.0, -4.0), 800.0, (1.0, 0.88, 0.62), 5.0),
    ):
        ldata = bpy.data.lights.new(name, type="AREA")
        ldata.energy = energy
        ldata.color = col
        ldata.size = size
        lob = bpy.data.objects.new(name, ldata)
        scene.collection.objects.link(lob)
        lob.location = rbx_to_bl(Vector(loc_rbx))
        target = rbx_to_bl(Vector((0.0, 2.5, 2.5)))
        lob.rotation_euler = (target - lob.location).to_track_quat("-Z", "Y").to_euler()

    bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=18.0, depth=0.04, location=(0, -3.0, -0.02))
    floor = bpy.context.active_object
    floor.name = "GroundDisc"
    fmat = bpy.data.materials.new("NightFloor")
    fmat.use_nodes = True
    fbsdf = fmat.node_tree.nodes["Principled BSDF"]
    fbsdf.inputs["Base Color"].default_value = (0.006, 0.007, 0.026, 1.0)
    fbsdf.inputs["Roughness"].default_value = 0.50
    floor.data.materials.append(fmat)


def render_look_shots(pieces):
    mesh_data = {k: ob.data for k, ob in pieces.items()}
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)

    setup_look_scene()
    scene = bpy.context.scene

    mat_cloth = make_skin_material("LookCloth", OUT / f"{PREFIX}Cloth.png")
    mat_wing = make_skin_material("LookWingCloth", OUT / f"{PREFIX}WingCloth.png")
    # Rich saturated storybook gold (avoid AgX pale washout!) + warm ivory for clasp/stars
    mat_gold = make_inlay_material("LookGold", base_col=(1.0, 0.72, 0.16), emis_col=(1.0, 0.56, 0.09), strength=1.78)
    mat_ivory = make_inlay_material("LookIvory", base_col=(1.0, 0.94, 0.72), emis_col=(1.0, 0.88, 0.58), strength=2.45)
    mat_fig = make_grey_figure_material()

    fig = build_reference_figure()
    fig.data.materials.clear()
    fig.data.materials.append(mat_fig)

    def spawn(key, mat):
        ob = bpy.data.objects.new(f"Look_{key}", mesh_data[key])
        scene.collection.objects.link(ob)
        ob.data.materials.clear()
        ob.data.materials.append(mat)
        return ob

    yoke = spawn("Yoke", mat_cloth)
    yoke_in = spawn("YokeInlay", mat_gold)
    fall = spawn("Fall", mat_cloth)
    fall_in = spawn("FallInlay", mat_gold)
    train = spawn("Train", mat_cloth)
    train_in = spawn("TrainInlay", mat_gold)
    wing_r = spawn("Wing", mat_wing)
    wing_r_in = spawn("WingInlay", mat_gold)
    wing_l = spawn("Wing", mat_wing)
    wing_l_in = spawn("WingInlay", mat_gold)
    clasp = spawn("Clasp", mat_ivory)
    crown = spawn("Crown", mat_gold)

    # Ring of 12 MidnightMantleStar pieces (radius 8.4, angled cleanly so stars frame silhouette without clutter!)
    star_ring = []
    for i in range(12):
        ang = tau * (i + 0.5) / 12.0
        st = spawn("Star", mat_ivory)
        sx = 8.4 * sin(ang)
        sz = 8.4 * cos(ang)
        sy = 4.6 + 0.45 * cos(2.0 * ang)
        rot = rbx_rot_matrix(0.0, math.degrees(ang), 0.0)
        st.matrix_world = rbx_mat_to_bl_mat(rot, Vector((sx, sy, sz)))
        star_ring.append(st)

    def pose_aura(wings_spread=False):
        m_yoke = rbx_mat_to_bl_mat(Matrix.Identity(3), YOKE_ORIGIN)
        yoke.matrix_world = m_yoke
        yoke_in.matrix_world = m_yoke

        m_clasp = rbx_mat_to_bl_mat(Matrix.Identity(3), CLASP_ORIGIN)
        clasp.matrix_world = m_clasp

        crown_pos = CROWN_ORIGIN + (Vector((0, 0.75, 0)) if wings_spread else Vector((0, 0, 0)))
        crown.matrix_world = rbx_mat_to_bl_mat(rbx_rot_matrix(0.0, 12.0, 0.0), crown_pos)

        if not wings_spread:
            m_fall = rbx_mat_to_bl_mat(Matrix.Identity(3), FALL_ORIGIN)
            m_train = rbx_mat_to_bl_mat(Matrix.Identity(3), TRAIN_ORIGIN)

            # Rest pose: 9-stud wings drape gracefully and relaxed along the left/right FLANKS of the Fall & Train!
            # Clears the ground smoothly (~0.65 studs above floor) and leaves 100% of the central celestial chart open!
            rot_wr = rbx_rot_matrix(rx_deg=-64.0, ry_deg=15.0, rz_deg=16.0)
            rot_wl = rbx_rot_matrix(rx_deg=-64.0, ry_deg=-15.0, rz_deg=-16.0) @ rbx_rot_matrix(0.0, 180.0, 0.0)
        else:
            # Signature pose: fall & train lifted 12 degrees, wings raised & spread ~98 degrees!
            rot_fall = rbx_rot_matrix(rx_deg=-12.0)
            m_fall = rbx_mat_to_bl_mat(rot_fall, FALL_ORIGIN)
            train_pos_lifted = FALL_ORIGIN + rot_fall @ (TRAIN_ORIGIN - FALL_ORIGIN)
            rot_train = rbx_rot_matrix(rx_deg=-12.0)
            m_train = rbx_mat_to_bl_mat(rot_train, train_pos_lifted)

            rot_wr = rbx_rot_matrix(rx_deg=-8.0, ry_deg=-14.0, rz_deg=98.0)
            rot_wl = rbx_rot_matrix(rx_deg=-8.0, ry_deg=14.0, rz_deg=-98.0) @ rbx_rot_matrix(0.0, 180.0, 0.0)

        fall.matrix_world = m_fall
        fall_in.matrix_world = m_fall
        train.matrix_world = m_train
        train_in.matrix_world = m_train

        m_wr = rbx_mat_to_bl_mat(rot_wr, WING_ORIGIN_R)
        m_wl = rbx_mat_to_bl_mat(rot_wl, WING_ORIGIN_L)
        wing_r.matrix_world = m_wr
        wing_r_in.matrix_world = m_wr
        wing_l.matrix_world = m_wl
        wing_l_in.matrix_world = m_wl

    cam_data = bpy.data.cameras.new("LookCam")
    cam_data.type = "PERSP"
    cam_data.clip_start = 0.05
    cam_data.clip_end = 500.0
    cam = bpy.data.objects.new("LookCam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    def shoot(filename, cam_pos_rbx, target_rbx, lens=42.0, res_x=1200, res_y=840, show_stars=True):
        for st in star_ring:
            st.hide_render = not show_stars
        cam.data.lens = lens
        cam.location = rbx_to_bl(Vector(cam_pos_rbx))
        tgt = rbx_to_bl(Vector(target_rbx))
        cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.resolution_x = res_x
        scene.render.resolution_y = res_y
        scene.render.filepath = str(OUT / filename)
        bpy.ops.render.render(write_still=True)
        print(f"Rendered {filename}", flush=True)

    # 1. LookBack: behind & slightly above at ~20 studs, framing full crown to full scalloped train hem!
    pose_aura(wings_spread=False)
    shoot(f"{PREFIX}LookBack_preview.png", (0.0, 11.2, 20.5), (0.0, 2.2, 5.2), lens=32.0)

    # 2. LookSide: complete side profile from head/crown to full 11.5-stud train tip!
    shoot(f"{PREFIX}LookSide_preview.png", (21.5, 4.4, 5.5), (0.0, 2.2, 5.2), lens=40.0)

    # 3. LookFront: at 25 studs, collar & clasp frame the figure, body completely uncovered!
    shoot(f"{PREFIX}LookFront_preview.png", (0.0, 4.6, -24.5), (0.0, 3.0, 0.0), lens=48.0)

    # 4. LookEmbroidery: close hero shot on the ENTIRE back celestial chart (Sun -> Orbits -> Constellations -> Comet -> Galaxy!)
    shoot(f"{PREFIX}LookEmbroidery_preview.png", (0.0, 10.2, 14.2), (0.0, 1.4, 5.4), lens=34.0, show_stars=False)

    # 5. LookCrown: close hero shot on the crown (wider breathing room so full tilted orbit & spires shine!)
    shoot(f"{PREFIX}LookCrown_preview.png", (2.8, 7.2, -4.8), (0.0, 6.25, 0.0), lens=46.0, show_stars=False)

    # 6. LookWings: signature pose — both wings raised & spread, fall & train lifted 12 degrees!
    pose_aura(wings_spread=True)
    shoot(f"{PREFIX}LookWings_preview.png", (0.0, 9.2, 22.8), (0.0, 4.2, 2.6), lens=33.0)


# ---------------------------------------------------------------------------
# Main Pipeline
# ---------------------------------------------------------------------------

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    generate_textures()

    builders = (
        ("Yoke", build_yoke, (0.14, 0.12, 0.44), 9000),
        ("YokeInlay", build_yoke_inlay, (0.95, 0.72, 0.22), 9000),
        ("Fall", build_fall, (0.12, 0.10, 0.40), 9000),
        ("FallInlay", build_fall_inlay, (0.95, 0.72, 0.22), 9000),
        ("Train", build_train, (0.11, 0.09, 0.38), 9000),
        ("TrainInlay", build_train_inlay, (0.95, 0.72, 0.22), 9000),
        ("Wing", build_wing, (0.16, 0.14, 0.48), 9000),
        ("WingInlay", build_wing_inlay, (0.95, 0.72, 0.22), 9000),
        ("Clasp", build_clasp, (0.98, 0.80, 0.30), 2500),
        ("Crown", build_crown, (0.96, 0.76, 0.24), 2500),
        ("Star", build_star, (0.98, 0.88, 0.45), 2500),
    )

    pieces = {}
    metrics_meshes = {}
    for key, fn, col, _ in builders:
        ob, tris = fn()
        size, center = export_fbx(ob, col, tris)
        pieces[key] = ob
        metrics_meshes[PREFIX + key] = {
            "file": f"{PREFIX}{key}.fbx",
            "triangles": tris,
            "native_size_roblox_xyz": list(size),
            "bbox_center_roblox_xyz": list(center),
        }

    orient_info = {
        "Yoke": ("+Z back, +Y up, +X right", "middle of shoulder line (world 0, 4.30, 0)"),
        "YokeInlay": ("+Z back, +Y up, +X right", "same origin as Yoke (world 0, 4.30, 0)"),
        "Fall": ("-Y/+Z drape length, +Y up, +X right", "waist joint (world 0, 2.58, 0.92)"),
        "FallInlay": ("-Y/+Z drape length, +Y up, +X right", "same origin as Fall (world 0, 2.58, 0.92)"),
        "Train": ("+Z length (~9 studs), +X width (8 studs), +Y up", "train joint (world 0, 0.42, 3.05)"),
        "TrainInlay": ("+Z length (~9 studs), +X width (8 studs), +Y up", "same origin as Train (world 0, 0.42, 3.05)"),
        "Wing": ("-Y length (9 studs), +X outer leading edge, +-Z symmetric double-sided faces", "shoulder joint (world +-1.12, 4.24, 0.16); mirror Left with 180 deg RotY"),
        "WingInlay": ("-Y length (9 studs), +X outer leading edge, +-Z symmetric double-sided faces", "same origin as Wing; mirror Left with 180 deg RotY"),
        "Clasp": ("-Z front facing, +Y up, +X right", "centre of clasp at throat (world 0, 4.04, -0.54)"),
        "Crown": ("-Z front crescent, +Y up, +X right", "centre of crown (world 0, 5.95, 0)"),
        "Star": ("XY star plane, +Y up, +X right", "centre of star"),
    }
    for key, (orient, orig) in orient_info.items():
        metrics_meshes[PREFIX + key]["orientation_roblox"] = orient
        metrics_meshes[PREFIX + key]["origin"] = orig

    pair_views = (
        ("Yoke", [pieces["Yoke"], pieces["YokeInlay"]], (0.35, -1.0, 0.45)),
        ("YokeInlay", [pieces["YokeInlay"]], (0.35, -1.0, 0.45)),
        ("Fall", [pieces["Fall"], pieces["FallInlay"]], (0.28, -1.0, 0.55)),
        ("FallInlay", [pieces["FallInlay"]], (0.28, -1.0, 0.55)),
        ("Train", [pieces["Train"], pieces["TrainInlay"]], (0.30, -0.85, 1.10)),
        ("TrainInlay", [pieces["TrainInlay"]], (0.30, -0.85, 1.10)),
        ("Wing", [pieces["Wing"], pieces["WingInlay"]], (0.25, -1.0, 0.22)),
        ("WingInlay", [pieces["WingInlay"]], (0.25, -1.0, 0.22)),
        ("Clasp", [pieces["Clasp"]], (0.28, 1.0, 0.22)),
        ("Crown", [pieces["Crown"]], (0.42, 1.0, 0.46)),
        ("Star", [pieces["Star"]], (0.26, 1.0, 0.24)),
    )
    for key, objs, view_dir in pair_views:
        render_clay_preview(objs, PREFIX + key, view_dir, res_x=1100, res_y=770)

    metrics = {
        "aura": "Manteau de Minuit (Midnight Mantle)",
        "prefix": PREFIX,
        "coordinate_system": "Roblox: +X right, +Y up (ground=0, shoulders=4.3, head top=5.05), +Z back (-Z player forward). Exported from Blender with axis_forward='-Z', axis_up='Y' so Blender (X,Y,Z) -> Roblox (X,Z,-Y).",
        "character_reference": {
            "height_studs": 5.05,
            "shoulder_height_studs": 4.30,
            "shoulder_width_studs": 2.00,
        },
        "textures": {
            f"{PREFIX}Cloth.png": {"resolution": [1024, 1024], "projection": "Shared continuous planar back UV across Yoke, Fall, and Train"},
            f"{PREFIX}WingCloth.png": {"resolution": [512, 1024], "projection": "Flat planar UV for Wing (symmetric on both faces)"},
        },
        "joints": {
            "Yoke": {
                "parent": "Character UpperTorso / Shoulder Line",
                "world_position_roblox": [0.0, 4.30, 0.0],
                "rest_rotation_deg_xyz": [0.0, 0.0, 0.0],
                "angle_range_deg": {"pitch_x": [-5, 5], "yaw_y": [-5, 5], "roll_z": [-5, 5]},
            },
            "WaistJoint_Fall": {
                "parent": "Yoke",
                "world_position_roblox": [0.0, 2.58, 0.92],
                "local_to_yoke_roblox": [0.0, -1.72, 0.92],
                "rest_rotation_deg_xyz": [0.0, 0.0, 0.0],
                "signature_pose_rotation_deg_xyz": [-12.0, 0.0, 0.0],
                "angle_range_deg": {"pitch_x": [-18, 15], "yaw_y": [-10, 10], "roll_z": [-8, 8]},
                "overlap_studs": 0.80,
            },
            "TrainJoint_Train": {
                "parent": "Fall",
                "world_position_roblox": [0.0, 0.42, 3.05],
                "local_to_fall_roblox": [0.0, -2.16, 2.13],
                "rest_rotation_deg_xyz": [0.0, 0.0, 0.0],
                "signature_pose_rotation_deg_xyz": [-12.0, 0.0, 0.0],
                "angle_range_deg": {"pitch_x": [-18, 15], "yaw_y": [-12, 12], "roll_z": [-8, 8]},
                "overlap_studs": 0.80,
            },
            "ShoulderJoint_WingRight": {
                "parent": "Yoke",
                "world_position_roblox": [1.12, 4.24, 0.16],
                "local_to_yoke_roblox": [1.12, -0.06, 0.16],
                "rest_rotation_deg_yxz": {"pitch_x": -64.0, "yaw_y": 15.0, "roll_z": 16.0},
                "signature_pose_rotation_deg_yxz": {"pitch_x": -8.0, "yaw_y": -14.0, "roll_z": 98.0},
                "angle_range_deg": {"roll_z_lift": [12, 115], "pitch_x": [-70, 5], "yaw_y": [-25, 30]},
                "mirror_note": "Left wing uses the same FBX rotated 180 deg around local Y, then mirrored world angles (roll_z -> -roll_z, yaw_y -> -yaw_y, pitch_x unchanged).",
            },
            "ShoulderJoint_WingLeft": {
                "parent": "Yoke",
                "world_position_roblox": [-1.12, 4.24, 0.16],
                "local_to_yoke_roblox": [-1.12, -0.06, 0.16],
                "mirror_local_rot_y_deg": 180.0,
                "rest_rotation_deg_yxz": {"pitch_x": -64.0, "yaw_y": -15.0, "roll_z": -16.0},
                "signature_pose_rotation_deg_yxz": {"pitch_x": -8.0, "yaw_y": 14.0, "roll_z": -98.0},
                "angle_range_deg": {"roll_z_lift": [-115, -12], "pitch_x": [-70, 5], "yaw_y": [-30, 25]},
            },
            "Clasp": {
                "parent": "Yoke",
                "world_position_roblox": [0.0, 4.04, -0.54],
                "local_to_yoke_roblox": [0.0, -0.26, -0.54],
                "rest_rotation_deg_xyz": [0.0, 0.0, 0.0],
            },
            "Crown": {
                "parent": "Character Head (floating above)",
                "world_position_roblox": [0.0, 5.95, 0.0],
                "angle_range_deg": {"yaw_y_spin": [0, 360], "bob_y_studs": [-0.15, 0.90]},
            },
        },
        "meshes": metrics_meshes,
    }
    (OUT / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
    print("Wrote metrics.json", flush=True)

    render_look_shots(pieces)
    print("ALL DONE!", flush=True)


if __name__ == "__main__":
    main()
