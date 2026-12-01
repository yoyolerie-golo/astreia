"""Sculpt "Phalène d'Argent" (Silver Moth) celestial aura meshes, textures, previews, and look renders.

Run headless with Blender 5.3:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 \
        --python /home/thxo/.cache/astreia-night/cand/moth/sculpt.py

Coordinate mapping: Blender (X, Y, Z) -> Roblox (X, Z, -Y).
- Blender +X = Roblox +X (character right)
- Blender +Y = Roblox -Z (character forward)
- Blender -Y = Roblox +Z (character back / camera behind player)
- Blender +Z = Roblox +Y (up)
"""

from __future__ import annotations

import json
import math
from math import atan2, cos, exp, pi, sin, sqrt, tau
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector
import numpy as np

OUT = Path("/home/thxo/.cache/astreia-night/cand/moth")

# ---------------------------------------------------------------------------
# Low-level geometry helpers & mesh validation
# ---------------------------------------------------------------------------

def clamp(x: float, lo: float, hi: float) -> float:
    return lo if x < lo else (hi if x > hi else x)


def smoothstep(e0: float, e1: float, x: float) -> float:
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def smootherstep(e0: float, e1: float, x: float) -> float:
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def cubic_interp(table, s: float):
    """Shape-preserving monotone cubic interpolation through (s, val1, val2, ...) rows."""
    def slope(a, b, c, k):
        if a is b or b is c:
            return 0.0
        left = (b[k] - a[k]) / (b[0] - a[0])
        right = (c[k] - b[k]) / (c[0] - b[0])
        return 2.0 * left * right / (left + right) if left * right > 0.0 else 0.0

    s = clamp(s, table[0][0], table[-1][0])
    i = 0
    for idx in range(len(table) - 1):
        if s <= table[idx + 1][0] + 1e-12:
            i = idx
            break
    a, b = table[i], table[i + 1]
    h = b[0] - a[0]
    t = (s - a[0]) / h if h > 1e-12 else 0.0
    r = t * t * (3.0 - 2.0 * t)
    p0 = table[max(0, i - 1)]
    p3 = table[min(len(table) - 1, i + 2)]
    return tuple(
        a[k] * (1.0 - r)
        + b[k] * r
        + h * t * (1.0 - t) * ((1.0 - t) * slope(p0, a, b, k) - t * slope(a, b, p3, k))
        for k in range(1, len(a))
    )


