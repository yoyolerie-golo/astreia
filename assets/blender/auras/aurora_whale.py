"""Baleine des Aurores: one watertight humpback bound to a skeleton (no visible cut, so it can be glass).

Run with:
    flatpak run org.blender.Blender -b --factory-startup --python-exit-code 1 --python assets/blender/auras/aurora_whale.py

Writes AuroraWhaleRig.fbx, AuroraWhaleRigInlay.fbx (mesh + armature), the metrics, the Luau tables of the bones
and of the constellation, and the previews into assets/models/auras/.

Blender (X, Y, Z) -> game (X, Z, -Y). +Y nose (0.5), -Y flukes (-0.5), +Z back. Body length 1 unit.
"""

import json
from bisect import bisect_right
from math import cos, pi, radians, sin, sqrt
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

HERE = Path(__file__).resolve().parents[2] / "models" / "auras"
RING = 32
NAME = "AuroraWhaleRig"
SWEEP, DROOP = 38, 22


def curve(keys):
    """Monotone cubic through the keys: no overshoot between two measurements."""
    xs = [k[0] for k in keys]
    ys = [k[1] for k in keys]
    n = len(xs)
    h = [xs[i + 1] - xs[i] for i in range(n - 1)]
    d = [(ys[i + 1] - ys[i]) / h[i] for i in range(n - 1)]
    m = [d[0]] + [0.0] * (n - 2) + [d[-1]]
    for i in range(1, n - 1):
        if d[i - 1] * d[i] > 0:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        x = min(max(x, xs[0]), xs[-1])
        i = min(bisect_right(xs, x) - 1, n - 2)
        t = (x - xs[i]) / h[i]
        return ((2 * t**3 - 3 * t**2 + 1) * ys[i] + (t**3 - 2 * t**2 + t) * h[i] * m[i]
                + (-2 * t**3 + 3 * t**2) * ys[i + 1] + (t**3 - t**2) * h[i] * m[i + 1])

    return f


# s runs from the snout (0) to the notch of the flukes (1). Heights are Blender Z, widths are half widths.
TOP = curve([(0, .012), (.03, .030), (.08, .046), (.15, .060), (.20, .080), (.24, .080), (.30, .090), (.38, .095),
             (.46, .094), (.55, .088), (.63, .083), (.72, .073), (.80, .063), (.88, .051), (.94, .037), (.98, .020), (1, .010)])
BOT = curve([(0, -.022), (.03, -.052), (.08, -.088), (.15, -.114), (.22, -.128), (.30, -.130), (.38, -.122),
             (.46, -.106), (.55, -.086), (.63, -.068), (.72, -.057), (.80, -.049), (.88, -.041), (.94, -.030), (.98, -.016), (1, -.008)])
WID = curve([(0, .030), (.03, .056), (.08, .080), (.15, .096), (.22, .104), (.30, .106), (.38, .104), (.46, .095),
             (.55, .080), (.63, .062), (.72, .044), (.80, .030), (.88, .020), (.94, .014), (.98, .013), (1, .014)])
MOUTH = curve([(0, 0), (.04, .006), (.10, .010), (.16, .008), (.20, -.002), (.235, -.026), (.30, -.030)])
WIDEST = curve([(0, .42), (.25, .42), (.45, .5), (1, .5)])  # where the section is widest, bottom to top
N_TOP = curve([(0, 2.8), (.2, 2.6), (.35, 2.2), (.6, 2.0), (.8, 1.75), (1, 1.7)])  # 2 round, more boxy, less keeled
N_BOT = curve([(0, 2.6), (.3, 2.4), (.5, 2.1), (.8, 1.75), (1, 1.75)])

NECK, HINGE, LOIN, PEDUNCLE, STOCK, FLUKE = .27, .24, .46, .62, .79, .955


def smooth(t):
    t = min(max(t, 0), 1)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def body(s):
    top, bot = TOP(s), BOT(s)
    zw = bot + (top - bot) * WIDEST(s)
    return {"w": WID(s), "zw": zw, "ht": top - zw, "hb": zw - bot, "nt": N_TOP(s), "nb": N_BOT(s)}