class MeshAcc:
    """Accumulates clean closed manifold sub-shells with per-face smooth flags & optional UVs."""

    def __init__(self):
        self.verts: list[tuple[float, float, float]] = []
        self.faces: list[tuple[int, ...]] = []
        self.smooth: list[bool] = []
        self.uvs: list[tuple[tuple[float, float], ...]] | None = None

    def enable_uvs(self):
        if self.uvs is None:
            self.uvs = []

    def add_face(self, idxs: tuple[int, ...], is_smooth: bool = True, uv=None):
        self.faces.append(idxs)
        self.smooth.append(is_smooth)
        if self.uvs is not None:
            if uv is None:
                uv = tuple((0.5, 0.5) for _ in idxs)
            self.uvs.append(uv)

    def add_tube(
        self,
        points: list[Vector],
        radii: list[float],
        sides: int = 8,
        *,
        closed: bool = False,
        cap_ends: bool = True,
        smooth: bool = True,
        up_hint: Vector | None = None,
        scale_xy: tuple[float, float] = (1.0, 1.0),
    ):
        """Sweep a clean parallel-transported tube along points."""
        n_pts = len(points)
        assert n_pts >= 2
        if up_hint is None:
            up_hint = Vector((0.0, 1.0, 0.0))

        tangents = []
        for i in range(n_pts):
            if closed:
                t = (points[(i + 1) % n_pts] - points[(i - 1) % n_pts]).normalized()
            elif i == 0:
                t = (points[1] - points[0]).normalized()
            elif i == n_pts - 1:
                t = (points[-1] - points[-2]).normalized()
            else:
                t = (points[i + 1] - points[i - 1]).normalized()
            if t.length < 1e-8:
                t = Vector((1.0, 0.0, 0.0))
            tangents.append(t)

        ref = up_hint.copy()
        if abs(tangents[0].dot(ref)) > 0.92:
            ref = Vector((0.0, 0.0, 1.0)) if abs(tangents[0].z) < 0.9 else Vector((1.0, 0.0, 0.0))
        n0 = (ref - tangents[0] * tangents[0].dot(ref)).normalized()
        b0 = tangents[0].cross(n0).normalized()

        frames = [(n0, b0)]
        for i in range(1, n_pts):
            prev_t = tangents[i - 1]
            cur_t = tangents[i]
            prev_n, _ = frames[-1]
            axis = prev_t.cross(cur_t)
            if axis.length > 1e-7:
                ang = atan2(axis.length, clamp(prev_t.dot(cur_t), -1.0, 1.0))
                rot = Matrix.Rotation(ang, 3, axis.normalized())
                cur_n = (rot @ prev_n).normalized()
            else:
                cur_n = prev_n.copy()
            cur_n = (cur_n - cur_t * cur_t.dot(cur_n)).normalized()
            cur_b = cur_t.cross(cur_n).normalized()
            frames.append((cur_n, cur_b))

        if closed:
            first_n, _ = frames[0]
            last_n, _ = frames[-1]
            axis = tangents[-1].cross(tangents[0])
            if axis.length > 1e-7:
                ang = atan2(axis.length, clamp(tangents[-1].dot(tangents[0]), -1.0, 1.0))
                rot = Matrix.Rotation(ang, 3, axis.normalized())
                end_n = (rot @ last_n).normalized()
            else:
                end_n = last_n
            end_n = (end_n - tangents[0] * tangents[0].dot(end_n)).normalized()
            twist = atan2(tangents[0].dot(first_n.cross(end_n)), clamp(first_n.dot(end_n), -1.0, 1.0))
            fixed = []
            for i, (fn, fb) in enumerate(frames):
                rot = Matrix.Rotation(-twist * (i / n_pts), 3, tangents[i])
                nn = (rot @ fn).normalized()
                nb = tangents[i].cross(nn).normalized()
                fixed.append((nn, nb))
            frames = fixed

        start = len(self.verts)
        sx, sy = scale_xy
        for i in range(n_pts):
            p = points[i]
            r = radii[i]
            fn, fb = frames[i]
            for j in range(sides):
                ang = j * tau / sides
                offset = fn * (r * sx * cos(ang)) + fb * (r * sy * sin(ang))
                self.verts.append(tuple(p + offset))

        ring_count = n_pts if closed else n_pts - 1
        for i in range(ring_count):
            a = start + i * sides
            b = start + ((i + 1) % n_pts) * sides
            for j in range(sides):
                k = (j + 1) % sides
                self.add_face((a + j, b + j, b + k, a + k), is_smooth=smooth)

        if not closed and cap_ends:
            p0 = points[0] - tangents[0] * (radii[0] * 0.65)
            tip0 = len(self.verts)
            self.verts.append(tuple(p0))
            for j in range(sides):
                k = (j + 1) % sides
                self.add_face((tip0, start + k, start + j), is_smooth=smooth)
            p1 = points[-1] + tangents[-1] * (radii[-1] * 0.65)
            tip1 = len(self.verts)
            self.verts.append(tuple(p1))
            last_ring = start + (n_pts - 1) * sides
            for j in range(sides):
                k = (j + 1) % sides
                self.add_face((tip1, last_ring + j, last_ring + k), is_smooth=smooth)

    def add_sphere(
        self,
        center: Vector,
        rx: float,
        ry: float | None = None,
        rz: float | None = None,
        u_seg: int = 16,
        v_seg: int = 10,
        rot: Matrix | None = None,
        smooth: bool = True,
    ):
        if ry is None:
            ry = rx
        if rz is None:
            rz = rx
        if rot is None:
            rot = Matrix.Identity(3)

        top = len(self.verts)
        self.verts.append(tuple(center + rot @ Vector((0.0, 0.0, rz))))
        ring_start = len(self.verts)
        for iv in range(1, v_seg):
            phi = pi * iv / v_seg
            sp, cp = sin(phi), cos(phi)
            for iu in range(u_seg):
                th = tau * iu / u_seg
                v = Vector((rx * sp * cos(th), ry * sp * sin(th), rz * cp))
                self.verts.append(tuple(center + rot @ v))
        bot = len(self.verts)
        self.verts.append(tuple(center + rot @ Vector((0.0, 0.0, -rz))))

        for iu in range(u_seg):
            iu2 = (iu + 1) % u_seg
            self.add_face((top, ring_start + iu, ring_start + iu2), is_smooth=smooth)
        for iv in range(v_seg - 2):
            a = ring_start + iv * u_seg
            b = ring_start + (iv + 1) * u_seg
            for iu in range(u_seg):
                iu2 = (iu + 1) % u_seg
                self.add_face((a + iu, b + iu, b + iu2, a + iu2), is_smooth=smooth)
        last = ring_start + (v_seg - 2) * u_seg
        for iu in range(u_seg):
            iu2 = (iu + 1) % u_seg
            self.add_face((bot, last + iu2, last + iu), is_smooth=smooth)

    def add_star(
        self,
        center: Vector,
        outer_r: float,
        inner_r: float,
        depth: float,
        points: int = 4,
        rot: Matrix | None = None,
        outer_r_alt: float | None = None,
    ):
        """Crisp faceted 3D celestial star in local XZ plane (depth along Y)."""
        if rot is None:
            rot = Matrix.Identity(3)
        n = points * 2
        base = len(self.verts)
        for i in range(n):
            ang = i * pi / points
            if i % 2 == 0:
                r = outer_r_alt if (outer_r_alt is not None and (i // 2) % 2 == 1) else outer_r
            else:
                r = inner_r
            v = Vector((r * sin(ang), 0.0, r * cos(ang)))
            self.verts.append(tuple(center + rot @ v))
        front = len(self.verts)
        self.verts.append(tuple(center + rot @ Vector((0.0, depth, 0.0))))
        back = len(self.verts)
        self.verts.append(tuple(center + rot @ Vector((0.0, -depth, 0.0))))

        for i in range(n):
            j = (i + 1) % n
            self.add_face((front, base + i, base + j), is_smooth=False)
            self.add_face((back, base + j, base + i), is_smooth=False)

    def add_beveled_ring(
        self,
        center: Vector,
        r_in: float,
        r_out: float,
        half_thick: float,
        segs: int = 24,
        rot: Matrix | None = None,
        smooth: bool = True,
        flat_band: bool = False,
    ):
        """Crisp beveled ring in local XZ plane (thickness along Y)."""
        if rot is None:
            rot = Matrix.Identity(3)
        if flat_band:
            bevel = min((r_out - r_in) * 0.22, half_thick * 0.45)
            prof = [
                (r_in, 0.0),
                (r_in + bevel, half_thick),
                (r_out - bevel, half_thick),
                (r_out, 0.0),
                (r_out - bevel, -half_thick),
                (r_in + bevel, -half_thick),
            ]
        else:
            rm = 0.5 * (r_in + r_out)
            prof = [
                (r_in, 0.0),
                (rm, half_thick),
                (r_out, 0.0),
                (rm, -half_thick),
            ]
        m = len(prof)
        start = len(self.verts)
        for i in range(segs):
            ang = i * tau / segs
            ca, sa = cos(ang), sin(ang)
            for rr, yy in prof:
                v = Vector((rr * ca, yy, rr * sa))
                self.verts.append(tuple(center + rot @ v))
        for i in range(segs):
            a = start + i * m
            b = start + ((i + 1) % segs) * m
            for k in range(m):
                k2 = (k + 1) % m
                self.add_face((a + k, b + k, b + k2, a + k2), is_smooth=smooth)

    def add_extruded_polygon(
        self,
        pts_2d: list[tuple[float, float]],
        y_base: float,
        height: float,
        bevel_inset: float = 0.24,
        rot: Matrix | None = None,
        origin: Vector | None = None,
        smooth_sides: bool = False,
    ):
        if rot is None:
            rot = Matrix.Identity(3)
        if origin is None:
            origin = Vector((0.0, 0.0, 0.0))
        n = len(pts_2d)
        cx = sum(p[0] for p in pts_2d) / n
        cz = sum(p[1] for p in pts_2d) / n
        area2 = sum(
            (pts_2d[i][0] * pts_2d[(i + 1) % n][1] - pts_2d[(i + 1) % n][0] * pts_2d[i][1])
            for i in range(n)
        )
        if area2 < 0:
            pts_2d = list(reversed(pts_2d))

        y0 = y_base
        y2 = y_base + height

        def xform(x, y, z):
            return tuple(origin + rot @ Vector((x, y, z)))

        b0 = len(self.verts)
        for x, z in pts_2d:
            self.verts.append(xform(x, y0, z))
        b2 = len(self.verts)
        for x, z in pts_2d:
            bx = cx + (x - cx) * (1.0 - bevel_inset)
            bz = cz + (z - cz) * (1.0 - bevel_inset)
            self.verts.append(xform(bx, y2, bz))

        c_bot = len(self.verts)
        self.verts.append(xform(cx, y0, cz))
        c_top = len(self.verts)
        self.verts.append(xform(cx, y2, cz))

        for i in range(n):
            j = (i + 1) % n
            self.add_face((b0 + i, b0 + j, b2 + j, b2 + i), is_smooth=smooth_sides)
            self.add_face((c_bot, b0 + j, b0 + i), is_smooth=False)
            self.add_face((c_top, b2 + i, b2 + j), is_smooth=False)

    def add_moon_phase(
        self,
        center: Vector,
        radius: float,
        phase: float,
        y_sign: float,
        relief: float,
        rot: Matrix | None = None,
        segs: int = 24,
    ):
        """Sculpt a bold raised 3D moon phase relief on face y_sign (+1 or -1)."""
        if rot is None:
            rot = Matrix.Identity(3)

        if phase <= 0.04 or phase >= 0.96:
            c = center + rot @ Vector((0.0, y_sign * relief * 0.45, 0.0))
            self.add_beveled_ring(c, radius * 0.68, radius, relief * 0.55, segs=segs, rot=rot, smooth=True)
            return

        if abs(phase - 0.5) < 0.05:
            pts = [(radius * 0.84 * cos(i * tau / segs), radius * 0.84 * sin(i * tau / segs)) for i in range(segs)]
            self.add_extruded_polygon(
                pts, -y_sign * relief * 0.30, y_sign * relief * 1.30, bevel_inset=0.22, rot=rot, origin=center, smooth_sides=True
            )
            c = center + rot @ Vector((0.0, y_sign * relief * 0.40, 0.0))
            self.add_beveled_ring(c, radius * 0.97, radius * 1.13, relief * 0.42, segs=segs, rot=rot, smooth=True)
            return

        waxing = phase < 0.5
        frac = (phase / 0.5) if waxing else ((1.0 - phase) / 0.5)
        k = cos(frac * pi)
        sgn = 1.0 if waxing else -1.0

        n_half = max(12, segs // 2)
        if k > 0.12:
            r_in = radius * min(k, 0.48)
            y0 = -y_sign * relief * 0.30
            y2 = y_sign * relief * 1.12
            steps = n_half

            def xform(x, y, z):
                return tuple(center + rot @ Vector((x, y, z)))

            pole_bot = len(self.verts)
            self.verts.append(xform(0.0, y0 + (y2 - y0) * 0.35, -radius))
            ring_start = len(self.verts)
            m = 4
            for i in range(1, steps):
                a = -pi * 0.5 + pi * (i / steps)
                ca, sa = cos(a), sin(a)
                xo = sgn * radius * ca
                xi = sgn * r_in * ca
                xm = 0.5 * (xo + xi)
                z = radius * sa
                ht = smoothstep(0.0, 0.20, sin(pi * i / steps))
                yy2 = y0 + (y2 - y0) * (0.40 + 0.60 * ht)
                self.verts.append(xform(xo, y0, z))
                self.verts.append(xform(xm, yy2, z))
                self.verts.append(xform(xi, y0, z))
                self.verts.append(xform(xm, y0, z))
            pole_top = len(self.verts)
            self.verts.append(xform(0.0, y0 + (y2 - y0) * 0.35, radius))

            for j in range(m):
                j2 = (j + 1) % m
                self.add_face((pole_bot, ring_start + j, ring_start + j2), is_smooth=True)
            for i in range(steps - 2):
                a = ring_start + i * m
                b = ring_start + (i + 1) * m
                for j in range(m):
                    j2 = (j + 1) % m
                    self.add_face((a + j, b + j, b + j2, a + j2), is_smooth=(j in (0, 1)))
            last = ring_start + (steps - 2) * m
            for j in range(m):
                j2 = (j + 1) % m
                self.add_face((pole_top, last + j2, last + j), is_smooth=True)
        else:
            pts = []
            for i in range(n_half + 1):
                a = -pi * 0.5 + pi * (i / n_half)
                pts.append((sgn * radius * cos(a), radius * sin(a)))
            for i in range(n_half - 1, 0, -1):
                a = -pi * 0.5 + pi * (i / n_half)
                pts.append((sgn * radius * k * cos(a), radius * sin(a)))
            self.add_extruded_polygon(
                pts, -y_sign * relief * 0.30, y_sign * relief * 1.18, bevel_inset=0.22, rot=rot, origin=center, smooth_sides=True
            )

    def build(self, name: str, *, require_uv: bool = False, max_tris: int = 9000) -> bpy.types.Object:
        data = bpy.data.meshes.new(name)
        data.from_pydata(self.verts, [], self.faces)
        assert not data.validate(verbose=True), f"Mesh validation failed: {name}"

        for poly, sm in zip(data.polygons, self.smooth, strict=True):
            poly.use_smooth = sm

        if self.uvs is not None:
            uv_layer = data.uv_layers.new(name="UVMap")
            for poly, coords in zip(data.polygons, self.uvs, strict=True):
                for loop_idx, coord in zip(poly.loop_indices, coords, strict=True):
                    uv_layer.uv[loop_idx].vector = (clamp(coord[0], 0.0, 1.0), clamp(coord[1], 0.0, 1.0))

        bm = bmesh.new()
        bm.from_mesh(data)
        loose_verts = [v for v in bm.verts if not v.link_faces]
        assert not loose_verts, f"{name} has {len(loose_verts)} loose verts"
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        non_manifold = [e for e in bm.edges if not (e.is_manifold and e.is_contiguous)]
        assert not non_manifold, f"{name} has {len(non_manifold)} non-manifold edges"
        bad_faces = [f for f in bm.faces if f.calc_area() <= 1e-10]
        assert not bad_faces, f"{name} has {len(bad_faces)} degenerate faces"
        bm.to_mesh(data)
        bm.free()

        ob = bpy.data.objects.new(name, data)
        bpy.context.collection.objects.link(ob)

        if self.uvs is None:
            bpy.ops.object.select_all(action="DESELECT")
            bpy.context.view_layer.objects.active = ob
            ob.select_set(True)
            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="SELECT")
            bpy.ops.uv.smart_project(island_margin=0.004)
            bpy.ops.object.mode_set(mode="OBJECT")
            uv_layer = ob.data.uv_layers.active
            for item in uv_layer.uv:
                u, v = item.vector
                item.vector = (clamp(u, 0.0, 1.0), clamp(v, 0.0, 1.0))

        data.calc_loop_triangles()
        tris = len(data.loop_triangles)
        assert 0 < tris < max_tris, f"{name}: {tris} tris (budget < {max_tris})"
        assert len(data.uv_layers) == 1, f"{name}: expected 1 UV layer"
        if require_uv:
            for item in data.uv_layers.active.uv:
                u, v = item.vector
                assert -1e-5 <= u <= 1.0 + 1e-5 and -1e-5 <= v <= 1.0 + 1e-5, f"{name} UV out of range: {(u, v)}"
        return ob


# ---------------------------------------------------------------------------
# Piece 1a: Great Forewing (SilverMothForewing + SilverMothForewingInlay)
# ---------------------------------------------------------------------------

FORE_LEAD = (
    (0.00, 0.00,  0.30),
    (0.12, 1.05,  0.94),
    (0.28, 2.55,  1.92),
    (0.46, 4.25,  3.04),
    (0.65, 5.95,  3.98),
    (0.82, 7.35,  4.56),
    (0.93, 8.20,  4.62),
    (1.00, 8.64,  4.36),
)

FORE_TRAIL = (
    (0.00, 0.00, -0.26),
    (0.18, 0.90, -0.50),
    (0.42, 2.15, -0.68),
    (0.70, 3.60, -0.72),
    (0.88, 4.45, -0.65),
    (1.00, 4.92, -0.52),
)

FORE_OUTER = (
    (0.00, 4.92, -0.52),
    (0.14, 5.65, -0.02),
    (0.30, 6.22,  0.64),
    (0.46, 6.62,  1.40),
    (0.62, 6.96,  2.18),
    (0.78, 7.40,  3.02),
    (0.91, 8.00,  3.82),
    (1.00, 8.64,  4.36),
)

FORE_VEIN_VS = (0.15, 0.28, 0.41, 0.54, 0.67, 0.80, 0.93)
FORE_EYE_UV = (0.58, 0.62)

FORE_UV_BOUNDS = (-0.25, 8.95, -1.15, 4.95)
HIND_UV_BOUNDS = (-0.25, 6.25, -2.05, 1.35)


def forewing_xz(u: float, v: float) -> tuple[float, float]:
    lx, lz = cubic_interp(FORE_LEAD, u)
    tx, tz = cubic_interp(FORE_TRAIL, u)
    ox, oz = cubic_interp(FORE_OUTER, v)

    cx = tx * (1.0 - v) + lx * v
    cz = tz * (1.0 - v) + lz * v

    ax, az = FORE_OUTER[-1][1], FORE_OUTER[-1][2]
    bx, bz = FORE_OUTER[0][1], FORE_OUTER[0][2]
    dx_out = ox - (bx * (1.0 - v) + ax * v)
    dz_out = oz - (bz * (1.0 - v) + az * v)

    # 7 lush scalloped coves aligned right around the 7 moon phases (troughs align with veins!)
    scallop_env = smoothstep(0.58, 1.0, u) * sin(pi * v) ** 0.72
    scallop = 0.115 * scallop_env * (0.5 + 0.5 * cos((v * 7.0 - 0.5) * tau))

    blend = u * u * (3.0 - 2.0 * u)
    x = cx + dx_out * blend + scallop * 0.92
    z = cz + dz_out * blend - scallop * 0.38

    if u < 0.08:
        t = u / 0.08
        pinch = 1.0 - (1.0 - t) * (1.0 - t) * 0.35 * ((2.0 * v - 1.0) ** 2)
        z *= pinch
    return (x, z)


def forewing_half_y(u: float, v: float) -> float:
    costa = 0.135 * exp(-((1.0 - v) / 0.12) ** 2) * (1.0 - 0.52 * u ** 1.3)
    root = 0.095 * exp(-(u / 0.24) ** 2) * sin(pi * clamp(v, 0.05, 0.95)) ** 0.5

    vein_dip = 0.0
    for vv in FORE_VEIN_VS:
        vein_dip += exp(-((v - vv) / 0.036) ** 2)
    cell_arch = clamp(1.0 - 0.72 * vein_dip, 0.15, 1.0)
    billow_env = sin(pi * u) ** 0.7 * sin(pi * v) ** 0.6
    billow = (0.045 + 0.095 * cell_arch) * billow_env

    eu, ev = FORE_EYE_UV
    d_eye = sqrt(((u - eu) / 0.16) ** 2 + ((v - ev) / 0.18) ** 2)
    eye_dome = 0.032 * exp(-d_eye * d_eye * 1.4)

    base = 0.038 * (1.0 - 0.32 * u)
    return base + costa + root + billow + eye_dome


def forewing_uv(x: float, z: float) -> tuple[float, float]:
    xmin, xmax, zmin, zmax = FORE_UV_BOUNDS
    u = 0.02 + 0.46 * clamp((x - xmin) / (xmax - xmin), 0.0, 1.0)
    v = 0.02 + 0.96 * clamp((z - zmin) / (zmax - zmin), 0.0, 1.0)
    return (u, v)


def hindwing_uv(x: float, z: float) -> tuple[float, float]:
    xmin, xmax, zmin, zmax = HIND_UV_BOUNDS
    u = 0.52 + 0.46 * clamp((x - xmin) / (xmax - xmin), 0.0, 1.0)
    v = 0.02 + 0.96 * clamp((z - zmin) / (zmax - zmin), 0.0, 1.0)
    return (u, v)


def build_wing_skin(
    name: str,
    xz_fn,
    hy_fn,
    uv_fn,
    nu: int,
    nv: int,
    *,
    edge_bevel: float = 0.032,
    max_tris: int = 9000,
) -> bpy.types.Object:
    acc = MeshAcc()
    acc.enable_uvs()

    front_grid = [[0] * (nv + 1) for _ in range(nu + 1)]
    back_grid = [[0] * (nv + 1) for _ in range(nu + 1)]
    uv_grid = [[(0.0, 0.0)] * (nv + 1) for _ in range(nu + 1)]

    for iu in range(nu + 1):
        u = iu / nu
        for iv in range(nv + 1):
            v = iv / nv
            x, z = xz_fn(u, v)
            edge_dist = min(u, 1.0 - u, v, 1.0 - v)
            taper = 0.40 + 0.60 * smoothstep(0.0, 0.09, edge_dist)
            hy = max(0.018, hy_fn(u, v) * taper)
            uv_grid[iu][iv] = uv_fn(x, z)

            front_grid[iu][iv] = len(acc.verts)
            acc.verts.append((x, hy, z))
            back_grid[iu][iv] = len(acc.verts)
            acc.verts.append((x, -hy, z))

    for iu in range(nu):
        for iv in range(nv):
            f00, f10, f11, f01 = front_grid[iu][iv], front_grid[iu + 1][iv], front_grid[iu + 1][iv + 1], front_grid[iu][iv + 1]
            uvs = (uv_grid[iu][iv], uv_grid[iu + 1][iv], uv_grid[iu + 1][iv + 1], uv_grid[iu][iv + 1])
            acc.add_face((f00, f10, f11, f01), is_smooth=True, uv=uvs)

            b00, b10, b11, b01 = back_grid[iu][iv], back_grid[iu + 1][iv], back_grid[iu + 1][iv + 1], back_grid[iu][iv + 1]
            uvs_b = (uv_grid[iu][iv], uv_grid[iu][iv + 1], uv_grid[iu + 1][iv + 1], uv_grid[iu + 1][iv])
            acc.add_face((b00, b01, b11, b10), is_smooth=True, uv=uvs_b)

    perim_coords = (
        [(iu, 0) for iu in range(nu + 1)]
        + [(nu, iv) for iv in range(1, nv + 1)]
        + [(iu, nv) for iu in range(nu - 1, -1, -1)]
        + [(0, iv) for iv in range(nv - 1, 0, -1)]
    )

    np_pts = len(perim_coords)
    mid_ring = []
    for k in range(np_pts):
        iu, iv = perim_coords[k]
        p_cur = Vector(acc.verts[front_grid[iu][iv]])
        iu_p, iv_p = perim_coords[(k - 1) % np_pts]
        iu_n, iv_n = perim_coords[(k + 1) % np_pts]
        p_prev = Vector(acc.verts[front_grid[iu_p][iv_p]])
        p_next = Vector(acc.verts[front_grid[iu_n][iv_n]])
        tang = Vector((p_next.x - p_prev.x, 0.0, p_next.z - p_prev.z))
        if tang.length > 1e-8:
            tang.normalize()
            out_n = Vector((tang.z, 0.0, -tang.x))
        else:
            out_n = Vector((0.0, 0.0, 0.0))
        hy = abs(p_cur.y)
        push = min(edge_bevel, hy * 0.85)
        mid_ring.append(len(acc.verts))
        acc.verts.append((p_cur.x + out_n.x * push, 0.0, p_cur.z + out_n.z * push))

    for k in range(np_pts):
        k2 = (k + 1) % np_pts
        iu1, iv1 = perim_coords[k]
        iu2, iv2 = perim_coords[k2]
        f1, f2 = front_grid[iu1][iv1], front_grid[iu2][iv2]
        b1, b2 = back_grid[iu1][iv1], back_grid[iu2][iv2]
        m1, m2 = mid_ring[k], mid_ring[k2]
        uv1, uv2 = uv_grid[iu1][iv1], uv_grid[iu2][iv2]
        acc.add_face((f1, m1, m2, f2), is_smooth=True, uv=(uv1, uv1, uv2, uv2))
        acc.add_face((m1, b1, b2, m2), is_smooth=True, uv=(uv1, uv1, uv2, uv2))

    return acc.build(name, require_uv=True, max_tris=max_tris)


def build_forewing() -> tuple[bpy.types.Object, bpy.types.Object]:
    skin = build_wing_skin("SilverMothForewing", forewing_xz, forewing_half_y, forewing_uv, nu=38, nv=28)

    acc = MeshAcc()

    def surf_pt(u: float, v: float, y_sign: float, lift: float = 0.030) -> Vector:
        x, z = forewing_xz(u, v)
        edge_dist = min(u, 1.0 - u, v, 1.0 - v)
        taper = 0.40 + 0.60 * smoothstep(0.0, 0.09, edge_dist)
        hy = max(0.018, forewing_half_y(u, v) * taper)
        return Vector((x, y_sign * (hy + lift), z))

    # 1. Sculpted Costa leading spar & scalloped outer rim
    n_costa = 30
    costa_pts = [Vector((forewing_xz(i / n_costa, 1.0)[0], 0.0, forewing_xz(i / n_costa, 1.0)[1])) for i in range(n_costa + 1)]
    costa_r = [0.115 * (1.0 - 0.52 * (i / n_costa) ** 1.15) + 0.032 * exp(-((i / n_costa - 0.18) / 0.25) ** 2) for i in range(n_costa + 1)]
    acc.add_tube(costa_pts, costa_r, sides=6, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)), scale_xy=(1.15, 0.85))

    ax, az = forewing_xz(1.0, 1.0)
    acc.add_star(Vector((ax + 0.14, 0.0, az + 0.04)), outer_r=0.38, inner_r=0.11, depth=0.11, points=4, rot=Matrix.Rotation(-0.62, 3, "Y"))

    n_out = 34
    out_pts = [Vector((forewing_xz(1.0, i / n_out)[0], 0.0, forewing_xz(1.0, i / n_out)[1])) for i in range(n_out + 1)]
    out_r = [0.062 + 0.016 * sin(pi * i / n_out) for i in range(n_out + 1)]
    acc.add_tube(out_pts, out_r, sides=5, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)), scale_xy=(1.2, 0.85))

    n_tr = 18
    tr_pts = [Vector((forewing_xz(i / n_tr, 0.0)[0], 0.0, forewing_xz(i / n_tr, 0.0)[1])) for i in range(n_tr + 1)]
    tr_r = [0.056 * (0.76 + 0.24 * sin(pi * i / n_tr)) for i in range(n_tr + 1)]
    acc.add_tube(tr_pts, tr_r, sides=5, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)))

    # 2. Constellation Vein Network: routed cleanly AROUND the planet & terminating at u=0.78
    # right BEFORE the uninterrupted outer lunar-phase border band (u=0.875)! ZERO overlap!
    nodes = {
        "root": (0.04, 0.50, 0.34),
        "c1":   (0.22, 0.72, 0.25),
        "c2":   (0.25, 0.34, 0.24),
        "c3":   (0.41, 0.86, 0.26),
        "c4":   (0.40, 0.43, 0.30),
        "c5":   (0.46, 0.19, 0.23),
        "f1":   (0.68, 0.90, 0.22),
        "f2":   (0.68, 0.40, 0.26),
        "f3":   (0.68, 0.17, 0.20),
        # Outer constellation pearl endpoints cleanly inside u=0.79 (zero collision with moon phases at u=0.885!)
        "t0":   (0.84, 0.94, -0.09),
        "t1":   (0.79, 0.82, -0.09),
        "t2":   (0.78, 0.53, -0.09),
        "t3":   (0.78, 0.38, -0.09),
        "t4":   (0.78, 0.25, -0.09),
        "t5":   (0.79, 0.12, -0.09),
    }
    vein_edges = [
        ("root", "c1", 0.054, 4),
        ("root", "c2", 0.054, 4),
        ("c1", "c3", 0.048, 4),
        ("c1", "c4", 0.046, 5),
        ("c2", "c4", 0.048, 4),
        ("c2", "c5", 0.048, 4),
        ("c3", "f1", 0.046, 4),
        ("c3", "c4", 0.040, 8),  # Smoothly rides over the silk billow with 8 steps!
        ("c4", "c5", 0.040, 6),
        ("f1", "t0", 0.042, 4),
        ("f1", "t1", 0.040, 3),
        ("c4", "f2", 0.048, 4),
        ("c5", "f2", 0.040, 5),
        ("c5", "f3", 0.045, 4),
        ("f2", "t2", 0.040, 3),
        ("f2", "t3", 0.042, 3),
        ("f3", "t4", 0.040, 3),
        ("f3", "t5", 0.040, 3),
    ]

    for y_sign in (1.0, -1.0):
        for nA, nB, rad, steps in vein_edges:
            u0, v0, _ = nodes[nA]
            u1, v1, _ = nodes[nB]
            lift_v = 0.024 if steps >= 6 else 0.018
            pts = [surf_pt(u0 + (u1 - u0) * (k / steps), v0 + (v1 - v0) * (k / steps), y_sign, lift=lift_v) for k in range(steps + 1)]
            rads = [rad * (0.85 + 0.15 * sin(pi * k / steps)) for k in range(steps + 1)]
            acc.add_tube(pts, rads, sides=4, smooth=True, up_hint=Vector((0.0, y_sign, 0.0)), scale_xy=(0.75, 1.0))

        for _, (nu_p, nv_p, sz) in nodes.items():
            p = surf_pt(nu_p, nv_p, y_sign, lift=0.026)
            if sz > 0:
                acc.add_star(p, outer_r=sz, inner_r=sz * 0.30, depth=0.065, points=4, rot=Matrix.Rotation(-0.28, 3, "Y"))
            else:
                acc.add_sphere(p, abs(sz), abs(sz) * 0.65, abs(sz), u_seg=8, v_seg=5, smooth=True)

    # 3. Hero Eye Spot: Full 360° 3D Tilted Ringed Planet (Saturn) proud on BOTH faces!
    # Back arc hugs cleanly proud of the wing skin (passing BEHIND the planet dome);
    # Front arc sweeps boldly IN FRONT of the planet dome! 100% readable in BOTH clay AND translucent glass!
    px, pz = forewing_xz(*FORE_EYE_UV)
    p_center = Vector((px, 0.0, pz))
    # Plush planetary sphere bulging symmetrically out to +-0.44 studs on BOTH faces!
    acc.add_sphere(p_center, rx=0.52, ry=0.44, rz=0.52, u_seg=24, v_seg=12, smooth=True)

    ring_tilt_xz = -0.40  # Tilted gracefully toward the wingtip!
    ct_r, st_r = cos(ring_tilt_xz), sin(ring_tilt_xz)
    # Wing half-thickness at planet center (~0.17 studs) -> sit back arc at 0.22 (proud of skin, behind planet!),
    # front arc at 0.49 (boldly in front of planet dome!) on BOTH +Y and -Y faces!
    for y_sign in (1.0, -1.0):
        # Inner broad ring + outer slender ring with crisp Cassini division!
        for r_in, r_out, h_th in ((0.66, 0.94, 0.042), (1.01, 1.14, 0.032)):
            segs = 32
            rm = 0.5 * (r_in + r_out)
            prof = [(r_in, 0.0), (rm, h_th), (r_out, 0.0), (rm, -h_th)]
            m = len(prof)
            base = len(acc.verts)
            for i in range(segs):
                a = i * tau / segs
                ca, sa = cos(a), sin(a)
                # Front half (sa < 0) sweeps forward to y=0.49; back half (sa > 0) dips smoothly behind planet dome to y=0.22 (still proud of wing!)
                depth_y = 0.355 - 0.135 * sa
                for rr, nn in prof:
                    lx = rr * ca
                    lz = 0.42 * rr * sa
                    wx = p_center.x + lx * ct_r - lz * st_r
                    wz = p_center.z + lx * st_r + lz * ct_r
                    wy = y_sign * (depth_y + nn)
                    acc.verts.append((wx, wy, wz))
            for i in range(segs):
                ia = base + i * m
                ib = base + ((i + 1) % segs) * m
                for k in range(m):
                    k2 = (k + 1) % m
                    acc.add_face((ia + k, ib + k, ib + k2, ia + k2), is_smooth=True)

        # Two tiny satellite moons perched cleanly on the outer Saturn ring!
        for a_m, r_m in ((0.22, 0.105), (3.42, 0.088)):
            lx = 1.075 * cos(a_m)
            lz = 0.42 * 1.075 * sin(a_m)
            depth_y = 0.355 - 0.135 * sin(a_m)
            m_pos = Vector((p_center.x + lx * ct_r - lz * st_r, y_sign * depth_y, p_center.z + lx * st_r + lz * ct_r))
            acc.add_sphere(m_pos, r_m, r_m * 0.8, r_m, u_seg=10, v_seg=6, smooth=True)

        # Crisp compass sparkles tucked strictly inside the wing around the ringed planet
        pc_face = surf_pt(FORE_EYE_UV[0], FORE_EYE_UV[1], y_sign, lift=0.022)
        for dx_s, dz_s, sz_s in ((-0.74, 0.56, 0.17), (0.82, -0.52, 0.15), (-0.66, -0.56, 0.13), (0.74, 0.62, 0.14)):
            acc.add_star(pc_face + Vector((dx_s, 0.0, dz_s)), outer_r=sz_s, inner_r=sz_s * 0.30, depth=0.045, points=4)

    # 4. Outer Margin: 7 Bold Phases of the Moon seated cleanly in an uninterrupted outer border band!
    phase_list = [
        (0.885, 0.87, 0.00, 0.19),
        (0.885, 0.74, 0.16, 0.21),
        (0.885, 0.61, 0.27, 0.22),
        (0.885, 0.48, 0.50, 0.25),
        (0.885, 0.35, 0.73, 0.22),
        (0.885, 0.22, 0.84, 0.21),
        (0.885, 0.09, 1.00, 0.19),
    ]
    for y_sign in (1.0, -1.0):
        for pu, pv, ph, rad in phase_list:
            p0 = Vector((forewing_xz(pu, max(0.0, pv - 0.02))[0], 0.0, forewing_xz(pu, max(0.0, pv - 0.02))[1]))
            p1 = Vector((forewing_xz(pu, min(1.0, pv + 0.02))[0], 0.0, forewing_xz(pu, min(1.0, pv + 0.02))[1]))
            tang = (p1 - p0).normalized()
            rot_m = Matrix.Rotation(atan2(tang.x, tang.z), 3, "Y")
            c_face = surf_pt(pu, pv, y_sign, lift=0.015)
            acc.add_moon_phase(c_face, radius=rad, phase=ph, y_sign=y_sign, relief=0.068, rot=rot_m, segs=24)

    # 5. Basal Root Clasp Collar
    acc.add_beveled_ring(Vector((0.20, 0.0, 0.02)), r_in=0.22, r_out=0.34, half_thick=0.14, segs=24, smooth=True)

    inlay = acc.build("SilverMothForewingInlay", max_tris=9000)
    return skin, inlay


# ---------------------------------------------------------------------------
# Piece 1b: Great Hindwing (SilverMothHindwing + SilverMothHindwingInlay)
# ---------------------------------------------------------------------------

HIND_UPPER = (
    (0.00, 0.00,  0.30),
    (0.20, 1.20,  0.74),
    (0.45, 2.75,  0.98),
    (0.72, 4.45,  0.86),
    (0.90, 5.42,  0.54),
    (1.00, 5.82,  0.18),
)

HIND_LOWER = (
    (0.00, 0.00, -0.32),
    (0.22, 0.92, -0.82),
    (0.48, 2.08, -1.22),
    (0.74, 3.30, -1.36),
    (0.90, 4.12, -1.38),
    (1.00, 4.56, -1.42),
)

HIND_OUTER = (
    (0.00, 4.56, -1.42),
    (0.10, 4.92, -1.16),
    (0.26, 5.10, -0.88),
    (0.44, 5.50, -0.62),
    (0.64, 5.78, -0.34),
    (0.84, 5.92, -0.05),
    (1.00, 5.82,  0.18),
)

HIND_TAIL_SOCKET = (4.74, 0.0, -1.29)
HIND_VEIN_VS = (0.14, 0.34, 0.54, 0.74, 0.90)
# Nudged slightly lower so the forewing's trailing edge NEVER overlaps the dark eclipse core!
HIND_EYE_UV = (0.55, 0.45)


def hindwing_xz(u: float, v: float) -> tuple[float, float]:
    lx, lz = cubic_interp(HIND_UPPER, u)
    tx, tz = cubic_interp(HIND_LOWER, u)
    ox, oz = cubic_interp(HIND_OUTER, v)

    cx = tx * (1.0 - v) + lx * v
    cz = tz * (1.0 - v) + lz * v

    ax, az = HIND_OUTER[-1][1], HIND_OUTER[-1][2]
    bx, bz = HIND_OUTER[0][1], HIND_OUTER[0][2]
    dx_out = ox - (bx * (1.0 - v) + ax * v)
    dz_out = oz - (bz * (1.0 - v) + az * v)

    scallop_env = smoothstep(0.60, 1.0, u) * smoothstep(0.22, 0.36, v) * sin(pi * v) ** 0.5
    scallop = 0.095 * scallop_env * (0.5 + 0.5 * cos((v * 5.0 - 0.3) * tau))

    blend = u * u * (3.0 - 2.0 * u)
    x = cx + dx_out * blend + scallop * 0.95
    z = cz + dz_out * blend - scallop * 0.25

    if u < 0.08:
        t = u / 0.08
        pinch = 1.0 - (1.0 - t) * (1.0 - t) * 0.35 * ((2.0 * v - 1.0) ** 2)
        z *= pinch
    return (x, z)


def hindwing_half_y(u: float, v: float) -> float:
    upper = 0.095 * exp(-((1.0 - v) / 0.14) ** 2) * (1.0 - 0.5 * u)
    root = 0.085 * exp(-(u / 0.25) ** 2) * sin(pi * clamp(v, 0.05, 0.95)) ** 0.5
    vein_dip = 0.0
    for vv in HIND_VEIN_VS:
        vein_dip += exp(-((v - vv) / 0.042) ** 2)
    cell_arch = clamp(1.0 - 0.70 * vein_dip, 0.15, 1.0)
    billow_env = sin(pi * u) ** 0.7 * sin(pi * v) ** 0.6
    billow = (0.040 + 0.082 * cell_arch) * billow_env
    sock = 0.065 * exp(-((1.0 - u) / 0.12) ** 2 - ((v - 0.05) / 0.10) ** 2)
    base = 0.035 * (1.0 - 0.30 * u)
    return base + upper + root + billow + sock


def build_hindwing() -> tuple[bpy.types.Object, bpy.types.Object]:
    skin = build_wing_skin("SilverMothHindwing", hindwing_xz, hindwing_half_y, hindwing_uv, nu=34, nv=24)

    acc = MeshAcc()

    def surf_pt(u: float, v: float, y_sign: float, lift: float = 0.028) -> Vector:
        x, z = hindwing_xz(u, v)
        edge_dist = min(u, 1.0 - u, v, 1.0 - v)
        taper = 0.40 + 0.60 * smoothstep(0.0, 0.09, edge_dist)
        hy = max(0.018, hindwing_half_y(u, v) * taper)
        return Vector((x, y_sign * (hy + lift), z))

    # 1. Sculpted Rim Frame
    n_up = 26
    up_pts = [Vector((hindwing_xz(i / n_up, 1.0)[0], 0.0, hindwing_xz(i / n_up, 1.0)[1])) for i in range(n_up + 1)]
    acc.add_tube(up_pts, [0.082 * (1.0 - 0.35 * (i / n_up)) for i in range(n_up + 1)], sides=6, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)))

    n_out = 30
    out_pts = [Vector((hindwing_xz(1.0, i / n_out)[0], 0.0, hindwing_xz(1.0, i / n_out)[1])) for i in range(n_out + 1)]
    acc.add_tube(out_pts, [0.058 + 0.014 * sin(pi * i / n_out) for i in range(n_out + 1)], sides=6, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)))

    n_lo = 24
    lo_pts = [Vector((hindwing_xz(i / n_lo, 0.0)[0], 0.0, hindwing_xz(i / n_lo, 0.0)[1])) for i in range(n_lo + 1)]
    acc.add_tube(lo_pts, [0.058 + 0.012 * (i / n_lo) for i in range(n_lo + 1)], sides=6, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)))

    # Ornate Tail Socket Collar + star clasp!
    sx, _, sz = HIND_TAIL_SOCKET
    rot_sock = Matrix.Rotation(0.95, 3, "Y") @ Matrix.Rotation(pi * 0.5, 3, "X")
    acc.add_beveled_ring(Vector((sx, 0.0, sz)), r_in=0.14, r_out=0.28, half_thick=0.11, segs=24, rot=rot_sock, smooth=True)
    for y_sign in (1.0, -1.0):
        acc.add_star(surf_pt(0.93, 0.07, y_sign, lift=0.042), outer_r=0.26, inner_r=0.085, depth=0.065, points=4)

    # 2. Constellation Veins routed cleanly AROUND eclipse & ending cleanly at u=0.78 before the moon-phase border!
    nodes = {
        "root": (0.04, 0.52, 0.28),
        "m1":   (0.24, 0.79, 0.22),
        "m2":   (0.25, 0.20, 0.24),
        "m3":   (0.52, 0.91, 0.22),
        "m4":   (0.54, 0.11, 0.24),
        "m5":   (0.72, 0.87, 0.20),
        "m6":   (0.72, 0.18, 0.20),
        "e0":   (0.82, 0.94, -0.08),
        "e1":   (0.78, 0.78, -0.08),
        "e2":   (0.78, 0.29, -0.08),
        "sock": (0.96, 0.05, -0.09),
    }
    edges = [
        ("root", "m1", 0.046, 4),
        ("root", "m2", 0.046, 4),
        ("m1", "m3", 0.042, 4),
        ("m2", "m4", 0.044, 4),
        ("m1", "m2", 0.040, 8),  # 8 steps so vertical brace rides smoothly over the billow!
        ("m3", "m5", 0.040, 4),
        ("m4", "m6", 0.040, 4),
        ("m4", "sock", 0.048, 5),
        ("m5", "e0", 0.038, 3),
        ("m5", "e1", 0.038, 3),
        ("m6", "e2", 0.038, 3),
        ("m6", "sock", 0.040, 4),
    ]
    for y_sign in (1.0, -1.0):
        for nA, nB, rad, steps in edges:
            u0, v0, _ = nodes[nA]
            u1, v1, _ = nodes[nB]
            lift_v = 0.024 if steps >= 6 else 0.018
            pts = [surf_pt(u0 + (u1 - u0) * (k / steps), v0 + (v1 - v0) * (k / steps), y_sign, lift=lift_v) for k in range(steps + 1)]
            acc.add_tube(pts, [rad for _ in range(steps + 1)], sides=4, smooth=True, up_hint=Vector((0.0, y_sign, 0.0)), scale_xy=(0.75, 1.0))
        for _, (nu_p, nv_p, sz) in nodes.items():
            p = surf_pt(nu_p, nv_p, y_sign, lift=0.025)
            if sz > 0:
                acc.add_star(p, outer_r=sz, inner_r=sz * 0.30, depth=0.055, points=4)
            else:
                acc.add_sphere(p, abs(sz), abs(sz) * 0.65, abs(sz), u_seg=8, v_seg=5, smooth=True)

    # 3. Hero Eye Spot: TOTAL ECLIPSE (unobstructed pure dark disc + crisp blazing ring + 20 faceted rays + diamond-ring flare!)
    for y_sign in (1.0, -1.0):
        ec = surf_pt(HIND_EYE_UV[0], HIND_EYE_UV[1], y_sign, lift=0.024)
        acc.add_beveled_ring(ec, r_in=0.45, r_out=0.58, half_thick=0.058, segs=32, smooth=True)
        acc.add_beveled_ring(ec, r_in=0.66, r_out=0.71, half_thick=0.032, segs=32, smooth=True)
        n_rays = 20
        for i in range(n_rays):
            ang = i * tau / n_rays
            is_long = (i % 2 == 0)
            r0 = 0.56
            r1 = 1.08 if is_long else 0.85
            half_w = 0.064 if is_long else 0.046
            ca, sa = cos(ang), sin(ang)
            tx, tz = -sa, ca
            p_in_l = ec + Vector((r0 * ca - half_w * tx, -y_sign * 0.02, r0 * sa - half_w * tz))
            p_in_r = ec + Vector((r0 * ca + half_w * tx, -y_sign * 0.02, r0 * sa + half_w * tz))
            p_mid = ec + Vector(((r0 + (r1 - r0) * 0.32) * ca, y_sign * 0.060, (r0 + (r1 - r0) * 0.32) * sa))
            p_tip = ec + Vector((r1 * ca, y_sign * 0.008, r1 * sa))
            p_in_b = ec + Vector((r0 * ca, y_sign * 0.044, r0 * sa))
            b = len(acc.verts)
            acc.verts.extend([tuple(p_in_l), tuple(p_in_r), tuple(p_mid), tuple(p_tip), tuple(p_in_b)])
            acc.add_face((b + 0, b + 4, b + 2), is_smooth=False)
            acc.add_face((b + 4, b + 1, b + 2), is_smooth=False)
            acc.add_face((b + 0, b + 2, b + 3), is_smooth=False)
            acc.add_face((b + 2, b + 1, b + 3), is_smooth=False)
            acc.add_face((b + 0, b + 3, b + 1), is_smooth=False)
            acc.add_face((b + 0, b + 1, b + 4), is_smooth=False)
        flare_ang = 0.62
        flare_pos = ec + Vector((0.52 * cos(flare_ang), y_sign * 0.040, 0.52 * sin(flare_ang)))
        acc.add_star(flare_pos, outer_r=0.40, inner_r=0.105, depth=0.078, points=4, rot=Matrix.Rotation(0.35, 3, "Y"))

    # 4. Outer Margin: 5 Bold Phases of the Moon in an uninterrupted outer border band!
    h_phases = [
        (0.885, 0.87, 0.00, 0.155),
        (0.885, 0.72, 0.17, 0.175),
        (0.885, 0.56, 0.50, 0.205),
        (0.885, 0.40, 0.83, 0.175),
        (0.885, 0.25, 1.00, 0.155),
    ]
    for y_sign in (1.0, -1.0):
        for pu, pv, ph, rad in h_phases:
            p0 = Vector((hindwing_xz(pu, max(0.0, pv - 0.02))[0], 0.0, hindwing_xz(pu, max(0.0, pv - 0.02))[1]))
            p1 = Vector((hindwing_xz(pu, min(1.0, pv + 0.02))[0], 0.0, hindwing_xz(pu, min(1.0, pv + 0.02))[1]))
            tang = (p1 - p0).normalized()
            rot_m = Matrix.Rotation(atan2(tang.x, tang.z), 3, "Y")
            c_face = surf_pt(pu, pv, y_sign, lift=0.015)
            acc.add_moon_phase(c_face, radius=rad, phase=ph, y_sign=y_sign, relief=0.056, rot=rot_m, segs=24)

    acc.add_beveled_ring(Vector((0.18, 0.0, 0.0)), r_in=0.18, r_out=0.28, half_thick=0.12, segs=24, smooth=True)

    inlay = acc.build("SilverMothHindwingInlay", max_tris=9000)
    return skin, inlay