def head(s):
    """The rostrum: flat underneath along the mouth, then the whole section behind the mouth corner."""
    b = body(s)
    q = smooth((s - .225) / .043)
    zw = lerp(MOUTH(s), b["zw"], q)
    return {"w": lerp(.84 * b["w"], b["w"], q), "zw": zw, "ht": TOP(s) - zw, "hb": lerp(.006, b["zw"] - BOT(s), q),
            "nt": b["nt"], "nb": lerp(2, b["nb"], q)}


def jaw(s):
    """The lower jaw and throat pouch: wider than the rostrum, with a low lid that closes on it."""
    zw = MOUTH(s) - .004
    return {"w": WID(s), "zw": zw, "ht": .008, "hb": zw - BOT(s), "nt": 2, "nb": N_BOT(s)}


def point(section, s, theta, scale=1.0):
    """theta 0 is the back, pi the belly, pi/2 the right flank (+X)."""
    p = section(s)
    sn, cs = sin(theta), cos(theta)
    n = p["nt"] if cs >= 0 else p["nb"]
    x = p["w"] * (1 if sn >= 0 else -1) * abs(sn) ** (2 / n)
    z = (p["ht"] if cs >= 0 else -p["hb"]) * abs(cs) ** (2 / n)
    centre = p["zw"] + (p["ht"] - p["hb"]) / 2
    return Vector((x * scale, .5 - s, centre + (p["zw"] + z - centre) * scale))


def centre(section, s):
    p = section(s)
    return Vector((0, .5 - s, p["zw"] + (p["ht"] - p["hb"]) / 2))


def frame(section, s, theta):
    """Surface point and outward normal."""
    p = point(section, s, theta)
    ds = point(section, s + 1e-3, theta) - point(section, s - 1e-3, theta)
    dt = point(section, s, theta + 1e-3) - point(section, s, theta - 1e-3)
    n = ds.cross(dt).normalized()
    if n.dot(p - centre(section, s)) < 0:
        n = -n
    return p, n


def cap(t):
    """Scale of a piece past its joint: just inside the neighbour, closing as a rounded end."""
    return .975 * (1 - t**2.5) ** .4


class Geo:
    def __init__(self):
        self.bm = bmesh.new()

    def loft(self, rings, apex0=None, apex1=None, close=True):
        rows = [[self.bm.verts.new(p) for p in ring] for ring in rings]
        for a, b in zip(rows, rows[1:]):
            n = len(a)
            for j in range(n):
                self.bm.faces.new((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]))
        if close:
            for row, apex in ((rows[0], apex0), (rows[-1], apex1)):
                tip = self.bm.verts.new(apex if apex else sum((v.co for v in row), Vector()) / len(row))
                for j in range(len(row)):
                    self.bm.faces.new((tip, row[j], row[(j + 1) % len(row)]))

    def lens(self, surface, us, vs):
        """A fin: surface(u, v, side) gives the upper (side 1) and lower (-1) faces, which meet on both edges."""
        for side in (1, -1):
            rows = [[self.bm.verts.new(surface(u, v, side)) for v in vs] for u in us]
            for a, b in zip(rows, rows[1:]):
                for j in range(len(vs) - 1):
                    self.bm.faces.new((a[j], a[j + 1], b[j + 1], b[j]))
        for u in (us[0], us[-1]):
            upper = [self.bm.verts.new(surface(u, v, 1)) for v in vs]
            lower = [self.bm.verts.new(surface(u, v, -1)) for v in vs]
            for j in range(len(vs) - 1):
                self.bm.faces.new((upper[j], upper[j + 1], lower[j + 1], lower[j]))

    def knob(self, at, radius):
        bmesh.ops.create_icosphere(self.bm, subdivisions=1, radius=radius, matrix=Matrix.Translation(at))

    def tube(self, points, normals, width=.006, height=.003, closed=False):
        """A raised line of the inlay, lying on the surface."""
        rings = []
        count = len(points)
        for i, p in enumerate(points):
            a = points[(i - 1) % count] if closed else points[max(i - 1, 0)]
            b = points[(i + 1) % count] if closed else points[min(i + 1, count - 1)]
            n = normals[i]
            across = (b - a).cross(n).normalized() * (width / 2)
            rings.append([p + across, p + n * height, p - across, p - n * height * .3])
        if closed:
            rings.append([v.copy() for v in rings[0]])
        self.loft(rings, close=not closed)

    def build(self, name, origin):
        bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-5)
        bmesh.ops.dissolve_degenerate(self.bm, edges=self.bm.edges, dist=1e-6)
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        bmesh.ops.translate(self.bm, verts=self.bm.verts, vec=-origin)
        mesh = bpy.data.meshes.new(name)
        self.bm.to_mesh(mesh)
        self.bm.free()
        for poly in mesh.polygons:
            poly.use_smooth = True
        ob = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def steps(a, b, step=.008):
    n = max(2, round(abs(b - a) / step) + 1)
    return [a + (b - a) * i / (n - 1) for i in range(n)]