# ---------------------------------------------------------------------------
# Piece 2: Hindwing Tail Ribbon (SilverMothTailRibbon + SilverMothTailRibbonInlay)
# ---------------------------------------------------------------------------

def tail_spine_pt(t: float) -> Vector:
    # Graceful outward-sweeping luna streamer (~4.0 studs chord, keeping tips cleanly airborne!)
    x = 3.92 * t + 0.26 * sin(pi * t) - 0.10 * sin(tau * t)
    z = -0.86 * t - 0.36 * sin(pi * t) + 0.20 * sin(tau * t)
    return Vector((x, 0.0, z))


def tail_frame(t: float):
    dt = 0.005
    p0 = tail_spine_pt(max(0.0, t - dt))
    p1 = tail_spine_pt(min(1.0, t + dt))
    tang = (p1 - p0).normalized()
    in_plane = Vector((-tang.z, 0.0, tang.x)).normalized()
    out_y = Vector((0.0, 1.0, 0.0))
    # Silky 180-degree twist along the streamer returning smoothly flat for the flared pendant!
    twist = pi * smootherstep(0.12, 0.72, t)
    w_dir = (in_plane * cos(twist) + out_y * sin(twist)).normalized()
    n_dir = tang.cross(w_dir).normalized()
    return tang, w_dir, n_dir


def tail_half_width(t: float) -> float:
    """Silky continuous ribbon profile: smooth root -> slender twisted waist -> graceful leaf paddle (ZERO kinks!)."""
    waist = 0.19 * (1.0 - t) + 0.13 * t - 0.055 * sin(pi * t)
    # Broad, smooth leaf swell around t=0.84 tapering gracefully to a soft point at t=1.0
    paddle = 0.145 * exp(-((t - 0.83) / 0.16) ** 2)
    tip_taper = smoothstep(1.0, 0.90, t)
    return max(0.036, (waist + paddle) * (0.22 + 0.78 * tip_taper))


def build_tail_ribbon() -> tuple[bpy.types.Object, bpy.types.Object]:
    acc = MeshAcc()
    acc.enable_uvs()

    n_len = 52
    prof = [
        (-1.00,  0.00), (-0.82,  0.85), (-0.40,  0.55), (0.00,  0.42),
        ( 0.40,  0.55), ( 0.82,  0.85), ( 1.00,  0.00), (0.82, -0.85),
        ( 0.40, -0.55), ( 0.00, -0.42), (-0.40, -0.55), (-0.82, -0.85),
    ]
    m = len(prof)

    p_start = tail_spine_pt(0.0) - tail_frame(0.0)[0] * 0.03
    pole0 = len(acc.verts)
    acc.verts.append(tuple(p_start))

    ring_start = len(acc.verts)
    for i in range(n_len + 1):
        t = i / n_len
        p = tail_spine_pt(t)
        _, w_dir, n_dir = tail_frame(t)
        hw = tail_half_width(t)
        ht = 0.050 * (1.0 - 0.32 * t) + 0.022 * exp(-((t - 0.83) / 0.14) ** 2)
        for sw, st in prof:
            acc.verts.append(tuple(p + w_dir * (sw * hw) + n_dir * (st * ht)))

    p_end = tail_spine_pt(1.0) + tail_frame(1.0)[0] * 0.06
    pole1 = len(acc.verts)
    acc.verts.append(tuple(p_end))

    for k in range(m):
        k2 = (k + 1) % m
        acc.add_face((pole0, ring_start + k2, ring_start + k), is_smooth=True, uv=((0.5, 0.0), ((k + 1) / m, 0.02), (k / m, 0.02)))

    for i in range(n_len):
        a = ring_start + i * m
        b = ring_start + (i + 1) * m
        v0, v1 = i / n_len, (i + 1) / n_len
        for k in range(m):
            k2 = (k + 1) % m
            u0, u1 = k / m, (k + 1) / m
            acc.add_face((a + k, b + k, b + k2, a + k2), is_smooth=True, uv=((u0, v0), (u0, v1), (u1, v1), (u1, v0)))

    last = ring_start + n_len * m
    for k in range(m):
        k2 = (k + 1) % m
        acc.add_face((pole1, last + k, last + k2), is_smooth=True, uv=((0.5, 1.0), (k / m, 0.98), ((k + 1) / m, 0.98)))

    skin = acc.build("SilverMothTailRibbon", require_uv=True, max_tris=2500)

    iacc = MeshAcc()
    # Finished golden socket cuff right at t=0 so the root end looks like fine jewelry!
    t0, w0, n0 = tail_frame(0.0)
    rot_cuff = Matrix((w0, t0, n0)).transposed()
    iacc.add_beveled_ring(tail_spine_pt(0.0), r_in=0.06, r_out=0.22, half_thick=0.065, segs=18, rot=rot_cuff, smooth=True)

    n_e = 40
    for side in (-1.0, 1.0):
        pts, rads = [], []
        for i in range(n_e + 1):
            t = i / n_e
            p = tail_spine_pt(t)
            _, w_dir, _ = tail_frame(t)
            hw = tail_half_width(t)
            pts.append(p + w_dir * (side * (hw + 0.015)))
            rads.append(0.042 * (0.76 + 0.24 * (1.0 - t)))
        iacc.add_tube(pts, rads, sides=6, smooth=True)

    # 3 crisp constellation star beads nested cleanly along the ribbon's spine
    for t_b in (0.20, 0.50, 0.80):
        p = tail_spine_pt(t_b)
        tang, w_dir, n_dir = tail_frame(t_b)
        rot_b = Matrix((tang, n_dir, w_dir)).transposed()
        iacc.add_star(p, outer_r=0.16, inner_r=0.055, depth=0.072, points=4, rot=rot_b)

    # Bold Terminal 4-Point Celestial Star at the tip!
    tip_p = tail_spine_pt(1.0)
    tang_end, _, _ = tail_frame(1.0)
    rot_star = Matrix.Rotation(atan2(tang_end.x, tang_end.z), 3, "Y")
    star_center = tip_p + tang_end * 0.30
    iacc.add_star(star_center, outer_r=0.60, inner_r=0.16, depth=0.15, points=4, rot=rot_star)
    iacc.add_beveled_ring(star_center, r_in=0.28, r_out=0.35, half_thick=0.044, segs=24, smooth=True)
    iacc.add_sphere(star_center + tang_end * 0.72, 0.092, 0.082, 0.092, u_seg=10, v_seg=6, smooth=True)

    inlay = iacc.build("SilverMothTailRibbonInlay", max_tris=2500)
    return skin, inlay


# ---------------------------------------------------------------------------
# Piece 3: Lantern Moth (Body + Wing + WingInlay, EACH < 2500 tris!)
# ---------------------------------------------------------------------------

def build_lantern_moth() -> tuple[bpy.types.Object, bpy.types.Object, bpy.types.Object]:
    bacc = MeshAcc()

    # 1. Plump sculpted velvet thorax
    bacc.add_sphere(Vector((0.0, 0.02, 0.02)), rx=0.162, ry=0.195, rz=0.148, u_seg=12, v_seg=8, smooth=True)

    # 2. Integrated fluffy velvet neck ruff (8 broader soft petals tucked naturally into thorax!)
    for k in range(8):
        ang = k * tau / 8.0
        tuft_dir = Vector((cos(ang) * 0.75, -0.58, sin(ang) * 0.75)).normalized()
        tuft_pos = Vector((0.112 * cos(ang), 0.148, 0.028 + 0.102 * sin(ang)))
        rot_t = tuft_dir.to_track_quat("Z", "Y").to_matrix()
        bacc.add_sphere(tuft_pos, rx=0.068, ry=0.052, rz=0.085, u_seg=6, v_seg=5, rot=rot_t, smooth=True)

    # 3. Cozy Head + Large Cute Stylized Eyes
    bacc.add_sphere(Vector((0.0, 0.242, 0.044)), rx=0.106, ry=0.098, rz=0.096, u_seg=12, v_seg=8, smooth=True)
    for side in (-1.0, 1.0):
        bacc.add_sphere(Vector((side * 0.082, 0.278, 0.062)), rx=0.046, ry=0.048, rz=0.048, u_seg=10, v_seg=6, smooth=True)

    # 4. Graceful Sweeping Feathered Plumose Moth Antennae!
    for side in (-1.0, 1.0):
        n_ant = 10
        ant_pts, ant_r = [], []
        for i in range(n_ant + 1):
            t = i / n_ant
            ax = side * (0.042 + 0.21 * t + 0.06 * sin(pi * t))
            ay = 0.29 + 0.26 * t - 0.05 * t * t
            az = 0.10 + 0.17 * sin(pi * 0.70 * t) + 0.04 * t
            ant_pts.append(Vector((ax, ay, az)))
            ant_r.append(0.015 * (1.0 - 0.50 * t))
        bacc.add_tube(ant_pts, ant_r, sides=4, smooth=True)

        for k in range(2, n_ant - 1):
            t = k / n_ant
            base_p = ant_pts[k]
            tang = (ant_pts[k + 1] - ant_pts[k - 1]).normalized()
            out_v = Vector((side * 0.88, 0.30, 0.38)).normalized()
            in_v = Vector((-side * 0.30, 0.35, 0.88)).normalized()
            env = sin(pi * t) ** 0.70
            for pdir, flen in ((out_v, 0.125 * env), (in_v, 0.082 * env)):
                tip_p = base_p + pdir * flen + tang * (flen * 0.42)
                bacc.add_tube([base_p, tip_p], [0.011, 0.004], sides=3, smooth=False)

    # 5. Silky-Smooth Open Crescent-Moon Lantern Cage Abdomen with Luminous Star Inside!
    rot_col = Matrix.Rotation(pi * 0.5, 3, "X")
    bacc.add_beveled_ring(Vector((0.0, -0.13, 0.01)), r_in=0.075, r_out=0.118, half_thick=0.028, segs=12, rot=rot_col, smooth=True)

    # Smooth Crescent-Moon outer cradle
    n_cr = 18
    cr_pts, cr_r = [], []
    for i in range(n_cr + 1):
        t = i / n_cr
        theta = -0.42 * pi + 1.18 * pi * t
        cy = -0.36 - 0.25 * sin(theta)
        cz = 0.03 - 0.24 * cos(theta)
        cr_pts.append(Vector((0.0, cy, cz)))
        cr_r.append(0.015 + 0.056 * sin(pi * t) ** 0.85)
    bacc.add_tube(cr_pts, cr_r, sides=6, smooth=True, up_hint=Vector((1.0, 0.0, 0.0)), scale_xy=(0.85, 1.25))

    # 4 silky-smooth 10-segment curved lantern-cage meridian ribs (ZERO angular kinks!)
    for ra in (-1.22, -0.45, 0.45, 1.22):
        r_pts, r_rads = [], []
        for i in range(10):
            t = i / 9.0
            y = -0.13 - 0.48 * t
            rad = 0.095 + 0.135 * sin(pi * t) ** 0.85 - 0.06 * t
            x = rad * sin(ra)
            z = 0.01 + 0.03 * sin(pi * t) + rad * cos(ra) * 0.88
            r_pts.append(Vector((x, y, z)))
            r_rads.append(0.012 * (0.82 + 0.18 * sin(pi * t)))
        bacc.add_tube(r_pts, r_rads, sides=4, smooth=True)

    # Bold 3D 4-point Celestial Star suspended right inside the open crescent lantern cage!
    star_pos = Vector((0.0, -0.36, -0.02))
    bacc.add_star(star_pos, outer_r=0.132, inner_r=0.045, depth=0.054, points=4, rot=Matrix.Rotation(pi * 0.5, 3, "Z"))
    bacc.add_star(star_pos, outer_r=0.120, inner_r=0.042, depth=0.048, points=4, rot=Matrix.Rotation(pi * 0.5, 3, "X"))

    # 6. Six Graceful Curved Tucked Legs (smooth 4-sided rounded legs instead of flat triangles!)
    for side in (-1.0, 1.0):
        for y_off, spread in ((0.11, 0.078), (0.02, 0.094), (-0.07, 0.082)):
            l0 = Vector((side * 0.055, y_off, -0.082))
            l1 = Vector((side * (spread + 0.038), y_off - 0.015, -0.148))
            l2 = Vector((side * (spread - 0.020), y_off - 0.048, -0.212))
            bacc.add_tube([l0, l1, l2], [0.013, 0.010, 0.006], sides=4, smooth=True)

    body = bacc.build("SilverMothLanternBody", max_tris=2500)

    # --- 3b. SilverMothLanternWing + SilverMothLanternWingInlay (ULTRA-SMOOTH luna outline!) ---
    LW_FORE = (
        (0.00, 0.00,  0.07),
        (0.22, 0.18,  0.22),
        (0.50, 0.44,  0.37),
        (0.76, 0.65,  0.42),
        (0.91, 0.74,  0.38),
        (1.00, 0.77,  0.30),
    )
    LW_HIND = (
        (0.00, 0.00, -0.08),
        (0.30, 0.11, -0.22),
        (0.65, 0.22, -0.38),
        (1.00, 0.30, -0.52),
    )
    LW_OUTER = (
        (0.00, 0.30, -0.52),
        (0.14, 0.38, -0.37),
        (0.28, 0.48, -0.25),
        (0.42, 0.46, -0.11),
        (0.56, 0.51, -0.02),
        (0.72, 0.61,  0.09),
        (0.87, 0.70,  0.20),
        (1.00, 0.77,  0.30),
    )

    def lwing_xy(u: float, v: float) -> tuple[float, float]:
        fx, fy = cubic_interp(LW_FORE, u)
        hx, hy = cubic_interp(LW_HIND, u)
        ox, oy = cubic_interp(LW_OUTER, v)
        cx = hx * (1.0 - v) + fx * v
        cy = hy * (1.0 - v) + fy * v
        ax, ay = LW_OUTER[-1][1], LW_OUTER[-1][2]
        bx, by = LW_OUTER[0][1], LW_OUTER[0][2]
        blend = u * u * (3.0 - 2.0 * u)
        return (cx + (ox - (bx * (1.0 - v) + ax * v)) * blend, cy + (oy - (by * (1.0 - v) + ay * v)) * blend)

    def lwing_hz(u: float, v: float) -> float:
        costa = 0.018 * exp(-((1.0 - v) / 0.16) ** 2) * (1.0 - 0.5 * u)
        billow = 0.016 * sin(pi * u) ** 0.7 * sin(pi * v) ** 0.6 * (0.65 + 0.35 * cos(v * 3.0 * tau))
        return 0.008 + costa + billow

    # Increase grid to 18x18 (1,440 tris < 2,500) so the lantern wing silhouette is BUTTER-SMOOTH up close!
    wacc = MeshAcc()
    wacc.enable_uvs()
    nu, nv = 18, 18
    top_g = [[0] * (nv + 1) for _ in range(nu + 1)]
    bot_g = [[0] * (nv + 1) for _ in range(nu + 1)]
    uv_g = [[(0.0, 0.0)] * (nv + 1) for _ in range(nu + 1)]

    for iu in range(nu + 1):
        u = iu / nu
        for iv in range(nv + 1):
            v = iv / nv
            x, y = lwing_xy(u, v)
            ed = min(u, 1.0 - u, v, 1.0 - v)
            taper = 0.4 + 0.6 * smoothstep(0.0, 0.12, ed)
            hz = max(0.005, lwing_hz(u, v) * taper)
            uv_g[iu][iv] = (clamp((x + 0.02) / 0.80, 0.0, 1.0), clamp((y + 0.56) / 1.00, 0.0, 1.0))
            top_g[iu][iv] = len(wacc.verts)
            wacc.verts.append((x, y, hz))
            bot_g[iu][iv] = len(wacc.verts)
            wacc.verts.append((x, y, -hz))

    for iu in range(nu):
        for iv in range(nv):
            t00, t10, t11, t01 = top_g[iu][iv], top_g[iu + 1][iv], top_g[iu + 1][iv + 1], top_g[iu][iv + 1]
            b00, b10, b11, b01 = bot_g[iu][iv], bot_g[iu + 1][iv], bot_g[iu + 1][iv + 1], bot_g[iu][iv + 1]
            uvs = (uv_g[iu][iv], uv_g[iu + 1][iv], uv_g[iu + 1][iv + 1], uv_g[iu][iv + 1])
            wacc.add_face((t00, t10, t11, t01), is_smooth=True, uv=uvs)
            uvs_b = (uv_g[iu][iv], uv_g[iu][iv + 1], uv_g[iu + 1][iv + 1], uv_g[iu + 1][iv])
            wacc.add_face((b00, b01, b11, b10), is_smooth=True, uv=uvs_b)

    perim = (
        [(iu, 0) for iu in range(nu + 1)]
        + [(nu, iv) for iv in range(1, nv + 1)]
        + [(iu, nv) for iu in range(nu - 1, -1, -1)]
        + [(0, iv) for iv in range(nv - 1, 0, -1)]
    )
    for k in range(len(perim)):
        k2 = (k + 1) % len(perim)
        iu1, iv1 = perim[k]
        iu2, iv2 = perim[k2]
        wacc.add_face(
            (top_g[iu1][iv1], bot_g[iu1][iv1], bot_g[iu2][iv2], top_g[iu2][iv2]),
            is_smooth=True,
            uv=(uv_g[iu1][iv1], uv_g[iu1][iv1], uv_g[iu2][iv2], uv_g[iu2][iv2]),
        )

    lwing = wacc.build("SilverMothLanternWing", require_uv=True, max_tris=2500)

    # Lantern Wing Inlay (silky 24+ segment rim & smooth curved veins on BOTH +Z and -Z!)
    liacc = MeshAcc()

    def lw_pt(u: float, v: float, z_sign: float, lift: float = 0.008) -> Vector:
        x, y = lwing_xy(u, v)
        ed = min(u, 1.0 - u, v, 1.0 - v)
        taper = 0.4 + 0.6 * smoothstep(0.0, 0.12, ed)
        hz = max(0.005, lwing_hz(u, v) * taper)
        return Vector((x, y, z_sign * (hz + lift)))

    n_f = 24
    f_pts = [Vector((lwing_xy(i / n_f, 1.0)[0], lwing_xy(i / n_f, 1.0)[1], 0.0)) for i in range(n_f + 1)]
    liacc.add_tube(f_pts, [0.022 * (1.0 - 0.35 * i / n_f) for i in range(n_f + 1)], sides=6, smooth=True, up_hint=Vector((0.0, 0.0, 1.0)))

    n_o = 28
    o_pts = [Vector((lwing_xy(1.0, i / n_o)[0], lwing_xy(1.0, i / n_o)[1], 0.0)) for i in range(n_o + 1)]
    liacc.add_tube(o_pts, [0.017 for _ in range(n_o + 1)], sides=5, smooth=True, up_hint=Vector((0.0, 0.0, 1.0)))

    n_h = 16
    h_pts = [Vector((lwing_xy(i / n_h, 0.0)[0], lwing_xy(i / n_h, 0.0)[1], 0.0)) for i in range(n_h + 1)]
    liacc.add_tube(h_pts, [0.016 for _ in range(n_h + 1)], sides=5, smooth=True, up_hint=Vector((0.0, 0.0, 1.0)))

    rot_xy = Matrix.Rotation(pi * 0.5, 3, "X")
    for z_sign in (1.0, -1.0):
        # Smooth organic veins terminating cleanly at u=0.80 with tiny pearl stars (zero sharp outer elbow!)
        for vv, u_end in ((0.16, 0.84), (0.39, 0.78), (0.61, 0.78), (0.87, 0.84)):
            vpts = [lw_pt(u_end * (k / 8.0), vv, z_sign, lift=0.004) for k in range(9)]
            liacc.add_tube(vpts, [0.011 * (1.0 - 0.35 * k / 8.0) for k in range(9)], sides=4, smooth=True, up_hint=Vector((0.0, 0.0, z_sign)))
        # Mini crescent moon tucked cleanly between the two upper forewing veins (v=0.75)!
        c_fore = lw_pt(0.62, 0.75, z_sign, lift=0.006)
        liacc.add_moon_phase(c_fore, radius=0.095, phase=0.16, y_sign=-z_sign, relief=0.018, rot=rot_xy, segs=16)
        # Mini 4-point star tucked cleanly between the hindwing veins (v=0.27)!
        c_hind = lw_pt(0.58, 0.27, z_sign, lift=0.006)
        liacc.add_star(c_hind, outer_r=0.082, inner_r=0.028, depth=0.020, points=4, rot=rot_xy)

    tx, ty = lwing_xy(1.0, 0.0)
    liacc.add_star(Vector((tx + 0.02, ty - 0.03, 0.0)), outer_r=0.078, inner_r=0.026, depth=0.024, points=4, rot=rot_xy)

    lwing_inlay = liacc.build("SilverMothLanternWingInlay", max_tris=2500)
    return body, lwing, lwing_inlay


# ---------------------------------------------------------------------------
# Piece 4: Crescent Moon (SilverMothCrescent + SilverMothCrescentInlay)
# ---------------------------------------------------------------------------

CRES_R_OUT = 3.50
CRES_HALF_ARC = 2.04
CRES_TILT = -0.15

CRES_CRATERS = (
    (0.46, 0.56, 0.44, 0.065),
    (0.32, 0.62, 0.28, 0.048),
    (0.62, 0.48, 0.34, 0.052),
    (0.22, 0.50, 0.19, 0.035),
    (0.74, 0.60, 0.22, 0.038),
)


def crescent_params(s: float):
    theta = pi + CRES_HALF_ARC - 2.0 * CRES_HALF_ARC * s
    w_env = sin(pi * s) ** 0.92
    r_out = CRES_R_OUT
    r_in = CRES_R_OUT - 1.62 * w_env
    half_y = 0.74 * (sin(pi * s) ** 0.98)
    return theta, r_out, r_in, half_y


def crescent_rot_xz(x: float, z: float) -> tuple[float, float]:
    ct, st = cos(CRES_TILT), sin(CRES_TILT)
    return (x * ct - z * st, x * st + z * ct)


def crescent_point(s: float, phi: float, *, with_craters: bool = True) -> tuple[Vector, float, float]:
    theta, r_out, r_in, half_y = crescent_params(s)
    u_rad = 0.5 + 0.5 * cos(phi)
    r = r_in + (r_out - r_in) * u_rad

    sp = sin(phi)
    y_shape = (abs(sp) ** 0.85) * (0.72 + 0.36 * u_rad)
    y = (1.0 if sp >= 0 else -1.0) * half_y * y_shape

    if with_craters and half_y > 0.08:
        for cs, cu, crad, cdep in CRES_CRATERS:
            ds = (s - cs) * (2.0 * CRES_HALF_ARC * 2.75)
            du = (u_rad - cu) * (r_out - r_in)
            d = sqrt(ds * ds + du * du)
            if d < crad * 1.45:
                q = d / crad
                bowl = -cdep * exp(-q * q * 2.2) + cdep * 0.28 * exp(-((q - 1.0) / 0.25) ** 2)
                y += (1.0 if sp >= 0 else -1.0) * bowl * (abs(sp) ** 0.6)

    x0 = r * cos(theta)
    z0 = r * sin(theta)
    x, z = crescent_rot_xz(x0, z0)
    return Vector((x, y, z)), u_rad, s


def crescent_normal(s: float, phi: float, y_sign: float) -> Vector:
    pc, _, _ = crescent_point(s, phi, with_craters=False)
    ps, _, _ = crescent_point(clamp(s + 0.008, 0.01, 0.99), phi, with_craters=False)
    pp, _, _ = crescent_point(s, phi + 0.04, with_craters=False)
    nrm = (ps - pc).cross(pp - pc).normalized()
    if nrm.y * y_sign < 0:
        nrm = -nrm
    return nrm


def build_crescent() -> tuple[bpy.types.Object, bpy.types.Object]:
    acc = MeshAcc()
    acc.enable_uvs()

    n_arc = 72
    n_prof = 28

    p_bot, _, _ = crescent_point(0.0, 0.0, with_craters=False)
    p_top, _, _ = crescent_point(1.0, 0.0, with_craters=False)
    assert p_top.z > 0 and p_bot.z < 0

    pole_bot = len(acc.verts)
    acc.verts.append(tuple(p_bot))

    ring_start = len(acc.verts)
    uv_rings = []
    for i in range(1, n_arc):
        t_lin = i / n_arc
        s = 0.5 - 0.5 * cos(pi * t_lin) * 0.35 + (t_lin - 0.5) * 0.65
        uv_row = []
        for j in range(n_prof):
            phi = j * tau / n_prof
            pt, u_rad, s_val = crescent_point(s, phi, with_craters=True)
            acc.verts.append(tuple(pt))
            uv_row.append((clamp(u_rad, 0.01, 0.99), clamp(s_val, 0.01, 0.99)))
        uv_rings.append(uv_row)

    pole_top = len(acc.verts)
    acc.verts.append(tuple(p_top))

    for j in range(n_prof):
        j2 = (j + 1) % n_prof
        acc.add_face((pole_bot, ring_start + j, ring_start + j2), is_smooth=True, uv=((0.5, 0.0), uv_rings[0][j], uv_rings[0][j2]))

    for i in range(n_arc - 2):
        a = ring_start + i * n_prof
        b = ring_start + (i + 1) * n_prof
        for j in range(n_prof):
            j2 = (j + 1) % n_prof
            acc.add_face(
                (a + j, b + j, b + j2, a + j2),
                is_smooth=True,
                uv=(uv_rings[i][j], uv_rings[i + 1][j], uv_rings[i + 1][j2], uv_rings[i][j2]),
            )

    last = ring_start + (n_arc - 2) * n_prof
    for j in range(n_prof):
        j2 = (j + 1) % n_prof
        acc.add_face((pole_top, last + j2, last + j), is_smooth=True, uv=((0.5, 1.0), uv_rings[-1][j2], uv_rings[-1][j]))

    skin = acc.build("SilverMothCrescent", require_uv=True, max_tris=9000)

    iacc = MeshAcc()
    n_rim = 48
    out_pts, out_r, in_pts, in_r = [], [], [], []
    for i in range(n_rim + 1):
        s = i / n_rim
        po, _, _ = crescent_point(s, 0.0, with_craters=False)
        pi_pt, _, _ = crescent_point(s, pi, with_craters=False)
        n_out = Vector((po.x, 0.0, po.z)).normalized()
        out_pts.append(po + n_out * 0.035)
        out_r.append(0.044 + 0.052 * sin(pi * s) ** 0.7)
        in_pts.append(pi_pt - n_out * 0.026)
        in_r.append(0.038 + 0.042 * sin(pi * s) ** 0.7)

    iacc.add_tube(out_pts, out_r, sides=8, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)), scale_xy=(0.85, 1.15))
    iacc.add_tube(in_pts, in_r, sides=8, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)), scale_xy=(0.85, 1.15))

    iacc.add_sphere(p_top, 0.095, 0.095, 0.095, u_seg=12, v_seg=8, smooth=True)
    iacc.add_sphere(p_bot, 0.085, 0.085, 0.085, u_seg=12, v_seg=8, smooth=True)

    for y_sign in (1.0, -1.0):
        for cs, cu, crad, _ in CRES_CRATERS:
            _, r_out_c, r_in_c, _ = crescent_params(cs)
            arc_scale = 2.0 * CRES_HALF_ARC * 2.75
            rad_scale = max(0.35, r_out_c - r_in_c)
            segs = 24
            ring_pts = []
            for k in range(segs):
                a = k * tau / segs
                s_k = clamp(cs + (crad * 0.94 * cos(a)) / arc_scale, 0.06, 0.94)
                u_k = clamp(cu + (crad * 0.94 * sin(a)) / rad_scale, 0.10, 0.90)
                phi_k = math.acos(clamp(2.0 * u_k - 1.0, -0.96, 0.96))
                if y_sign < 0:
                    phi_k = tau - phi_k
                pt_k, _, _ = crescent_point(s_k, phi_k, with_craters=True)
                nrm_k = crescent_normal(s_k, phi_k, y_sign)
                ring_pts.append(pt_k + nrm_k * 0.032)
            iacc.add_tube(ring_pts, [0.034 for _ in range(segs)], sides=6, closed=True, smooth=True, up_hint=Vector((0.0, y_sign, 0.0)))

        for s_st, u_st, sz_st in ((0.38, 0.34, 0.18), (0.58, 0.72, 0.17), (0.68, 0.35, 0.14)):
            phi_s = math.acos(clamp(2.0 * u_st - 1.0, -0.95, 0.95))
            if y_sign < 0:
                phi_s = tau - phi_s
            ps_pt, _, _ = crescent_point(s_st, phi_s, with_craters=True)
            nrm_s = crescent_normal(s_st, phi_s, y_sign)
            iacc.add_star(ps_pt + nrm_s * 0.045, outer_r=sz_st, inner_r=sz_st * 0.30, depth=0.048, points=4)

    # Hanging Star on a Thin Thread from the UPPER Horn!
    eyelet_pos = p_top + Vector((0.0, 0.0, -0.10))
    iacc.add_beveled_ring(eyelet_pos, r_in=0.055, r_out=0.108, half_thick=0.034, segs=16, smooth=True)

    thread_len = 2.15
    t_top = eyelet_pos + Vector((0.0, 0.0, -0.06))
    t_bot = t_top + Vector((0.0, 0.0, -thread_len))
    t_pts = [t_top.lerp(t_bot, k / 8.0) for k in range(9)]
    iacc.add_tube(t_pts, [0.034 for _ in range(9)], sides=8, smooth=True, up_hint=Vector((0.0, 1.0, 0.0)))

    for frac, br in ((0.24, 0.078), (0.50, 0.100), (0.74, 0.072)):
        iacc.add_sphere(t_top.lerp(t_bot, frac), br, br, br, u_seg=10, v_seg=6, smooth=True)

    h_star_c = t_bot + Vector((0.0, 0.0, -0.56))
    iacc.add_star(h_star_c, outer_r=0.72, inner_r=0.18, depth=0.20, points=4, outer_r_alt=0.58)
    iacc.add_star(h_star_c, outer_r=0.36, inner_r=0.12, depth=0.14, points=4, rot=Matrix.Rotation(pi * 0.25, 3, "Y"))
    iacc.add_beveled_ring(h_star_c, r_in=0.40, r_out=0.47, half_thick=0.038, segs=28, smooth=True)
    iacc.add_sphere(h_star_c + Vector((0.0, 0.0, -0.86)), 0.090, 0.090, 0.115, u_seg=10, v_seg=6, smooth=True)

    # Thin Tilted Orbit Ring Encircling the Crescent + Carrying Two Tiny Moons!
    orb_r = 4.02
    orb_rot = Matrix.Rotation(0.42, 3, "Y") @ Matrix.Rotation(1.10, 3, "X")
    iacc.add_beveled_ring(Vector((0.0, 0.0, 0.0)), r_in=orb_r - 0.070, r_out=orb_r + 0.070, half_thick=0.050, segs=72, rot=orb_rot, smooth=True)
    iacc.add_beveled_ring(Vector((0.0, 0.0, 0.0)), r_in=orb_r + 0.20, r_out=orb_r + 0.26, half_thick=0.028, segs=72, rot=orb_rot, smooth=True)

    ang_m1 = -0.52
    m1_pos = orb_rot @ Vector((orb_r * cos(ang_m1), 0.0, orb_r * sin(ang_m1)))
    iacc.add_sphere(m1_pos, 0.32, 0.32, 0.32, u_seg=16, v_seg=10, smooth=True)
    m1_ring_rot = Matrix.Rotation(-0.35, 3, "Y") @ Matrix.Rotation(1.18, 3, "X")
    iacc.add_beveled_ring(m1_pos, r_in=0.44, r_out=0.58, half_thick=0.034, segs=24, rot=m1_ring_rot, smooth=True)

    ang_m2 = 2.48
    m2_pos = orb_rot @ Vector((orb_r * cos(ang_m2), 0.0, orb_r * sin(ang_m2)))
    iacc.add_sphere(m2_pos, 0.24, 0.24, 0.24, u_seg=14, v_seg=8, smooth=True)
    iacc.add_star(m2_pos + Vector((0.0, 0.0, 0.36)), outer_r=0.17, inner_r=0.058, depth=0.048, points=4)

    for ang_t in (0.98, 4.12):
        tp = orb_rot @ Vector((orb_r * cos(ang_t), 0.0, orb_r * sin(ang_t)))
        iacc.add_star(tp, outer_r=0.15, inner_r=0.058, depth=0.058, points=4)

    inlay = iacc.build("SilverMothCrescentInlay", max_tris=9000)
    return skin, inlay