CAP_STEPS = (.12, .3, .5, .68, .82, .93)


def slice_of(geo, section, lo, hi, before, after, nose=None):
    """The body between two joints, plus the caps that run into the neighbours."""
    rings, apex0, apex1 = [], None, None

    def ring(s, scale):
        return [point(section, s, 2 * pi * j / RING, scale) for j in range(RING)]

    if before:
        apex0 = centre(section, lo - before)
        rings += [ring(lo - before * t, cap(t)) for t in reversed(CAP_STEPS)]
    for s in steps(lo, hi):
        if nose and s < nose[1]:
            # A blunt rounded snout.
            u = (nose[1] - s) / (nose[1] - nose[0])
            if u >= 1:
                apex0 = centre(section, nose[0])
                continue
            rings.append(ring(s, sqrt(1 - u * u)))
        else:
            rings.append(ring(s, 1))
    if after:
        rings += [ring(hi + after * t, cap(t)) for t in CAP_STEPS]
        apex1 = centre(section, hi + after)
    geo.loft(rings, apex0, apex1)


def line(geo, section, s0, s1, theta, **shape):
    points, normals = [], []
    for s in steps(s0, s1, .01):
        p, n = frame(section, s, theta)
        points.append(p + n * .0006)
        normals.append(n)
    geo.tube(points, normals, **shape)


# --- pectoral fin: joint-local, span along +X, leading edge +Y, symmetric in Z (the left fin is the same mesh turned)
FIN_LENGTH, FIN_ELBOW = .30, .5


def fin(u, v, side, shrink=1.0):
    a = min(max(u, 0), 1)
    chord = .068 * (1 - a**2.2) ** .6 * (.8 + .2 * min(1, a / .25))
    mid = -.05 * a * a
    knobs = .0045 * max(0, sin(2 * pi * 9 * a**.9)) ** 2 * (1 - .4 * a) * min(1, a / .06) * (1 - a**6)
    notches = .003 * max(0, sin(2 * pi * 6 * a)) * (1 - a**6)
    lead = mid + (.5 * chord + knobs) * shrink
    trail = mid - (.5 * chord - notches) * shrink
    thick = (.016 * (1 - a) ** .8 + .003) * shrink
    return Vector((FIN_LENGTH * u, lead - v * (lead - trail), side * .5 * thick * sin(pi * v**.75) ** .8))


def fin_root(u, v, side):
    return fin(u, v, side, cap((u - FIN_ELBOW) / .12) if u > FIN_ELBOW else 1)


def fin_tip(u, v, side):
    return fin(u, v, side, cap((FIN_ELBOW - u) / .12) if u < FIN_ELBOW else 1)


# --- flukes: world coordinates, u from the left tip (-1) to the right tip (1)
FLUKE_SPAN = .165