# ---------------------------------------------------------------------------
# Piece 5: Procedural High-Resolution Textures
# ---------------------------------------------------------------------------

def save_rgba_png(arr: np.ndarray, path: Path):
    h, w, c = arr.shape
    assert c == 4
    img = bpy.data.images.new(path.stem, width=w, height=h, alpha=True)
    img.colorspace_settings.name = "sRGB"
    img.pixels.foreach_set(np.clip(arr, 0.0, 1.0).astype(np.float32).ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def smooth_value_noise(h: int, w: int, grid_y: int, grid_x: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    g = rng.random((grid_y + 1, grid_x + 1), dtype=np.float32)
    ys = np.linspace(0, grid_y - 1e-5, h, dtype=np.float32)
    xs = np.linspace(0, grid_x - 1e-5, w, dtype=np.float32)
    yi = ys.astype(np.int32)
    xi = xs.astype(np.int32)
    fy = ys - yi
    fx = xs - xi
    fy = fy * fy * (3.0 - 2.0 * fy)
    fx = fx * fx * (3.0 - 2.0 * fx)
    c00 = g[yi[:, None], xi[None, :]]
    c10 = g[yi[:, None], xi[None, :] + 1]
    c01 = g[yi[:, None] + 1, xi[None, :]]
    c11 = g[yi[:, None] + 1, xi[None, :] + 1]
    top = c00 * (1.0 - fx[None, :]) + c10 * fx[None, :]
    bot = c01 * (1.0 - fx[None, :]) + c11 * fx[None, :]
    return top * (1.0 - fy[:, None]) + bot * fy[:, None]


def generate_wing_texture(path: Path):
    H = W = 1024
    u_lin = (np.arange(W, dtype=np.float32) + 0.5) / W
    v_lin = (np.arange(H, dtype=np.float32) + 0.5) / H
    U, V = np.meshgrid(u_lin, v_lin)

    n_med = smooth_value_noise(H, W, 24, 24, seed=101)
    n_fine = smooth_value_noise(H, W, 96, 96, seed=202)
    n_scale = 0.5 + 0.5 * np.sin((U * 200.0 + n_med * 3.5) * tau) * np.sin((V * 150.0 + n_fine * 2.5) * tau)
    rng = np.random.default_rng(303)
    stardust = np.clip((rng.random((H, W), dtype=np.float32) - 0.992) / 0.008, 0.0, 1.0) ** 1.5

    # --- LEFT HALF: FOREWING ---
    fxmin, fxmax, fzmin, fzmax = FORE_UV_BOUNDS
    f_mask = U < 0.50
    X_f = fxmin + ((U - 0.02) / 0.46) * (fxmax - fxmin)
    Z_f = fzmin + ((V - 0.02) / 0.96) * (fzmax - fzmin)

    r_f = np.sqrt(X_f * X_f + Z_f * Z_f) / 9.5
    ang_f = np.arctan2(Z_f, np.maximum(X_f, 0.05))

    grad_f = 0.48 * np.exp(-(r_f / 0.34) ** 1.8) + 0.22 + 0.34 * np.clip((r_f - 0.56) / 0.44, 0.0, 1.0) ** 1.5
    sec_vein_f = 0.11 * (0.5 + 0.5 * np.cos(ang_f * 28.0 + n_med * 1.4)) ** 5.0 * np.clip(r_f * 1.6, 0.0, 1.0)
    mist_f = 0.13 * n_med + 0.07 * n_fine + 0.05 * n_scale

    px, pz = forewing_xz(*FORE_EYE_UV)
    dx_p = X_f - px
    dz_p = Z_f - pz
    dp = np.sqrt(dx_p * dx_p + dz_p * dz_p)
    ct, st = cos(0.40), sin(0.40)
    rx_p = dx_p * ct - dz_p * st
    rz_p = dx_p * st + dz_p * ct
    d_ring = np.abs(np.sqrt((rx_p / 0.96) ** 2 + (rz_p / 0.42) ** 2) - 1.0)
    halo_f = 0.52 * np.exp(-(dp / 1.25) ** 2) + 0.40 * np.exp(-(d_ring / 0.22) ** 2)

    lum_f = grad_f + sec_vein_f + mist_f + halo_f + 0.44 * stardust

    # --- RIGHT HALF: HINDWING ---
    hxmin, hxmax, hzmin, hzmax = HIND_UV_BOUNDS
    X_h = hxmin + ((U - 0.52) / 0.46) * (hxmax - hxmin)
    Z_h = hzmin + ((V - 0.02) / 0.96) * (hzmax - hzmin)

    r_h = np.sqrt(X_h * X_h + Z_h * Z_h) / 6.0
    ang_h = np.arctan2(Z_h, np.maximum(X_h, 0.05))

    grad_h = 0.46 * np.exp(-(r_h / 0.36) ** 1.8) + 0.20 + 0.32 * np.clip((r_h - 0.56) / 0.44, 0.0, 1.0) ** 1.5
    sec_vein_h = 0.11 * (0.5 + 0.5 * np.cos(ang_h * 22.0 + n_med * 1.4)) ** 5.0 * np.clip(r_h * 1.6, 0.0, 1.0)
    mist_h = 0.13 * n_med + 0.07 * n_fine + 0.05 * n_scale

    ex, ez = hindwing_xz(*HIND_EYE_UV)
    dx_e = X_h - ex
    dz_e = Z_h - ez
    de = np.sqrt(dx_e * dx_e + dz_e * dz_e)
    ang_e = np.arctan2(dz_e, dx_e)
    corona_ring = 0.80 * np.exp(-((de - 0.60) / 0.30) ** 2)
    corona_rays = 0.30 * (0.5 + 0.5 * np.cos(ang_e * 20.0)) ** 3.0 * np.exp(-((de - 0.78) / 0.48) ** 2)
    dark_disc = 1.0 - 0.98 * np.exp(-((de / 0.43) ** 7.0))

    lum_h = (grad_h + sec_vein_h + mist_h + corona_ring + corona_rays + 0.44 * stardust) * dark_disc

    lum = np.clip(np.where(f_mask, lum_f, lum_h), 0.0, 1.0)
    r_ch = np.clip(lum * 0.96 + 0.04 * lum * lum, 0.0, 1.0)
    g_ch = np.clip(lum * 0.97 + 0.03 * lum * lum, 0.0, 1.0)
    b_ch = np.clip(lum * 1.00, 0.0, 1.0)
    save_rgba_png(np.stack([r_ch, g_ch, b_ch, np.ones_like(lum)], axis=-1), path)


def generate_crescent_texture(path: Path):
    H = W = 512
    u_lin = (np.arange(W, dtype=np.float32) + 0.5) / W
    v_lin = (np.arange(H, dtype=np.float32) + 0.5) / H
    U, V = np.meshgrid(u_lin, v_lin)

    term = 0.14 + 0.74 * (U ** 0.90)
    horn_glow = 0.14 * (1.0 - np.sin(pi * V) ** 0.7)

    n1 = smooth_value_noise(H, W, 10, 10, seed=404)
    n2 = smooth_value_noise(H, W, 28, 28, seed=505)
    n3 = smooth_value_noise(H, W, 72, 72, seed=606)
    maria = 0.18 * (n1 - 0.5) + 0.10 * (n2 - 0.5) + 0.04 * (n3 - 0.5)

    lum = term + horn_glow + maria

    all_craters = list(CRES_CRATERS) + [
        (0.54, 0.34, 0.18, 0.03),
        (0.41, 0.76, 0.16, 0.03),
        (0.66, 0.70, 0.15, 0.03),
        (0.28, 0.36, 0.14, 0.02),
        (0.80, 0.46, 0.14, 0.02),
        (0.16, 0.58, 0.12, 0.02),
    ]
    for cs, cu, crad, _ in all_craters:
        ds = (V - cs) * (2.0 * CRES_HALF_ARC * 2.75)
        du = (U - cu) * 1.62 * max(0.25, sin(pi * cs))
        q = np.sqrt(ds * ds + du * du) / crad
        basin = -0.20 * np.exp(-(q * q) * 2.0)
        rim = 0.16 * np.exp(-((q - 0.98) / 0.28) ** 2)
        lum = lum + basin + rim

    lum = np.clip(lum, 0.04, 1.0)
    r_ch = np.clip(lum * 0.99, 0.0, 1.0)
    g_ch = np.clip(lum * 0.98, 0.0, 1.0)
    b_ch = np.clip(lum * 0.96 + 0.04 * (1.0 - U) * lum, 0.0, 1.0)
    save_rgba_png(np.stack([r_ch, g_ch, b_ch, np.ones_like(lum)], axis=-1), path)


# ---------------------------------------------------------------------------
# Export & Metrics
# ---------------------------------------------------------------------------

def select_only(ob: bpy.types.Object):
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)


def world_bounds(objects: list[bpy.types.Object]) -> tuple[Vector, Vector]:
    pts = [ob.matrix_world @ Vector(c) for ob in objects for c in ob.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def set_only_visible_for_render(visible_objects: list[bpy.types.Object]):
    vis_set = set(visible_objects)
    for ob in bpy.data.objects:
        if ob.type == "MESH":
            ob.hide_render = ob not in vis_set
    bpy.context.view_layer.update()


def export_fbx(ob: bpy.types.Object, color: tuple[float, float, float]) -> dict:
    ob.data.materials.clear()
    mat = bpy.data.materials.new(ob.name + "_ExportMat")
    mat.diffuse_color = (*color, 1.0)
    ob.data.materials.append(mat)

    select_only(ob)
    data = ob.data
    data.calc_loop_triangles()
    tris = len(data.loop_triangles)
    assert all(len(f.vertices) <= 4 for f in data.polygons), f"{ob.name}: n-gon detected"
    assert len(data.uv_layers) == 1, f"{ob.name}: expected 1 UV layer"
    assert len(data.materials) == 1, f"{ob.name}: expected 1 material"
    assert ob.location.length == 0 and ob.rotation_euler.to_quaternion().angle == 0 and tuple(ob.scale) == (1, 1, 1), ob.name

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

    lo, hi = world_bounds([ob])
    ext = hi - lo
    ctr = (lo + hi) * 0.5
    print(
        f"EXPORT {ob.name:28s} | {tris:5d} tris | "
        f"Roblox XYZ ({ext.x:.3f}, {ext.z:.3f}, {ext.y:.3f}) | "
        f"center ({ctr.x:.3f}, {ctr.z:.3f}, {-ctr.y:.3f})"
    )
    return {
        "file": f"{ob.name}.fbx",
        "triangles": tris,
        "native_size_roblox_xyz": [round(ext.x, 4), round(ext.z, 4), round(ext.y, 4)],
        "native_size_blender_xyz": [round(ext.x, 4), round(ext.y, 4), round(ext.z, 4)],
        "bbox_center_roblox_xyz": [round(ctr.x, 4), round(ctr.z, 4), round(-ctr.y, 4)],
    }


# ---------------------------------------------------------------------------
# Clay Previews (1200 x 840)
# ---------------------------------------------------------------------------

def make_clay_mat(name: str, color: tuple[float, float, float], metallic: float = 0.0, roughness: float = 0.45):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1.0)
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return mat


def setup_clay_lighting(scene: bpy.types.Scene):
    for ob in list(bpy.data.objects):
        if ob.type == "LIGHT":
            bpy.data.objects.remove(ob, do_unlink=True)

    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 32
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.compositing_node_group = None

    world = scene.world
    if world is None:
        world = bpy.data.worlds.new("World")
        scene.world = world
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.015, 0.019, 0.046, 1.0)
    bg.inputs["Strength"].default_value = 0.85

    def add_sun(name, rot_deg, energy, col):
        ldata = bpy.data.lights.new(name, "SUN")
        ldata.energy = energy
        ldata.color = col
        ldata.angle = math.radians(10.0)
        lob = bpy.data.objects.new(name, ldata)
        scene.collection.objects.link(lob)
        lob.rotation_euler = tuple(math.radians(a) for a in rot_deg)
        return lob

    add_sun("Key", (52, 14, -32), 3.6, (1.0, 0.96, 0.90))
    add_sun("Fill", (26, -24, 130), 1.5, (0.72, 0.82, 1.0))
    add_sun("Rim", (-32, 12, 160), 2.2, (0.88, 0.92, 1.0))