def fluke(u, v, side):
    a = abs(u)
    lead = -.435 - .095 * a**1.6
    trail = -.497 - .033 * a - .075 * sin(pi * a) ** 1.2 * (1 - .35 * a) + .003 * sin(pi * a * 9) ** 2 * a * (1 - a) * 4
    thick = .020 * (1 - a) ** 1.3 + .003
    return Vector((FLUKE_SPAN * u, lead - v * (lead - trail), .002 + .012 * a * a + side * .5 * thick * sin(pi * v**.7) ** .8))


def dorsal(u, v, side):
    lead = .632 + .058 * u**1.3
    trail = lead + .082 * (1 - u) ** .9 + .003 - .014 * sin(pi * u)
    s = lead + v * (trail - lead)
    return Vector((side * .5 * (.014 * (1 - u) + .002) * sin(pi * v**.7) ** .8, .5 - s, TOP(s) - .006 + .036 * u))


def turn(axis, degrees):
    return Matrix.Rotation(radians(degrees), 4, axis)


SHOULDER = frame(body, .30, radians(118))[0]
SHOULDER.x *= .9
FIN_REST = {
    1: Matrix.Translation(SHOULDER) @ turn("Z", -SWEEP) @ turn("Y", DROOP),
    -1: Matrix.Translation(Vector((-SHOULDER.x, SHOULDER.y, SHOULDER.z))) @ turn("Z", SWEEP) @ turn("Y", 180 - DROOP),
}
ELBOW = fin(.5, .5, 0)
# name, parent, pivot. Every bone has the same orientation, so a pose is a plain rotation in body axes.
BONES = [
    ("Chest", None, Vector((0, .13, -.015))), ("Head", "Chest", Vector((0, .5 - NECK, 0))),
    ("Jaw", "Head", Vector((0, .5 - HINGE, MOUTH(HINGE)))),
    ("Loin", "Chest", Vector((0, .10, 0))), ("Loin2", "Loin", Vector((0, -.02, .003))),
    ("Peduncle", "Loin2", Vector((0, -.14, .006))), ("Stock", "Peduncle", Vector((0, -.26, .006))),
    ("Stock2", "Stock", Vector((0, -.37, .006))), ("Fluke", "Stock2", Vector((0, .5 - FLUKE, .002))),
    ("FlukeRight", "Fluke", Vector((.02, -.47, .002))), ("FlukeLeft", "Fluke", Vector((-.02, -.47, .002))),
    ("FinRight", "Chest", FIN_REST[1].translation), ("FinRightTip", "FinRight", FIN_REST[1] @ ELBOW),
    ("FinLeft", "Chest", FIN_REST[-1].translation), ("FinLeftTip", "FinLeft", FIN_REST[-1] @ ELBOW),
]
# Where the spine passes from one bone to the next, and over what half length it blends.
SPINE = [("Head", 0, 0), ("Chest", NECK, .035), ("Loin", .40, .05), ("Loin2", .52, .05), ("Peduncle", .64, .05),
         ("Stock", .76, .05), ("Stock2", .87, .045), ("Fluke", FLUKE, .02)]


def trunk(s, theta):
    """The whole body from the snout to the root of the flukes, where the stock flattens into the blade."""
    u = (.022 - s) / .016
    p = point(head, s, theta, sqrt(max(0, 1 - u * u)) if s < .022 else 1)
    k = smooth((s - FLUKE) / .03)
    mid = centre(head, s)
    return Vector((p.x * lerp(1, 1.7, k), p.y, mid.z + (p.z - mid.z) * lerp(1, .32, k)))


def inside(p, margin):
    s = .5 - p.y
    if not 0 <= s <= 1:
        return False
    for section in (head, jaw) if s < HINGE else (head,):
        q = section(s)
        z = p.z - q["zw"]
        h, n = (q["ht"], q["nt"]) if z >= 0 else (q["hb"], q["nb"])
        if (abs(p.x) / (q["w"] + margin)) ** n + (abs(z) / (h + margin)) ** n <= 1:
            return True
    return False


def weights(p):
    s = .5 - p.y
    out = {}
    if s < .92 and abs(p.x) > WID(s) + .009 and not inside(p, .009):
        side = 1 if p.x > 0 else -1
        name = "FinRight" if side > 0 else "FinLeft"
        u = (FIN_REST[side].inverted() @ p).x / FIN_LENGTH
        tip = smooth((u - .38) / .24)
        out[name], out[name + "Tip"] = 1 - tip, tip
        return out
    blend = [1.0] + [smooth((s - (at - half)) / (2 * half)) for _, at, half in SPINE[1:]] + [0.0]
    for i, (name, _, _) in enumerate(SPINE):
        out[name] = max(0, blend[i] - blend[i + 1])
    if s < NECK:
        lower = smooth((.262 - s) / .03) * smooth((MOUTH(s) + .0055 - p.z) / .003)
        out["Jaw"] = out["Head"] * lower
        out["Head"] *= 1 - lower
    if s > .92:
        lobe = smooth((abs(p.x) / FLUKE_SPAN - .12) / .5) * .85
        out["FlukeRight" if p.x > 0 else "FlukeLeft"] = out["Fluke"] * lobe
        out["Fluke"] *= 1 - lobe
    return {k: v for k, v in out.items() if v > 1e-4}


def shell(name, fill):
    g = Geo()
    fill(g)
    return g.build(name, Vector())


def skin():
    def body_shell(g):
        ss = [.0065, .008, .011, .015, .019] + steps(.022, .985, .011)
        g.loft([[trunk(s, 2 * pi * j / RING) for j in range(RING)] for s in ss], centre(head, .006))

    def jaw_shell(g):
        slice_of(g, jaw, .0008, HINGE, 0, .03, nose=(0, .014))

    def head_knobs(g):
        for s in (.03, .06, .09, .12, .15):
            g.knob(point(head, s, 0), .0058)
        for s in (.04, .075, .11, .145):
            for theta in (radians(38), radians(-38)):
                g.knob(point(head, s, theta), .0052)
        for s in (.735, .765, .80, .83, .86, .89, .915):
            g.knob(point(body, s, 0) - Vector((0, 0, .002)), .0048)

    def jaw_knobs(g):
        for s in (.03, .065, .10, .14, .18):
            for theta in (radians(112), radians(-112)):
                g.knob(point(jaw, s, theta), .0052)
        for s in (.02, .045):
            g.knob(point(jaw, s, pi), .005)

    def union(target, parts):
        bpy.context.view_layer.objects.active = target
        for ob in parts:
            cut = target.modifiers.new("Union", "BOOLEAN")
            cut.operation, cut.solver, cut.object = "UNION", "EXACT", ob
            bpy.ops.object.modifier_apply(modifier=cut.name)
            bpy.data.objects.remove(ob)

    base = shell(NAME, body_shell)
    parts = [shell("Knobs", head_knobs),
             shell("Fluke", lambda g: g.lens(fluke, steps(-1, 1, .045), steps(0, 1, .125))),
             shell("Dorsal", lambda g: g.lens(dorsal, steps(0, 1, .1), steps(0, 1, .125)))]
    for side in (1, -1):
        ob = shell("Fin", lambda g: g.lens(fin, steps(-.1, 1, .03), steps(0, 1, .125)))
        ob.data.transform(FIN_REST[side])
        parts.append(ob)
    union(base, parts)
    # The lower jaw stays its own shell in the same mesh, so the mouth really opens.
    lower = shell("Jaw", jaw_shell)
    union(lower, [shell("JawKnobs", jaw_knobs)])
    bpy.ops.object.select_all(action="DESELECT")
    lower.select_set(True)
    base.select_set(True)
    bpy.context.view_layer.objects.active = base
    bpy.ops.object.join()
    bm = bmesh.new()
    bm.from_mesh(base.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=2e-4)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-5)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(base.data)
    bm.free()
    for poly in base.data.polygons:
        poly.use_smooth = True
    return base