def render_clay_preview(objects: list[bpy.types.Object], out_name: str, direction: tuple[float, float, float], pad: float = 1.22):
    scene = bpy.context.scene
    set_only_visible_for_render(objects)

    lo, hi = world_bounds(objects)
    center = (lo + hi) * 0.5
    ext = hi - lo

    cam = scene.camera
    if cam is None:
        cam_data = bpy.data.cameras.new("Cam")
        cam = bpy.data.objects.new("Cam", cam_data)
        scene.collection.objects.link(cam)
        scene.camera = cam

    d_vec = Vector(direction).normalized()
    cam.data.type = "ORTHO"
    cam.location = center + d_vec * max(ext.length * 2.6, 4.0)
    cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
    bpy.context.view_layer.update()

    inv = cam.matrix_world.inverted()
    corners = [inv @ Vector((x, y, z)) for x in (lo.x, hi.x) for y in (lo.y, hi.y) for z in (lo.z, hi.z)]
    span_x = max(c.x for c in corners) - min(c.x for c in corners)
    span_y = max(c.y for c in corners) - min(c.y for c in corners)
    aspect = 1200.0 / 840.0
    cam.data.ortho_scale = max(span_x, span_y * aspect) * pad

    scene.render.resolution_x = 1200
    scene.render.resolution_y = 840
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / f"{out_name}_preview.png")
    bpy.ops.render.render(write_still=True)


# ---------------------------------------------------------------------------
# Look Renders
# ---------------------------------------------------------------------------

def setup_look_world_and_bloom(scene: bpy.types.Scene):
    for ob in list(bpy.data.objects):
        if ob.type == "LIGHT":
            bpy.data.objects.remove(ob, do_unlink=True)

    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 48
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Punchy"

    # Rich storybook night-indigo (#0B0C22 perceived after AgX tone mapping!)
    bg = scene.world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.0068, 0.0080, 0.030, 1.0)
    bg.inputs["Strength"].default_value = 1.0

    def add_light(name, kind, loc, rot_deg, energy, col, size=4.0):
        ld = bpy.data.lights.new(name, kind)
        ld.energy = energy
        ld.color = col
        if kind == "AREA":
            ld.size = size
        lo = bpy.data.objects.new(name, ld)
        scene.collection.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = tuple(math.radians(a) for a in rot_deg)
        return lo

    add_light("MoonKeyBack", "SUN", (0, 0, 20), (42, 16, -28), 2.1, (0.76, 0.85, 1.0))
    add_light("MoonKeyFront", "SUN", (0, 0, 20), (45, -18, 152), 1.65, (0.72, 0.78, 1.0))
    add_light("WarmAura", "AREA", (0, -3.5, 4.5), (75, 0, 0), 65.0, (0.98, 0.86, 0.62), size=5.0)

    ng = bpy.data.node_groups.new("LookBloom", "CompositorNodeTree")
    scene.compositing_node_group = ng
    ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    rl = ng.nodes.new("CompositorNodeRLayers")
    gl = ng.nodes.new("CompositorNodeGlare")
    co = ng.nodes.new("NodeGroupOutput")
    gl.inputs["Type"].default_value = "Fog Glow"
    gl.inputs["Quality"].default_value = "High"
    gl.inputs["Threshold"].default_value = 1.25
    gl.inputs["Strength"].default_value = 0.50
    gl.inputs["Size"].default_value = 0.74
    ng.links.new(rl.outputs["Image"], gl.inputs["Image"])
    ng.links.new(gl.outputs["Image"], co.inputs["Image"])