def ornaments():
    def lines(g):
        pleats = [(k, radians(180 - 14 * k * side)) for k in range(6) for side in ((1, -1) if k else (1,))]
        for side in (1, -1):
            line(g, jaw, .014, .232, radians(90 * side))
            line(g, body, LOIN + .006, FLUKE - .012, radians(90 * side), width=.004)
            line(g, head, .186, .206, radians(7 * side), width=.005)
            eye = min((radians(a) for a in range(92, 150)), key=lambda t: abs(point(head, .25, t).z + .012)) * side
            p, n = frame(head, .25, eye)
            along = Vector((0, 1, 0))
            up = n.cross(along).normalized()
            ring = [p + n * .0008 + (along * cos(a) + up * sin(a) * .8) * .011 for a in (2 * pi * i / 20 for i in range(20))]
            g.tube(ring, [n] * 20, width=.004, closed=True)
            g.knob(p + n * .001, .0042)
            us = steps(.05, .96, .06)
            g.tube([dorsal(u, .12, side) + Vector((side * .0006, 0, 0)) for u in us], [Vector((side, 0, 0))] * len(us), width=.005)
            up = [Vector((0, 0, side))]
            for lobe in (1, -1):
                us = steps(.05, .96, .03)
                g.tube([fluke(u * lobe, .9, side) + up[0] * .0006 for u in us], up * len(us))
                for reach in (.3, .55, .8):
                    ts = steps(0, 1, .08)
                    g.tube([fluke(lerp(.03, reach, t) * lobe, lerp(.45, .84, t), side) + up[0] * .0006 for t in ts],
                           up * len(ts), width=.005)
        for k, theta in pleats:
            line(g, jaw, .028 + .012 * k, .232, theta, width=.005)
            end = .52 - .045 * k
            if end > NECK + .03:
                line(g, body, NECK - .012, end, theta, width=.005)

    base = shell(NAME + "Inlay", lines)
    for hand in (1, -1):
        def rays(g):
            for side in (1, -1):
                for v in (.1, .5):
                    us = steps(.03, .97 if v == .1 else .9, .02)
                    g.tube([fin(u, v, side) + Vector((0, 0, side * .0006)) for u in us], [Vector((0, 0, side))] * len(us))

        ob = shell("FinLines", rays)
        ob.data.transform(FIN_REST[hand])
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        base.select_set(True)
        bpy.context.view_layer.objects.active = base
        bpy.ops.object.join()
    return base


def skeleton(meshes):
    data = bpy.data.armatures.new("Rig")
    rig = bpy.data.objects.new("Rig", data)
    bpy.context.scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    for name, parent, at in BONES:
        bone = data.edit_bones.new(name)
        bone.head, bone.tail, bone.roll = at, at + Vector((0, 0, .03)), 0
        if parent:
            bone.parent = data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    for ob in meshes:
        groups = {name: ob.vertex_groups.new(name=name) for name, _, _ in BONES}
        for v in ob.data.vertices:
            for name, w in weights(v.co).items():
                groups[name].add([v.index], w, "REPLACE")
        ob.parent = rig
        ob.modifiers.new("Rig", "ARMATURE").object = rig
    return rig


def pose(rig, angles):
    """angles: bone -> (x, y, z) degrees in body axes, about the bone's pivot."""
    for name, _, _ in BONES:
        bone = rig.pose.bones[name]
        rest = rig.data.bones[name].matrix_local
        frame0 = rest.to_3x3().to_4x4()
        local = frame0.inverted() @ Euler([radians(a) for a in angles.get(name, (0, 0, 0))]).to_matrix().to_4x4() @ frame0
        parent = bone.parent
        bone.matrix = (parent.matrix @ parent.bone.matrix_local.inverted() if parent else Matrix.Identity(4)) @ rest @ local
        bpy.context.view_layer.update()


def export(rig, ob):
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.export_scene.fbx(
        filepath=str(HERE / f"{ob.name}.fbx"), use_selection=True, object_types={"ARMATURE", "MESH"}, apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_ALL", axis_forward="-Z", axis_up="Y", mesh_smooth_type="FACE", use_triangles=True,
        bake_anim=False, add_leaf_bones=False, use_armature_deform_only=True, colors_type="SRGB",
    )
    mesh = ob.data
    lo = Vector((min(v.co[i] for v in mesh.vertices) for i in range(3)))
    hi = Vector((max(v.co[i] for v in mesh.vertices) for i in range(3)))
    size, mid = hi - lo, (hi + lo) / 2
    return {"triangles": len(mesh.polygons), "size": [round(size.x, 4), round(size.z, 4), round(size.y, 4)],
            "center": [round(mid.x, 4), round(mid.z, 4), round(-mid.y, 4)]}