def make_skin_glass_mat(
    name: str,
    tint: tuple[float, float, float],
    emit_tint: tuple[float, float, float],
    tex_path: Path | None = None,
    base_opacity: float = 0.34,
    emit_strength: float = 1.35,
):
    mat = bpy.data.materials.new(name)
    mat.surface_render_method = "BLENDED"
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    transp.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*tint, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.14
    bsdf.inputs["Specular IOR Level"].default_value = 0.85

    fresnel = nt.nodes.new("ShaderNodeLayerWeight")
    fresnel.inputs["Blend"].default_value = 0.35

    add_op = nt.nodes.new("ShaderNodeMath")
    add_op.operation = "ADD"
    add_op.inputs[0].default_value = base_opacity
    mul_fr = nt.nodes.new("ShaderNodeMath")
    mul_fr.operation = "MULTIPLY"
    mul_fr.inputs[1].default_value = 0.35
    nt.links.new(fresnel.outputs["Facing"], mul_fr.inputs[0])
    nt.links.new(mul_fr.outputs[0], add_op.inputs[1])

    clamp_op = nt.nodes.new("ShaderNodeClamp")
    clamp_op.inputs["Min"].default_value = 0.14
    clamp_op.inputs["Max"].default_value = 0.74
    nt.links.new(add_op.outputs[0], clamp_op.inputs["Value"])

    if tex_path is not None and tex_path.exists():
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(str(tex_path), check_existing=True)
        mix_col = nt.nodes.new("ShaderNodeMix")
        mix_col.data_type = "RGBA"
        mix_col.blend_type = "MULTIPLY"
        mix_col.inputs["Factor"].default_value = 1.0
        mix_col.inputs["B"].default_value = (*emit_tint, 1.0)
        nt.links.new(tex.outputs["Color"], mix_col.inputs["A"])
        nt.links.new(mix_col.outputs["Result"], bsdf.inputs["Emission Color"])
        bsdf.inputs["Emission Strength"].default_value = emit_strength

        mul_op = nt.nodes.new("ShaderNodeMath")
        mul_op.operation = "MULTIPLY"
        add_min = nt.nodes.new("ShaderNodeMath")
        add_min.operation = "ADD"
        add_min.inputs[1].default_value = 0.25
        nt.links.new(tex.outputs["Color"], add_min.inputs[0])
        nt.links.new(clamp_op.outputs["Result"], mul_op.inputs[0])
        nt.links.new(add_min.outputs[0], mul_op.inputs[1])
        clamp2 = nt.nodes.new("ShaderNodeClamp")
        clamp2.inputs["Min"].default_value = 0.10
        clamp2.inputs["Max"].default_value = 0.68
        nt.links.new(mul_op.outputs[0], clamp2.inputs["Value"])
        op_out = clamp2.outputs["Result"]
    else:
        bsdf.inputs["Emission Color"].default_value = (*emit_tint, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit_strength * 0.75
        op_out = clamp_op.outputs["Result"]

    mix_sh = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(op_out, mix_sh.inputs["Fac"])
    nt.links.new(transp.outputs["BSDF"], mix_sh.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix_sh.inputs[2])
    nt.links.new(mix_sh.outputs["Shader"], out.inputs["Surface"])
    return mat


def make_emissive_inlay_mat(
    name: str,
    base_color: tuple[float, float, float],
    emit_color: tuple[float, float, float],
    strength: float = 2.4,
    metallic: float = 0.45,
):
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = 0.28
    bsdf.inputs["Emission Color"].default_value = (*emit_color, 1.0)
    bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def build_scale_figure(name: str = "ScaleFigure") -> bpy.types.Object:
    acc = MeshAcc()

    def add_box(cx, cy, cz, hx, hy, hz):
        b = len(acc.verts)
        for dx in (-hx, hx):
            for dy in (-hy, hy):
                for dz in (-hz, hz):
                    acc.verts.append((cx + dx, cy + dy, cz + dz))
        for f in ((0, 2, 6, 4), (1, 5, 7, 3), (0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6)):
            acc.add_face(tuple(b + i for i in f), is_smooth=False)

    add_box(-0.36, 0.0, 1.0, 0.30, 0.34, 1.0)
    add_box( 0.36, 0.0, 1.0, 0.30, 0.34, 1.0)
    add_box(0.0, 0.0, 2.925, 0.72, 0.42, 0.925)
    add_box(-1.05, 0.0, 2.92, 0.26, 0.30, 0.87)
    add_box( 1.05, 0.0, 2.92, 0.26, 0.30, 0.87)
    acc.add_sphere(Vector((0.0, 0.0, 4.46)), rx=0.52, ry=0.52, rz=0.54, u_seg=18, v_seg=12, smooth=True)
    add_box(0.0, 0.50, 4.48, 0.22, 0.06, 0.08)

    fig = acc.build(name, max_tris=2500)
    fig.data.materials.append(make_clay_mat("FigureGrey", (0.40, 0.42, 0.48), metallic=0.0, roughness=0.60))
    return fig


def clone_obj(src: bpy.types.Object, mat: bpy.types.Material, loc=(0, 0, 0), rot=(0, 0, 0), parent=None) -> bpy.types.Object:
    ob = src.copy()
    ob.data = src.data.copy()
    ob.data.materials.clear()
    ob.data.materials.append(mat)
    bpy.context.collection.objects.link(ob)
    ob.location = loc
    ob.rotation_euler = rot
    if parent is not None:
        ob.parent = parent
    return ob


# Lowered HIND_ROOT slightly (Z=2.66) so forewing trailing rim NEVER crosses over the hindwing's dark eclipse core!
FORE_ROOT = (1.00, -0.62, 3.64)
HIND_ROOT = (1.00, -0.78, 2.66)
LANTERN_WING_ROOT = (0.12, 0.06, 0.04)


def spawn_wings_rig(
    meshes: dict[str, bpy.types.Object],
    mats: dict[str, bpy.types.Material],
    offset_x: float = 0.0,
    yaw_fore: float = -0.26,
    yaw_hind: float = -0.34,
    tail_yaw: float = -0.16,
    tail_pitch: float = 0.04,
) -> list[bpy.types.Object]:
    created = []
    fig = build_scale_figure(f"Fig_{offset_x:.1f}")
    fig.location = (offset_x, 0.0, 0.0)
    created.append(fig)

    for side in (1.0, -1.0):
        rz_f = yaw_fore if side > 0 else (pi - yaw_fore)
        rz_h = yaw_hind if side > 0 else (pi - yaw_hind)

        f_pivot = bpy.data.objects.new("FPiv", None)
        bpy.context.collection.objects.link(f_pivot)
        f_pivot.location = (offset_x + side * FORE_ROOT[0], FORE_ROOT[1], FORE_ROOT[2])
        f_pivot.rotation_euler = (0.0, 0.0, rz_f)
        created.append(f_pivot)

        created.append(clone_obj(meshes["SilverMothForewing"], mats["fore_skin"], parent=f_pivot))
        created.append(clone_obj(meshes["SilverMothForewingInlay"], mats["gold_inlay"], parent=f_pivot))

        h_pivot = bpy.data.objects.new("HPiv", None)
        bpy.context.collection.objects.link(h_pivot)
        h_pivot.location = (offset_x + side * HIND_ROOT[0], HIND_ROOT[1], HIND_ROOT[2])
        h_pivot.rotation_euler = (0.0, 0.0, rz_h)
        created.append(h_pivot)

        created.append(clone_obj(meshes["SilverMothHindwing"], mats["hind_skin"], parent=h_pivot))
        created.append(clone_obj(meshes["SilverMothHindwingInlay"], mats["gold_inlay"], parent=h_pivot))

        t_pivot = bpy.data.objects.new("TPiv", None)
        bpy.context.collection.objects.link(t_pivot)
        t_pivot.parent = h_pivot
        t_pivot.location = HIND_TAIL_SOCKET
        t_pivot.rotation_euler = (0.0, tail_pitch, tail_yaw if side > 0 else -tail_yaw)
        created.append(t_pivot)

        created.append(clone_obj(meshes["SilverMothTailRibbon"], mats["tail_skin"], parent=t_pivot))
        created.append(clone_obj(meshes["SilverMothTailRibbonInlay"], mats["ivory_inlay"], parent=t_pivot))

    return created


def spawn_lantern_moth(
    meshes: dict[str, bpy.types.Object],
    mats: dict[str, bpy.types.Material],
    loc: tuple[float, float, float],
    yaw: float = 0.0,
    pitch: float = 0.0,
    flap_deg: float = 28.0,
) -> list[bpy.types.Object]:
    created = []
    root = bpy.data.objects.new("LMRoot", None)
    bpy.context.collection.objects.link(root)
    root.location = loc
    root.rotation_euler = (pitch, 0.0, yaw)
    created.append(root)

    created.append(clone_obj(meshes["SilverMothLanternBody"], mats["lantern_body"], parent=root))

    flap = math.radians(flap_deg)
    for side in (1.0, -1.0):
        ry = -flap if side > 0 else (pi + flap)
        wp = bpy.data.objects.new("LWPiv", None)
        bpy.context.collection.objects.link(wp)
        wp.parent = root
        wp.location = (side * LANTERN_WING_ROOT[0], LANTERN_WING_ROOT[1], LANTERN_WING_ROOT[2])
        wp.rotation_euler = (0.0, ry, 0.0)
        created.append(wp)
        created.append(clone_obj(meshes["SilverMothLanternWing"], mats["lantern_skin"], parent=wp))
        created.append(clone_obj(meshes["SilverMothLanternWingInlay"], mats["gold_inlay"], parent=wp))

    return created


def render_look_shot(
    scene: bpy.types.Scene,
    visible: list[bpy.types.Object],
    filename: str,
    cam_loc: tuple[float, float, float],
    target: tuple[float, float, float],
    lens: float = 36.0,
    res: tuple[int, int] = (1280, 860),
):
    set_only_visible_for_render(visible)

    cam = scene.camera
    cam.data.type = "PERSP"
    cam.data.lens = lens
    cam.data.clip_end = 500.0
    cam.location = Vector(cam_loc)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()

    scene.render.resolution_x, scene.render.resolution_y = res
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(OUT / filename)
    bpy.ops.render.render(write_still=True)


def render_all_looks(meshes: dict[str, bpy.types.Object]):
    scene = bpy.context.scene
    setup_look_world_and_bloom(scene)

    mats = {
        "fore_skin": make_skin_glass_mat(
            "LookForeGlass",
            tint=(0.34, 0.54, 0.98),
            emit_tint=(0.58, 0.76, 1.00),
            tex_path=OUT / "SilverMothWingMap.png",
            base_opacity=0.33,
            emit_strength=1.35,
        ),
        "hind_skin": make_skin_glass_mat(
            "LookHindGlass",
            tint=(0.48, 0.44, 0.96),
            emit_tint=(0.74, 0.66, 1.00),
            tex_path=OUT / "SilverMothWingMap.png",
            base_opacity=0.33,
            emit_strength=1.35,
        ),
        "tail_skin": make_skin_glass_mat(
            "LookTailGlass",
            tint=(0.54, 0.50, 0.98),
            emit_tint=(0.78, 0.72, 1.00),
            tex_path=None,
            base_opacity=0.34,
            emit_strength=1.18,
        ),
        "crescent_skin": make_skin_glass_mat(
            "LookCrescentGlass",
            tint=(0.52, 0.66, 1.00),
            emit_tint=(0.80, 0.88, 1.00),
            tex_path=OUT / "SilverMothCrescentMap.png",
            base_opacity=0.38,
            emit_strength=1.45,
        ),
        "lantern_skin": make_skin_glass_mat(
            "LookLanternWingGlass",
            tint=(0.52, 0.66, 1.00),
            emit_tint=(0.74, 0.84, 1.00),
            tex_path=None,
            base_opacity=0.34,
            emit_strength=1.25,
        ),
        "gold_inlay": make_emissive_inlay_mat("LookGoldInlay", (0.98, 0.78, 0.34), (1.00, 0.80, 0.36), strength=2.25, metallic=0.55),
        "ivory_inlay": make_emissive_inlay_mat("LookIvoryInlay", (1.00, 0.95, 0.80), (1.00, 0.94, 0.76), strength=2.45, metallic=0.30),
        # Warm luminous golden lantern glow so orbiting lantern moths sparkle distinctly against the cool blue wings!
        "lantern_body": make_emissive_inlay_mat("LookLanternBody", (1.00, 0.74, 0.22), (1.00, 0.72, 0.20), strength=2.45, metallic=0.42),
    }

    def cleanup(objs):
        for o in objs:
            bpy.data.objects.remove(o, do_unlink=True)

    # 1. SilverMothLookBack_preview.png (20 studs behind & slightly above, full 18-stud wingspan!)
    rig = spawn_wings_rig(meshes, mats, offset_x=0.0, yaw_fore=-0.26, yaw_hind=-0.34, tail_yaw=-0.16, tail_pitch=0.02)
    render_look_shot(scene, rig, "SilverMothLookBack_preview.png", cam_loc=(0.0, -20.0, 7.4), target=(0.0, -0.8, 3.8), lens=28.0)

    # 2. SilverMothLookFront_preview.png (25 studs in front)
    render_look_shot(scene, rig, "SilverMothLookFront_preview.png", cam_loc=(0.0, 25.0, 5.4), target=(0.0, -0.5, 3.8), lens=36.0)

    # 3. SilverMothLookSide_preview.png (from side, generously framed from wingtip to tail star!)
    render_look_shot(scene, rig, "SilverMothLookSide_preview.png", cam_loc=(23.5, -2.5, 4.8), target=(0.0, -1.8, 3.4), lens=35.0)
    cleanup(rig)

    # 4. SilverMothLookFlap_preview.png (widely separated: folded 25 deg forward vs spread wide with trailing tails!)
    rig_fold = spawn_wings_rig(
        meshes, mats, offset_x=-10.2,
        yaw_fore=math.radians(25.0), yaw_hind=math.radians(18.0),
        tail_yaw=math.radians(-16.0), tail_pitch=0.06,
    )
    rig_wide = spawn_wings_rig(
        meshes, mats, offset_x=10.2,
        yaw_fore=math.radians(-30.0), yaw_hind=math.radians(-38.0),
        tail_yaw=math.radians(-26.0), tail_pitch=-0.05,
    )
    render_look_shot(
        scene, rig_fold + rig_wide, "SilverMothLookFlap_preview.png",
        cam_loc=(0.0, -42.5, 13.0), target=(0.0, -1.0, 3.8), lens=32.0, res=(1440, 820),
    )
    cleanup(rig_fold + rig_wide)

    # 5. SilverMothLookLantern_preview.png (close on one lantern moth: wings UP and wings DOWN, both fully framed!)
    # Use gentler body emission for close-up so every sculpted ruff petal, eye, rib & inner star reads with 3D depth!
    mats_close = dict(mats)
    mats_close["lantern_body"] = make_emissive_inlay_mat("LookLanternBodyClose", (1.00, 0.74, 0.24), (1.00, 0.72, 0.22), strength=1.70, metallic=0.46)
    lm_up = spawn_lantern_moth(meshes, mats_close, loc=(-0.95, 0.0, 0.0), yaw=math.radians(-32), pitch=math.radians(14), flap_deg=34.0)
    lm_dn = spawn_lantern_moth(meshes, mats_close, loc=( 0.95, 0.0, 0.0), yaw=math.radians( 28), pitch=math.radians(14), flap_deg=-26.0)
    render_look_shot(
        scene, lm_up + lm_dn, "SilverMothLookLantern_preview.png",
        cam_loc=(0.0, -4.15, 1.85), target=(0.0, -0.04, 0.02), lens=44.0, res=(1280, 820),
    )
    cleanup(lm_up + lm_dn)

    # 6. SilverMothLookScene_preview.png (figure + wings + crescent 17 up & 8 behind + 6 lantern moths on r=6 at shoulder height!)
    scene_objs = spawn_wings_rig(meshes, mats, offset_x=0.0, yaw_fore=-0.26, yaw_hind=-0.34, tail_yaw=-0.18, tail_pitch=0.02)
    c_piv = bpy.data.objects.new("CresPiv", None)
    bpy.context.collection.objects.link(c_piv)
    c_piv.location = (0.0, -8.0, 17.0)
    scene_objs.append(c_piv)
    scene_objs.append(clone_obj(meshes["SilverMothCrescent"], mats["crescent_skin"], parent=c_piv))
    scene_objs.append(clone_obj(meshes["SilverMothCrescentInlay"], mats["ivory_inlay"], parent=c_piv))

    # 6 lantern moths on exact r=6 circle at shoulder height (~3.9), spaced cleanly so all 6 sparkle around the aura!
    for i in range(6):
        ang = i * tau / 6.0 + 0.42
        mx = 6.0 * cos(ang)
        my = 6.0 * sin(ang)
        mz = 3.9 + 0.35 * sin(i * 2.0)
        flap = 34.0 if i % 2 == 0 else -24.0
        scene_objs.extend(spawn_lantern_moth(meshes, mats, loc=(mx, my, mz), yaw=ang, pitch=0.14, flap_deg=flap))

    # Elevated 3/4 back hero view so ALL 6 orbiting lantern moths separate cleanly around the figure & wings!
    render_look_shot(
        scene, scene_objs, "SilverMothLookScene_preview.png",
        cam_loc=(8.2, -35.0, 17.8), target=(0.0, -2.0, 9.6), lens=31.0, res=(1280, 1080),
    )
    cleanup(scene_objs)


# ---------------------------------------------------------------------------
# Main Pipeline
# ---------------------------------------------------------------------------

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)

    generate_wing_texture(OUT / "SilverMothWingMap.png")
    generate_crescent_texture(OUT / "SilverMothCrescentMap.png")
    print("TEXTURES generated: SilverMothWingMap.png (1024x1024), SilverMothCrescentMap.png (512x512)")

    fore_skin, fore_inlay = build_forewing()
    hind_skin, hind_inlay = build_hindwing()
    tail_skin, tail_inlay = build_tail_ribbon()
    lantern_body, lantern_wing, lantern_inlay = build_lantern_moth()
    cres_skin, cres_inlay = build_crescent()

    meshes = {
        "SilverMothForewing": fore_skin,
        "SilverMothForewingInlay": fore_inlay,
        "SilverMothHindwing": hind_skin,
        "SilverMothHindwingInlay": hind_inlay,
        "SilverMothTailRibbon": tail_skin,
        "SilverMothTailRibbonInlay": tail_inlay,
        "SilverMothLanternBody": lantern_body,
        "SilverMothLanternWing": lantern_wing,
        "SilverMothLanternWingInlay": lantern_inlay,
        "SilverMothCrescent": cres_skin,
        "SilverMothCrescentInlay": cres_inlay,
    }

    skin_tint = (0.42, 0.48, 0.66)
    gold_tint = (0.94, 0.76, 0.28)
    metrics_meshes = {}
    for key, ob in meshes.items():
        is_inlay = key.endswith("Inlay") or key.endswith("Body")
        metrics_meshes[key] = export_fbx(ob, gold_tint if is_inlay else skin_tint)

    metrics = {
        "aura": "Phalène d'Argent (Silver Moth)",
        "coordinate_mapping": "Blender (X, Y, Z) -> Roblox (X, Z, -Y); 1 Blender unit = 1 stud",
        "textures": {
            "SilverMothWingMap.png": {
                "size": [1024, 1024],
                "layout": "Left half (U 0.02..0.48, V 0.02..0.98) = SilverMothForewing planar XZ; Right half (U 0.52..0.98, V 0.02..0.98) = SilverMothHindwing planar XZ",
            },
            "SilverMothCrescentMap.png": {
                "size": [512, 512],
                "layout": "U 0..1 = inner terminator to outer sunlit limb; V 0..1 = bottom horn to top horn",
            },
        },
        "meshes": {
            "SilverMothForewing": {
                **metrics_meshes["SilverMothForewing"],
                "role": "skin",
                "orientation_roblox": {"length_axis": "+X (right wing)", "up_axis": "+Y", "thickness_axis": "+/-Z (symmetric)"},
                "origin": "wing root shoulder joint (0, 0, 0)",
                "mirror_for_left_roblox": "Rotate 180 deg around Roblox Y axis (RotY(pi)); relief is symmetric on both faces",
            },
            "SilverMothForewingInlay": {
                **metrics_meshes["SilverMothForewingInlay"],
                "role": "inlay",
                "orientation_roblox": {"length_axis": "+X (right wing)", "up_axis": "+Y", "thickness_axis": "+/-Z"},
                "origin": "same as SilverMothForewing (0, 0, 0)",
                "mirror_for_left_roblox": "same transform as SilverMothForewing",
            },
            "SilverMothHindwing": {
                **metrics_meshes["SilverMothHindwing"],
                "role": "skin",
                "orientation_roblox": {"length_axis": "+X (right wing)", "up_axis": "+Y", "thickness_axis": "+/-Z (symmetric)"},
                "origin": "hindwing root joint (0, 0, 0)",
                "mirror_for_left_roblox": "Rotate 180 deg around Roblox Y axis (RotY(pi))",
            },
            "SilverMothHindwingInlay": {
                **metrics_meshes["SilverMothHindwingInlay"],
                "role": "inlay",
                "orientation_roblox": {"length_axis": "+X (right wing)", "up_axis": "+Y", "thickness_axis": "+/-Z"},
                "origin": "same as SilverMothHindwing (0, 0, 0)",
                "mirror_for_left_roblox": "same transform as SilverMothHindwing",
            },
            "SilverMothTailRibbon": {
                **metrics_meshes["SilverMothTailRibbon"],
                "role": "skin",
                "orientation_roblox": {"length_axis": "+X and -Y (sweeps outward and gently down)", "up_axis": "+Y", "thickness_axis": "+/-Z"},
                "origin": "tail socket exit on hindwing (0, 0, 0)",
                "mirror_for_left_roblox": "child of left hindwing (inherits RotY(pi))",
            },
            "SilverMothTailRibbonInlay": {
                **metrics_meshes["SilverMothTailRibbonInlay"],
                "role": "inlay",
                "orientation_roblox": {"length_axis": "+X and -Y", "up_axis": "+Y", "thickness_axis": "+/-Z"},
                "origin": "same as SilverMothTailRibbon (0, 0, 0)",
                "mirror_for_left_roblox": "same transform as SilverMothTailRibbon",
            },
            "SilverMothLanternBody": {
                **metrics_meshes["SilverMothLanternBody"],
                "role": "emissive_body",
                "orientation_roblox": {"length_axis": "-Z (forward flight)", "up_axis": "+Y", "width_axis": "+/-X"},
                "origin": "thorax center (0, 0, 0)",
            },
            "SilverMothLanternWing": {
                **metrics_meshes["SilverMothLanternWing"],
                "role": "skin",
                "orientation_roblox": {"length_axis": "+X (right span)", "forward_axis": "-Z (forewing leading edge)", "up_axis": "+/-Y (symmetric)"},
                "origin": "wing root hinge on thorax (0, 0, 0)",
                "mirror_for_left_roblox": "Rotate 180 deg around Roblox Z axis (RotZ(pi)); relief is symmetric on both faces",
            },
            "SilverMothLanternWingInlay": {
                **metrics_meshes["SilverMothLanternWingInlay"],
                "role": "inlay",
                "orientation_roblox": {"length_axis": "+X (right span)", "forward_axis": "-Z", "up_axis": "+/-Y"},
                "origin": "same as SilverMothLanternWing (0, 0, 0)",
                "mirror_for_left_roblox": "same transform as SilverMothLanternWing",
            },
            "SilverMothCrescent": {
                **metrics_meshes["SilverMothCrescent"],
                "role": "skin",
                "orientation_roblox": {"height_axis": "+Y (7 studs tall)", "width_axis": "X (crescent belly on -X, horns opening +X)", "depth_axis": "+/-Z"},
                "origin": "crescent orbital center (0, 0, 0)",
            },
            "SilverMothCrescentInlay": {
                **metrics_meshes["SilverMothCrescentInlay"],
                "role": "inlay",
                "orientation_roblox": {"height_axis": "+Y", "width_axis": "X", "depth_axis": "+/-Z"},
                "origin": "same as SilverMothCrescent (0, 0, 0)",
            },
        },
        "joints_roblox_space": {
            "forewing_right": {
                "parent": "Character (feet at Y=0, facing -Z, back at +Z)",
                "position": [FORE_ROOT[0], FORE_ROOT[2], -FORE_ROOT[1]],
                "flap_axis": "Y (yaw sweep forward/back)",
                "rest_angle_deg": -15.0,
                "angle_range_deg": [-35.0, 25.0],
                "note": "Left forewing at X=-1.00 with base RotY(180 deg) and mirrored yaw sign",
            },
            "hindwing_right": {
                "parent": "Character",
                "position": [HIND_ROOT[0], HIND_ROOT[2], -HIND_ROOT[1]],
                "flap_axis": "Y (lags forewing by ~15-20 deg phase)",
                "rest_angle_deg": -20.0,
                "angle_range_deg": [-42.0, 18.0],
                "note": "Left hindwing at X=-1.00 with base RotY(180 deg) and mirrored yaw sign",
            },
            "tail_ribbon_right": {
                "parent": "SilverMothHindwing (local space)",
                "position": [HIND_TAIL_SOCKET[0], HIND_TAIL_SOCKET[2], -HIND_TAIL_SOCKET[1]],
                "sway_axes": {"primary_trail_yaw_Y_deg": [-30.0, 20.0], "gentle_wave_Z_deg": [-12.0, 12.0]},
            },
            "lantern_wing_right": {
                "parent": "SilverMothLanternBody (local space)",
                "position": [LANTERN_WING_ROOT[0], LANTERN_WING_ROOT[2], -LANTERN_WING_ROOT[1]],
                "flap_axis": "Z (roll flap up/down around flight axis)",
                "angle_range_deg": [-32.0, 42.0],
                "note": "Left lantern wing at X=-0.12 with base RotZ(180 deg) and mirrored flap sign",
            },
            "crescent_moon": {
                "parent": "Character",
                "position": [0.0, 17.0, 8.0],
                "motion": "Slow gentle bob (+/-0.5 stud Y) and subtle sway/rotation around Y (+/-12 deg)",
            },
            "lantern_moth_orbit": {
                "parent": "Character",
                "count": 6,
                "radius_studs": 6.0,
                "height_y_studs": 3.9,
                "facing": "Tangent to orbit circle (-Z forward)",
            },
        },
    }
    (OUT / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
    print("WROTE metrics.json")

    setup_clay_lighting(bpy.context.scene)
    clay_skin = make_clay_mat("ClaySkin", (0.38, 0.44, 0.60), metallic=0.05, roughness=0.42)
    clay_gold = make_clay_mat("ClayGold", (0.98, 0.78, 0.26), metallic=0.72, roughness=0.25)

    for key, ob in meshes.items():
        ob.data.materials.clear()
        is_gold = key.endswith("Inlay") or key.endswith("Body")
        ob.data.materials.append(clay_gold if is_gold else clay_skin)

    clay_jobs = [
        ([fore_skin, fore_inlay], "SilverMothForewing", (0.18, -1.0, 0.24)),
        ([fore_inlay], "SilverMothForewingInlay", (0.18, -1.0, 0.24)),
        ([hind_skin, hind_inlay], "SilverMothHindwing", (0.18, -1.0, 0.22)),
        ([hind_inlay], "SilverMothHindwingInlay", (0.18, -1.0, 0.22)),
        ([tail_skin, tail_inlay], "SilverMothTailRibbon", (0.22, -1.0, 0.35)),
        ([tail_inlay], "SilverMothTailRibbonInlay", (0.22, -1.0, 0.35)),
        ([lantern_body], "SilverMothLanternBody", (0.85, 0.55, 0.42)),
        ([lantern_wing, lantern_inlay], "SilverMothLanternWing", (0.15, -0.35, 1.0)),
        ([lantern_inlay], "SilverMothLanternWingInlay", (0.15, -0.35, 1.0)),
        ([cres_skin, cres_inlay], "SilverMothCrescent", (0.22, -1.0, 0.14)),
        ([cres_inlay], "SilverMothCrescentInlay", (0.22, -1.0, 0.14)),
    ]
    for obs, name, d in clay_jobs:
        render_clay_preview(obs, name, d)
        print(f"CLAY {name}_preview.png")

    render_all_looks(meshes)
    print("ALL LOOK RENDERS COMPLETE!")


if __name__ == "__main__":
    main()