def material(name, color, emission, alpha=1.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    shader = mat.node_tree.nodes["Principled BSDF"]
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = .55
    if emission:
        shader.inputs["Base Color"].default_value = (0, 0, 0, 1)
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = emission
    if alpha < 1:
        shader.inputs["Alpha"].default_value = alpha
        mat.surface_render_method = "BLENDED"
        mat.use_backface_culling = True
    return mat


def stage(rig, body_ob, inlay_ob):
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
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sun.rotation_euler = Euler((radians(38), radians(12), radians(-35)))
    scene.collection.objects.link(sun)
    camera = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
    camera.data.type = "ORTHO"
    scene.collection.objects.link(camera)
    scene.camera = camera
    looks = {
        "clay": (material("Clay", (.30, .40, .62), 0), material("ClayInlay", (1, .93, .72), 1.5), (.05, .06, .09), 3.2),
        "glass": (material("Glass", (.25, .55, 1), .9, .3), material("GlassInlay", (1, .95, .8), 2.5), (.01, .05, .25), 0),
    }

    def shot(name, look, angles, eye, target=(0, 0, -.01), span=1.2, size=(1500, 750)):
        skin_mat, inlay_mat, sky, power = looks[look]
        background = scene.world.node_tree.nodes["Background"]
        background.inputs["Color"].default_value = (*sky, 1)
        background.inputs["Strength"].default_value = 1.4 if look == "clay" else 1
        sun.data.energy = power
        for ob, mat in ((body_ob, skin_mat), (inlay_ob, inlay_mat)):
            ob.data.materials.clear()
            ob.data.materials.append(mat)
        pose(rig, angles)
        camera.location = Vector(eye)
        camera.rotation_euler = (Vector(target) - Vector(eye)).to_track_quat("-Z", "Y").to_euler()
        camera.data.ortho_scale = span
        scene.render.resolution_x, scene.render.resolution_y = size
        scene.render.filepath = str(HERE / f"{NAME}{name}_preview.png")
        bpy.ops.render.render(write_still=True)

    swim = {"Head": (5, 0, 0), "Jaw": (-13, 0, 0), "Loin": (4, 0, 0), "Loin2": (5, 0, 0), "Peduncle": (6, 0, 0),
            "Stock": (6, 0, 0), "Stock2": (6, 0, 0), "Fluke": (-16, 0, 0), "FlukeRight": (-8, 0, 0), "FlukeLeft": (-8, 0, 0),
            "FinRight": (0, 14, 8), "FinRightTip": (0, 10, 6), "FinLeft": (0, -14, -8), "FinLeftTip": (0, -10, -6)}
    bank = {"Head": (-4, 0, 9), "Loin": (-4, 0, -6), "Loin2": (-4, 0, -7), "Peduncle": (-5, 0, -8), "Stock": (-5, 0, -8),
            "Stock2": (-5, 0, -7), "Fluke": (14, 0, -8), "FinRight": (0, -24, -10), "FinRightTip": (0, -14, 0),
            "FinLeft": (0, 24, 10), "FinLeftTip": (0, 14, 0)}
    shot("Side", "clay", {}, (4, 0, 0))
    shot("Swim", "clay", swim, (4, 0, 0))
    shot("Front", "clay", {}, (2.2, 2.6, 1.2))
    shot("Bank", "clay", bank, (2.6, 2.0, 1.6))
    shot("SwimGlass", "glass", swim, (4, 0, 0))
    shot("BankGlass", "glass", bank, (1.2, -2.4, 2.6))
    pose(rig, {})


def main():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob)
    body_ob, inlay_ob = skin(), ornaments()
    rig = skeleton([body_ob, inlay_ob])
    meshes = {ob.name: export(rig, ob) for ob in (body_ob, inlay_ob)}
    metrics = {
        "convention": "Blender (X, Y, Z) -> Roblox (X, Z, -Y); body lengths; bone pivots in the rest pose, body space",
        "bones": [{"name": name, "parent": parent, "pivot": [round(at.x, 4), round(at.z, 4), round(-at.y, 4)]}
                  for name, parent, at in BONES],
        "fin_rest_degrees": {"sweep": SWEEP, "droop": DROOP}, "meshes": meshes,
    }
    pivots = {name: at for name, _, at in BONES}
    order = [name for name, _, _ in BONES]

    def mid(s, k):
        return Vector((0, .5 - s, lerp(BOT(s), TOP(s), k)))

    marks = [("Head", mid(.012, .6), 2, "snout"), ("Head", mid(.10, .9), 1, "rostrum"), ("Head", mid(.20, .93), 3, "blowhole"),
             ("Head", Vector((0, .25, -.012)), 2, "eye"), ("Head", Vector((0, .5 - HINGE, MOUTH(HINGE))), 0, "mouth corner"),
             ("Jaw", mid(.05, .12), 2, "chin"), ("Jaw", mid(.17, .08), 1, "throat"), ("Chest", mid(.33, .92), 3, "shoulder"),
             ("Chest", mid(.36, .5), 4, "heart"), ("Chest", mid(.37, .08), 3, "belly"), ("Loin2", mid(.52, .92), 1, "back"),
             ("Loin2", mid(.55, .1), 1, "navel"), ("Peduncle", dorsal(.9, .5, 0), 3, "dorsal fin"),
             ("Peduncle", mid(.70, .1), 1, "keel"), ("Stock2", mid(.87, .5), 2, "tail stock"), ("Fluke", fluke(0, .6, 0), 3, "notch")]
    for side, hand in ((1, "Right"), (-1, "Left")):
        marks += [(f"Fin{hand}", pivots[f"Fin{hand}"], 0, f"{hand.lower()} shoulder"),
                  (f"Fin{hand}", FIN_REST[side] @ fin(.25, .5, 0), 1, ""), (f"Fin{hand}Tip", pivots[f"Fin{hand}Tip"], 1, ""),
                  (f"Fin{hand}Tip", FIN_REST[side] @ fin(.97, .5, 0), 3, f"{hand.lower()} fin tip")]
    for side, hand in ((1, "Right"), (-1, "Left")):
        marks += [(f"Fluke{hand}", fluke(.5 * side, .45, 0), 1, ""), (f"Fluke{hand}", fluke(.97 * side, .5, 0), 3, f"{hand.lower()} fluke tip")]

    def luau(v):
        return "V(%s, %s, %s)" % tuple(("%.4f" % c).rstrip("0").rstrip(".") if abs(c) > 5e-5 else "0" for c in (v.x, v.z, -v.y))

    lines = ["-- bones"]
    for name, parent, at in BONES:
        lines.append('\t{ name = "%s", parent = %d, offset = %s },' % (name, order.index(parent) + 1 if parent else 0, luau(at - pivots[parent] if parent else at)))
    lines.append("-- figure")
    for i, (bone, at, tier, note) in enumerate(marks):
        lines.append("\t{ joint = %d, at = %s, tier = %d }, -- %d %s" % (order.index(bone) + 1, luau(at - pivots[bone]), tier, i + 1, note))
    lines.append("-- extras: blowhole %s, song %s, slap %s" % (luau(mid(.20, 1) - pivots["Head"]), luau(mid(0, .4) - pivots["Head"]), luau(fluke(0, 1, 0) - pivots["Fluke"])))
    (HERE / f"{NAME}_tables.luau").write_text("\n".join(lines) + "\n")
    (HERE / f"{NAME}_metrics.json").write_text(json.dumps(metrics, indent=1))
    print("MESHES", meshes)
    stage(rig, body_ob, inlay_ob)


main()
