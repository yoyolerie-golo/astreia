"""Sillage de la Grande Comete. Meshes and look-development only.
Run in Blender 5.3; -- --round 1..5 selects the preview output pass (default final).
Every export is one rigid mesh; paired meshes share a zero origin.
"""
import argparse
import json
import math
import sys
from pathlib import Path
from collections import Counter

import bpy
import bmesh
import numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

OUT = Path(__file__).resolve().parent
P = 'GreatCometWake'
TAU = math.tau
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
parser = argparse.ArgumentParser()
parser.add_argument('--round', type=int, default=5, choices=range(1, 6))
parser.add_argument('--only', default='')
ARGS = parser.parse_args(argv)
ROUND = ARGS.round
PREFIX = '' if ROUND == 5 else f'R{ROUND}_'
GOLD = (1.0, .46, .10, 1)
IVORY = (.80, .95, 1.0, 1)
TURQ = (.12, .68, .83, 1)
ASSETS = {}


def dim(color, strength):
    return tuple(c*strength for c in color[:3])+(color[3],)


def active(ob):
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


class Mesh:
    def __init__(self):
        self.v, self.f, self.c, self.uv, self.smooth = [], [], [], [], []

    def vert(self, p, color=GOLD):
        self.v.append(tuple(p)); self.c.append(color)
        return len(self.v) - 1

    def face(self, ids, uv=None, smooth=False):
        self.f.append(tuple(ids))
        self.uv.append(uv)
        self.smooth.append(smooth)

    def tube(self, points, radius, sides=6, color=GOLD, closed=False):
        points = [Vector(p) for p in points]
        if len(points) < 2:
            return
        rings = []
        old = None
        for i, p in enumerate(points):
            if closed:
                tangent = (points[(i+1) % len(points)] - points[(i-1) % len(points)]).normalized()
            else:
                tangent = (points[min(i+1, len(points)-1)] - points[max(i-1, 0)]).normalized()
            if old is None:
                n = tangent.cross(Vector((0, 1, 0)))
                if n.length < .1:
                    n = tangent.cross(Vector((0, 0, 1)))
                n.normalize()
            else:
                n = (old - tangent * old.dot(tangent)).normalized()
            old = n
            b = tangent.cross(n).normalized()
            r = radius[i] if isinstance(radius, list) else radius
            rings.append([self.vert(p + r*(n*math.cos(TAU*j/sides) + b*math.sin(TAU*j/sides)), color) for j in range(sides)])
        count = len(points) if closed else len(points)-1
        for i in range(count):
            a, b = rings[i], rings[(i+1) % len(rings)]
            for j in range(sides):
                self.face((a[j], a[(j+1) % sides], b[(j+1) % sides], b[j]), smooth=True)
        if not closed:
            for ring in (rings[0][::-1], rings[-1]):
                for j in range(1, sides-1):
                    self.face((ring[0], ring[j], ring[j+1]))

    def star(self, center, rx, rz=None, depth=None, color=IVORY, plane='XZ', spin=0):
        rz = rz if rz is not None else rx*1.35
        depth = depth if depth is not None else rx*.24
        center = Vector(center)
        axes = {'XZ': (Vector((1, 0, 0)), Vector((0, 0, 1)), Vector((0, 1, 0))),
                'XY': (Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))),
                'YZ': (Vector((0, 1, 0)), Vector((0, 0, 1)), Vector((1, 0, 0)))}
        x, z, normal = axes[plane]
        loop = []
        for j in range(8):
            a = TAU*j/8 + spin
            r = 1 if j % 2 == 0 else .22
            loop.append(self.vert(center + x*(rx*r*math.cos(a)) + z*(rz*r*math.sin(a)), color))
        front = self.vert(center + normal*depth, color)
        back = self.vert(center - normal*depth, color)
        for j in range(8):
            self.face((front, loop[j], loop[(j+1) % 8]))
            self.face((back, loop[(j+1) % 8], loop[j]))

    def bead(self, center, r, color=GOLD):
        # A deliberately cut diamond bead, not a low-resolution 'smooth sphere'.
        c = Vector(center)
        top = self.vert(c + Vector((0, 0, r)), color)
        bot = self.vert(c - Vector((0, 0, r)), color)
        ring = [self.vert(c + Vector((r*math.cos(TAU*j/8), r*math.sin(TAU*j/8), 0)), color) for j in range(8)]
        for j in range(8):
            self.face((top, ring[j], ring[(j+1) % 8]))
            self.face((bot, ring[(j+1) % 8], ring[j]))

    def finish(self, name, material, uv_auto=True):
        data = bpy.data.meshes.new(name)
        data.from_pydata(self.v, [], self.f); data.update()
        ob = bpy.data.objects.new(name, data)
        bpy.context.scene.collection.objects.link(ob)
        data.materials.append(material)
        colors = data.color_attributes.new(name='Radiance', type='FLOAT_COLOR', domain='POINT')
        for i, c in enumerate(self.c):
            colors.data[i].color = c
        for i, f in enumerate(data.polygons):
            f.use_smooth = self.smooth[i]
        if not uv_auto:
            layer = data.uv_layers.new(name='UVMap')
            for f, uvs in zip(data.polygons, self.uv):
                if uvs:
                    for li, uv in zip(f.loop_indices, uvs):
                        layer.data[li].uv = uv
        bm = bmesh.new(); bm.from_mesh(data)
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        bm.to_mesh(data); bm.free()
        if uv_auto:
            unwrap(ob)
        return ob


def unwrap(ob):
    active(ob)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(island_margin=.012)
    bpy.ops.object.mode_set(mode='OBJECT')


def union(a, b):
    active(a)
    mod = a.modifiers.new('Fused crystal junction; remove buried faces', 'BOOLEAN')
    mod.operation = 'UNION'; mod.solver = 'EXACT'; mod.object = b
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bm = bmesh.new(); bm.from_mesh(a.data)
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=1e-6)
    bmesh.ops.dissolve_degenerate(bm, edges=list(bm.edges), dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bm.to_mesh(a.data); bm.free()
    bpy.data.objects.remove(b, do_unlink=True)
    return a


def triangulate(ob):
    bm = bmesh.new(); bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=list(bm.faces), quad_method='BEAUTY', ngon_method='EAR_CLIP')
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bm.to_mesh(ob.data); bm.free(); ob.data.update()


def fuse_overlaps(ob):
    """Boolean only intersecting closed ornaments, then join the disjoint shells.
    No hidden caps or buried faces remain at star/vein junctions.
    """
    name = ob.name
    active(ob)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.separate(type='LOOSE')
    bpy.ops.object.mode_set(mode='OBJECT')
    parts = list(bpy.context.selected_objects)

    def tree(part):
        triangulate(part)
        bm = bmesh.new(); bm.from_mesh(part.data)
        result = BVHTree.FromBMesh(bm)
        bm.free()
        return result

    changed = True
    while changed:
        changed = False
        trees = {part: tree(part) for part in parts}
        for i, a in enumerate(parts):
            for b in parts[i+1:]:
                if trees[a].overlap(trees[b]):
                    union(a, b)
                    parts.remove(b)
                    changed = True
                    break
            if changed:
                break
    bpy.ops.object.select_all(action='DESELECT')
    for part in parts:
        part.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    result = parts[0]
    result.name = name
    while len(result.data.materials) > 1:
        result.data.materials.pop(index=1)
    for face in result.data.polygons:
        face.material_index = 0
    unwrap(result)
    return result


def png(name, arr):
    h, w = arr.shape
    image = bpy.data.images.new(name, width=w, height=h, alpha=False, float_buffer=False)
    image.colorspace_settings.name = 'Non-Color'
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = arr[:, :, None]
    image.pixels.foreach_set(rgba.ravel())
    image.filepath_raw = str(OUT / (name+'.png')); image.file_format = 'PNG'; image.save()
    return image


def textures():
    rng = np.random.default_rng(38)
    y, x = np.mgrid[0:512, 0:512].astype(float)/511
    ice = .012 + .027*rng.random(x.shape)
    # Broad cracked floes, then subordinate branching hoarfrost.
    fields = []
    for px, py in rng.uniform(-.1, 1.1, (28, 2)):
        fields.append((x-px)**2 + (y-py)**2)
    d = np.sort(np.stack(fields), axis=0)
    edge = np.exp(-((d[1]-d[0])/.0011)**2)
    ice += .33*edge + .075*np.exp(-((d[1]-d[0])/.005)**2)
    for k in range(24):
        px, py = rng.uniform(.05, .95, 2)
        ang = rng.uniform(0, TAU)
        for q in range(5):
            length = rng.uniform(.015, .07)
            nx, ny = px+length*math.cos(ang), py+length*math.sin(ang)
            vx, vy = nx-px, ny-py
            t = np.clip(((x-px)*vx + (y-py)*vy)/(vx*vx+vy*vy), 0, 1)
            dst = (x-px-t*vx)**2 + (y-py-t*vy)**2
            ice += .14*np.exp(-dst/.0000015)
            px, py = nx, ny; ang += rng.uniform(-.7, .7)
    ice += .055*np.maximum(0, rng.normal(0, 1, x.shape)-1.9)
    ice = np.clip(ice, 0, .9)
    yi, u = np.mgrid[0:256, 0:1024].astype(float)
    u /= 1023; v = yi/255
    flow = np.zeros_like(u)
    for k in range(27):
        vy = (k+.5)/27 + rng.uniform(-.007, .007)
        phase = rng.uniform(0, TAU)
        line = vy + .003*np.sin(TAU*u+phase) + .001*np.cos(2*TAU*u-phase)
        width = rng.uniform(.0015, .006)
        amp = rng.uniform(.06, .30)
        flow += amp*np.exp(-((v-line)/width)**2)*(.6+.4*np.cos(TAU*u+phase)**2)
    for k in range(9):
        ux, vy = rng.uniform(.08, .85), rng.uniform(.05, .95)
        flow += .6*np.exp(-((u-ux)/.018)**2-((v-vy)/.007)**2)
    # Matching black endpoints make the map exactly U-tileable; the envelope fades at the far end.
    envelope = np.sin(np.pi*u)**.45 * (1-.72*u)
    flow = np.clip((flow+.004)*envelope, 0, .95)
    flow[:, -1] = flow[:, 0]
    return png(P+'Ice', ice), png(P+'Flow', flow)


def material(name, color, emission=0, image=None, glass=False, vcolor=False, opacity=.20):
    mat = bpy.data.materials.new(name); mat.use_nodes = True
    mat.diffuse_color = color
    n = mat.node_tree.nodes; n.clear(); link = mat.node_tree.links.new
    out = n.new('ShaderNodeOutputMaterial')
    bs = n.new('ShaderNodeBsdfPrincipled')
    bs.inputs['Base Color'].default_value = color
    bs.inputs['Roughness'].default_value = .25 if glass else .34
    bs.inputs['Metallic'].default_value = .15 if glass else .35
    bs.inputs['Emission Color'].default_value = color
    bs.inputs['Emission Strength'].default_value = emission
    if vcolor:
        vc = n.new('ShaderNodeVertexColor'); vc.layer_name = 'Radiance'
        link(vc.outputs['Color'], bs.inputs['Base Color'])
        link(vc.outputs['Color'], bs.inputs['Emission Color'])
    if image:
        tex = n.new('ShaderNodeTexImage'); tex.image = image; tex.interpolation = 'Linear'
        tint = n.new('ShaderNodeMixRGB'); tint.blend_type = 'MULTIPLY'; tint.inputs[0].default_value = 1
        tint.inputs[2].default_value = color
        link(tex.outputs['Color'], tint.inputs[1]); link(tint.outputs[0], bs.inputs['Emission Color'])
    if glass:
        transparent = n.new('ShaderNodeBsdfTransparent')
        mix = n.new('ShaderNodeMixShader'); mix.inputs[0].default_value = opacity
        link(transparent.outputs[0], mix.inputs[1]); link(bs.outputs[0], mix.inputs[2]); link(mix.outputs[0], out.inputs[0])
        if hasattr(mat, 'surface_render_method'):
            mat.surface_render_method = 'DITHERED'
    else:
        link(bs.outputs[0], out.inputs[0])
    return mat


def register(suffix, ob):
    ob.name = P+suffix; ob.data.name = ob.name
    ASSETS[suffix] = ob
    return ob


def nucleus():
    m = Mesh(); rings = []
    # Axial variation and two recessed azimuths make clefts, not a smooth ellipsoid.
    rows = [(-1.20, .09), (-.94, .64), (-.38, 1.0), (.35, .91), (.89, .51), (1.20, .07)]
    for k, (x, r) in enumerate(rows):
        ring = []
        for j in range(12):
            a = TAU*j/12 + .10
            cleft = .71 if j in (2, 8) and k in (2, 3) else 1
            fac = 1 + .055*math.sin(j*2.7 + k*.8)
            ring.append(m.vert((x, .94*r*math.cos(a)*cleft*fac, 1.04*r*math.sin(a)*cleft*fac)))
        rings.append(ring)
    for i in range(len(rings)-1):
        for j in range(12):
            a, b = rings[i], rings[i+1]; nj = (j+1) % 12
            # Large planar shields interspersed with triangular glacial facets.
            if (i+j) % 3:
                m.face((a[j], a[nj], b[nj])); m.face((a[j], b[nj], b[j]))
            else:
                m.face((a[j], a[nj], b[nj], b[j]))
    for ids in (rings[0][::-1], rings[-1]):
        c = m.vert(sum((Vector(m.v[i]) for i in ids), Vector())/len(ids))
        for j in range(12):
            m.face((c, ids[j], ids[(j+1) % 12]))
    skin = register('Nucleus', m.finish(P+'Nucleus', ICE))
    active(skin)
    bevel=skin.modifiers.new('Small glacial facet chamfers','BEVEL')
    bevel.width=.012;bevel.segments=1;bevel.limit_method='ANGLE';bevel.angle_limit=.28
    bpy.ops.object.modifier_apply(modifier=bevel.name)
    stretch=Matrix.Diagonal((1,.83,.90,1))
    skin.data.transform(stretch)
    unwrap(skin)
    q = Mesh()
    q.star((-.05, 0, .03), .45, .69, .14, IVORY)
    # Orthogonal relief keeps the inner star legible while the rigid comet banks.
    q.star((-.05, .01, .03), .29, .45, .085, IVORY, plane='YZ')
    ring = []
    for j in range(96):
        a = TAU*j/96
        ring.append((-.05+.78*math.cos(a), .15*math.sin(a), .57*math.sin(a)))
    q.tube(ring, .022, 8, dim(GOLD,.60), closed=True)
    for j in range(7):
        a = TAU*j/7 + .13
        start = Vector((.24*math.cos(a), -.12, .32*math.sin(a)))
        end = Vector((.77*math.cos(a), -.60-.07*math.sin(a), .73*math.sin(a)))
        if j in (1, 5):
            end.y = -.40
        delta = end-start
        pts = [start + delta*t + Vector((.055*math.sin(t*5*math.pi+j)*math.sin(math.pi*t), 0, .035*math.sin(t*3*math.pi))) for t in (0, .28, .53, .78, 1)]
        # These are lightning fractures, deliberately angular rather than curves.
        q.tube(pts, [.020, .019, .017, .014, .008], 6, dim(IVORY,.55))
    for j in (1, 3, 7, 9):
        pts = []
        for k in range(1, 5):
            p = Vector(m.v[rings[k][j]])*1.01
            pts.append(p)
        q.tube(pts, .020, 6, dim(GOLD,.45))
    for side in (-1, 1):
        q.star((-.34, side*.88, .16), .105, .15, .026, GOLD)
        q.star((.39, side*.72, -.19), .065, .10, .020, IVORY)
    inlay=register('NucleusInlay', q.finish(P+'NucleusInlay', LIGHT))
    inlay.data.transform(stretch)


def coma():
    m = Mesh(); n = 48; rings = []
    for k in range(12):
        a=.23+(math.pi/2-.23)*k/11
        x=.12-1.81*math.cos(a);r=2.12*math.sin(a)
        rings.append([m.vert((x, r*math.cos(TAU*j/n), r*math.sin(TAU*j/n))) for j in range(n)])
    for i in range(len(rings)-1):
        for j in range(n):
            m.face((rings[i][j], rings[i][(j+1)%n], rings[i+1][(j+1)%n], rings[i+1][j]),
                   ((.28*i/11,j/n),(.28*i/11,(j+1)/n),(.28*(i+1)/11,(j+1)/n),(.28*(i+1)/11,j/n)),smooth=True)
    lengths = [3.7, 2.6, 3.25, 2.20, 3.9, 2.8, 3.45, 2.30]
    paths = []
    for s in range(8):
        root = [rings[-1][(s*6+j) % n] for j in range(7)]
        rows = [root]; boundaries = [[], []]
        for i in range(1, 25):
            t = i/25
            rows.append([m.vert(coma_point(s, t, j/6, lengths[s])) for j in range(7)])
        tip = m.vert(coma_point(s, 1, .5, lengths[s])); rows.append([tip])
        for i in range(24):
            for j in range(6):
                m.face((rows[i][j], rows[i][j+1], rows[i+1][j+1], rows[i+1][j]),
                       ((.28+.72*i/25,(s+j/6)/8),(.28+.72*i/25,(s+(j+1)/6)/8),
                        (.28+.72*(i+1)/25,(s+(j+1)/6)/8),(.28+.72*(i+1)/25,(s+j/6)/8)),smooth=True)
        for j in range(6):
            m.face((rows[-2][j], rows[-2][j+1], tip),
                   ((.28+.72*24/25,(s+j/6)/8),(.28+.72*24/25,(s+(j+1)/6)/8),(1,(s+.5)/8)),smooth=True)
        for e, v in enumerate((0, 1)):
            for i in range(26):
                t = i/25
                p = Vector(coma_point(s, t, v, lengths[s]))
                # Offset derived from the same analytic surface, never an unrelated curve.
                normal = Vector((-.20*(1-t), p.y, p.z)).normalized()
                boundaries[e].append(p + normal*.032)
        paths.append(boundaries)
    skin = m.finish(P+'Coma', COMA, uv_auto=False)
    active(skin)
    mod = skin.modifiers.new('Actual shell thickness', 'SOLIDIFY'); mod.thickness = .035; mod.offset = 0
    bpy.ops.object.modifier_apply(modifier=mod.name)
    register('Coma', skin)
    q = Mesh()
    for s, edges in enumerate(paths):
        q.tube(edges[0][:-1], .020, 6, dim(IVORY if s % 3 else GOLD,.38))
    for k in range(3):
        # Three bow arcs ahead of the ice; open aft, not three unrelated halos.
        pts = []
        for j in range(65):
            a = -.83*math.pi + 1.66*math.pi*j/64
            pts.append((-1.77-.10*k + .10*math.cos(a), (1.10+.29*k)*math.sin(a), (1.10+.29*k)*math.cos(a)))
        q.tube(pts, .020, 6, dim(GOLD if k == 1 else IVORY,.50))
    register('ComaInlay', q.finish(P+'ComaInlay', LIGHT))


def coma_point(s, t, v, length):
    center = TAU*(s+.5)/8 + .44*t*t
    half = math.pi/8 * (1-t)**.70
    a = center + (2*v-1)*half
    r = 2.12*(1-.49*t) + .10*math.sin(math.pi*t)*math.sin(s*1.8)
    x = .12 + length*t + .14*math.sin(math.pi*t)*(2*v-1)
    return (x, r*math.cos(a), r*math.sin(a))


def ribbon_point(k, t, v, side=0):
    a = TAU*k/3 + 1.38*math.pi*t
    radius = .112*(1-t)**.65
    width = .105*(1-t)**.75*(1+.14*math.sin(TAU*t+k))
    normal = Vector((0, math.cos(a), math.sin(a)))
    tangent = Vector((0, -math.sin(a), math.cos(a)))
    c = Vector((t, radius*math.cos(a), radius*math.sin(a)))
    curl = (.026*v*v + .008*math.sin(3*math.pi*t+k))*(1-t)
    thickness = (.0035*(1-t)+.0005)*side
    return c + tangent*(v*width) + normal*(curl+thickness)


def tail():
    m = Mesh(); steps = 30; across = 4
    for k in range(3):
        rows = {}
        for side in (-1, 1):
            rows[side] = []
            for i in range(steps):
                t = i/steps
                rows[side].append([m.vert(ribbon_point(k, t, -1+2*j/across, side)) for j in range(across+1)])
        tip = m.vert((1, 0, 0))
        for side in (-1, 1):
            for i in range(steps-1):
                for j in range(across):
                    ids = (rows[side][i][j], rows[side][i+1][j], rows[side][i+1][j+1], rows[side][i][j+1])
                    uvs = ((i/steps, j/across), ((i+1)/steps, j/across), ((i+1)/steps, (j+1)/across), (i/steps, (j+1)/across))
                    m.face(ids, uvs, True)
            for j in range(across):
                m.face((rows[side][-1][j], tip, rows[side][-1][j+1]), (((steps-1)/steps, j/across), (1, (j+.5)/across), ((steps-1)/steps, (j+1)/across)), True)
        for j in range(across):
            m.face((rows[-1][0][j], rows[-1][0][j+1], rows[1][0][j+1], rows[1][0][j]), ((0, j/across), (0, (j+1)/across), (0, (j+1)/across), (0, j/across)))
        for j in (0, across):
            for i in range(steps-1):
                m.face((rows[-1][i][j], rows[1][i][j], rows[1][i+1][j], rows[-1][i+1][j]), ((i/steps, j/across), (i/steps, j/across), ((i+1)/steps, j/across), ((i+1)/steps, j/across)), True)
            m.face((rows[-1][-1][j], rows[1][-1][j], tip), (((steps-1)/steps, j/across), ((steps-1)/steps, j/across), (1, j/across)), True)
    register('Tail', m.finish(P+'Tail', FLOW, uv_auto=False))
    q = Mesh()
    for k in range(3):
        pts = [ribbon_point(k, .012+.94*j/28, -1, 1) for j in range(29)]
        q.tube(pts, .0043, 5, dim(IVORY,.38))
    for k in range(2):
        pts = []
        for j in range(33):
            t = .015+.92*j/32; a = TAU*k/2 + 2.8*math.pi*t
            r = .057*(1-t)**.65
            pts.append((t, r*math.cos(a), r*math.sin(a)))
        q.tube(pts, .0037, 5, dim(GOLD,.40))
    for k in range(11):
        t = .09+.073*k; a = k*2.399
        r = .23*(1-t)**.5
        q.bead((t, r*math.cos(a), r*math.sin(a)), .009*(1-.45*t), IVORY)
    for t, a in ((.22, .45), (.54, 2.5), (.79, 4.5)):
        r = .26*(1-t)**.5
        q.star((t, r*math.cos(a), r*math.sin(a)), .018, .027, .005, GOLD)
    register('TailInlay', q.finish(P+'TailInlay', LIGHT))


def crystal_mesh(name, rows, sides=6, transform=None):
    m = Mesh(); rings = []
    for x, y, z, rx, ry, twist in rows:
        if rx == 0:
            ring = [m.vert((x, y, z))]
        else:
            ring = []
            # Chamfered hexagon; twelve perimeter edges, six broad planes.
            corners = [Vector((math.cos(TAU*j/sides+twist), math.sin(TAU*j/sides+twist))) for j in range(sides)]
            for j in range(sides):
                for w in (.10, .90):
                    p = corners[j].lerp(corners[(j+1)%sides], w)
                    ring.append(m.vert((x+rx*p.x, y+ry*p.y, z)))
        rings.append(ring)
    n = sides*2
    for i in range(len(rings)-1):
        a, b = rings[i], rings[i+1]
        for j in range(n):
            if len(a) == 1:
                m.face((a[0], b[j], b[(j+1)%n]))
            elif len(b) == 1:
                m.face((a[j], b[0], a[(j+1)%n]))
            else:
                m.face((a[j], b[j], b[(j+1)%n], a[(j+1)%n]))
    for ring in (rings[0][::-1], rings[-1]):
        if len(ring) > 1:
            for j in range(1, len(ring)-1):
                m.face((ring[0], ring[j], ring[j+1]))
    if transform:
        m.v = [tuple(transform @ Vector(p)) for p in m.v]
    return m.finish(name, ICE)


def shard():
    main = crystal_mesh(P+'Shard', [(0,0,-.5,0,0,0),(0,0,-.30,.12,.105,0),(0,0,.24,.14,.12,0),(0,0,.39,.09,.08,0),(0,0,.5,0,0,0)])
    for k, (length, angle, offset) in enumerate(((.70,.57,(.055,0,-.13)),(.55,-.66,(-.05,.03,-.21)))):
        mat = Matrix.Translation(Vector(offset)) @ Matrix.Rotation(angle, 4, 'Y') @ Matrix.Rotation(.23 if k == 0 else -.28,4,'X')
        bud = crystal_mesh('bud', [(0,0,-length*.5,0,0,0),(0,0,-length*.32,.085,.075,.10),(0,0,length*.26,.088,.070,.10),(0,0,length*.5,0,0,0)], transform=mat)
        union(main, bud)
    unwrap(main); register('Shard', main)
    q = Mesh()
    q.tube([(0,0,-.39),(.015,0,-.11),(-.012,0,.18),(0,0,.43)], .013, 6, IVORY)
    for length, angle, offset in ((.70,.57,(.055,0,-.13)),(.55,-.66,(-.05,.03,-.21))):
        mat = Matrix.Translation(Vector(offset)) @ Matrix.Rotation(angle, 4, 'Y') @ Matrix.Rotation(.23 if angle > 0 else -.28,4,'X')
        q.tube([mat @ Vector((0,0,z)) for z in (.025, length*.20, length*.36)], .0105, 6, GOLD)
    q.star((0,-.025,.49), .054,.077,.018,IVORY)
    # Narrow surface glints on opposing planes, relief on both sides.
    for side in (-1,1):
        q.tube([(-.066,side*.091,-.26),(-.077,side*.105,.21),(-.047,side*.070,.37)], .007, 5, dim(GOLD,.45))
    register('ShardInlay', q.finish(P+'ShardInlay', LIGHT))


def blade():
    # A full-depth, twisted polyhedral cluster; the cross section is not a plate.
    from mathutils.geometry import tessellate_polygon
    outline = [(-.225,0),(.225,0),(.24,.16),(.36,.61),(.13,.43),
               (.22,1),(.055,.81),(-.075,.37),(-.29,.49),(-.18,.18)]
    points = [Vector((x,z,0)) for x,z in outline]
    tris = [list(tri) for tri in tessellate_polygon([points])]
    heights = [.030*(1-.8*p.y) for p in points]
    for j in (3,5,8):
        heights[j]=.002
    for x,z,h in [(-.015,.11,.235),(.025,.32,.195),(.09,.64,.105),
                  (-.174,.28,.085),(.235,.40,.075),(.135,.82,.055)]:
        p = Vector((x,z,0))
        for i, ids in enumerate(tris):
            a,b,c = [points[j] for j in ids]
            def sign(u,v,w):
                return (u.x-w.x)*(v.y-w.y)-(v.x-w.x)*(u.y-w.y)
            signs = [sign(p,a,b),sign(p,b,c),sign(p,c,a)]
            if min(signs)>1e-8 or max(signs)<-1e-8:
                n = len(points); points.append(p); heights.append(h)
                tris[i:i+1] = [[ids[0],ids[1],n],[ids[1],ids[2],n],[ids[2],ids[0],n]]
                break
        else:
            raise AssertionError(('Blade ridge outside silhouette',x,z))
    def center_y(x,z):
        return .10*z*z+.13*x
    m=Mesh();front=[];back=[]
    for side, ids in ((-1,front),(1,back)):
        for p,h in zip(points,heights):
            ids.append(m.vert((p.x,center_y(p.x,p.y)+side*h,p.y)))
    for ids in tris:
        m.face(tuple(front[j] for j in ids))
        m.face(tuple(back[j] for j in reversed(ids)))
    for j in range(len(outline)):
        k=(j+1)%len(outline)
        m.face((front[j],back[j],back[k],front[k]))
    register('Blade',m.finish(P+'Blade',ICE))
    q=Mesh()
    core=[(0,.045),(-.015,.18),(.032,.41),(.088,.59),(.15,.79),(.213,.965)]
    q.tube([(x,center_y(x,z),z) for x,z in core], [.014,.014,.013,.012,.010,.006],6,IVORY)
    for path in ([(-.10,.08),(-.17,.23),(-.268,.44)],[(.13,.08),(.20,.27),(.327,.55)]):
        q.tube([(x,center_y(x,z),z) for x,z in path],.009,6,dim(GOLD,.60))
    for side in (-1,1):
        for edge in ((0,9,8),(1,2,3),(7,6,5)):
            pts=[(outline[j][0],center_y(*outline[j])+side*(heights[j]+.007),outline[j][1]+.003) for j in edge]
            q.tube(pts,.0075,5,dim(GOLD,.42))
    q.star((.22,center_y(.22,.98),.98),.067,.095,.019,IVORY)
    register('BladeInlay',q.finish(P+'BladeInlay',LIGHT))


def flat_ring(m, radius, width, a0=0, a1=TAU, segments=96, z=.015):
    closed=abs(a1-a0-TAU)<1e-6
    n=segments if closed else segments+1
    rows=[]
    for j in range(n):
        a=a0+(a1-a0)*j/segments
        rows.append([m.vert((r*math.cos(a),r*math.sin(a),zz),GOLD) for r,zz in ((radius-width/2,z-.005),(radius+width/2,z-.005),(radius+width/2,z+.005),(radius-width/2,z+.005))])
    for j in range(segments):
        a,b=rows[j],rows[(j+1)%n]
        for k in range(4):
            m.face((a[k],a[(k+1)%4],b[(k+1)%4],b[k]))
    if not closed:
        m.face(tuple(rows[0][::-1]));m.face(tuple(rows[-1]))


def crater():
    m=Mesh(); rings=[]
    for z in (0,.03):
        ring=[]
        for j in range(48):
            a=TAU*j/48
            r=.085 if j%2 else (.80 if j%4==0 else .55)
            ring.append(m.vert((r*math.cos(a),r*math.sin(a),z),IVORY))
        rings.append(ring)
    for k,ring in enumerate(rings):
        c=m.vert((0,0,k*.03),IVORY)
        for j in range(48):
            m.face((c,ring[j],ring[(j+1)%48]))
    for j in range(48):
        m.face((rings[0][j],rings[0][(j+1)%48],rings[1][(j+1)%48],rings[1][j]))
    flat_ring(m,.87,.012)
    for j in range(12):
        a=TAU*j/12+.045
        flat_ring(m,.994,.012,a,a+TAU/12-.09,8)
        a=TAU*(j+.26)/12
        # All ornament geometry remains inside the requested .03-thick slab.
        m.star((.705*math.cos(a),.705*math.sin(a),.015),.018,.027,.014,GOLD,plane='XY',spin=a)
    m.c=[dim(c,.24 if c==IVORY else .55) for c in m.c]
    register('Crater',m.finish(P+'Crater',LIGHT))


def validate(ob, limit):
    triangulate(ob)
    bm=bmesh.new();bm.from_mesh(ob.data);bm.verts.ensure_lookup_table();bm.faces.ensure_lookup_table()
    uv=bm.loops.layers.uv.active
    report={
        'triangles':len(bm.faces),
        'non_manifold_edges':sum(not e.is_manifold for e in bm.edges),
        'inconsistent_normals':sum(e.is_manifold and not e.is_contiguous for e in bm.edges),
        'loose_vertices':sum(not v.link_faces for v in bm.verts),
        'degenerate_faces':sum(f.calc_area()<1e-11 for f in bm.faces),
        'uv_layers':len(ob.data.uv_layers),
        'uv_outside':sum(not(-1e-6<=l[uv].uv.x<=1+1e-6 and -1e-6<=l[uv].uv.y<=1+1e-6) for f in bm.faces for l in f.loops) if uv else -1,
        'signed_volume':bm.calc_volume(signed=True),
    }
    # Per connected component volume; a positive total cannot hide an inverted shell.
    visited=set(); volumes=[]; shell_of={}
    for f in bm.faces:
        if f.index in visited:continue
        stack=[f];shell=[];sid=len(volumes);visited.add(f.index)
        while stack:
            face=stack.pop();shell.append(face);shell_of[face.index]=sid
            for e in face.edges:
                for other in e.link_faces:
                    if other.index not in visited:visited.add(other.index);stack.append(other)
        vol=sum(face.verts[0].co.dot(face.verts[1].co.cross(face.verts[2].co))/6 for face in shell)
        volumes.append(vol)
    tree=BVHTree.FromBMesh(bm,epsilon=0)
    same=cross=0
    for i,j in tree.overlap(tree):
        if i>=j:continue
        a,b=bm.faces[i],bm.faces[j]
        if set(a.verts)&set(b.verts):continue
        if shell_of[i]==shell_of[j]:same+=1
        else:cross+=1
    report.update(shells=len(volumes), inverted_shells=sum(v<=0 for v in volumes),self_intersections=same,cross_shell_intersections=cross)
    bm.free()
    assert 0<report['triangles']<limit,(ob.name,report)
    assert all(report[k]==0 for k in ('non_manifold_edges','inconsistent_normals','loose_vertices','degenerate_faces','uv_outside','inverted_shells','self_intersections','cross_shell_intersections')),(ob.name,report)
    assert report['uv_layers']==1 and len(ob.data.materials)==1
    assert ob.location.length==0 and ob.rotation_euler.to_quaternion().angle==0 and tuple(ob.scale)==(1,1,1)
    return report


def export_all():
    metrics={'name':'Sillage de la Grande Comete','round':ROUND,'units':'1 Blender unit = 1 stud',
        'axes':{'conversion':'Blender (X,Y,Z) -> Roblox (X,Z,-Y)','up':'Blender +Z = Roblox +Y','comet_forward':'Blender -X = Roblox -X','streamers_and_tail':'Blender +X = Roblox +X'},
        'export_settings':{'use_selection':True,'object_types':['MESH'],'apply_unit_scale':True,'apply_scale_options':'FBX_SCALE_ALL','axis_forward':'-Z','axis_up':'Y','mesh_smooth_type':'FACE','use_triangles':True,'bake_anim':False,'add_leaf_bones':False},
        'textures':{P+'Ice.png':{'size':[512,512],'role':'Grayscale luminous frost / veins; black invisible, white bright','meshes':['Nucleus','Shard','Blade']},P+'Flow.png':{'size':[1024,256],'role':'Grayscale flowing streaks, exact matching U endpoints, terminal fade; U increases toward tail tip','meshes':['Coma','Tail'],'tileable_axis':'U','endpoint_max_error':0}},'meshes':{}}
    for suffix,ob in ASSETS.items():
        limit=2500 if suffix in ('Tail','TailInlay','Shard','ShardInlay','Blade','BladeInlay','Crater') else 9000
        qa=validate(ob,limit)
        lo=[min(v.co[i] for v in ob.data.vertices) for i in range(3)]
        hi=[max(v.co[i] for v in ob.data.vertices) for i in range(3)]
        dim=[round(b-a,5) for a,b in zip(lo,hi)]
        metrics['meshes'][ob.name]={'triangles':qa['triangles'],'size_blender_xyz':dim,'size_roblox_xyz':[dim[0],dim[2],dim[1]],'bounds_blender':[lo,hi],'origin_blender':[0,0,0],'origin_roblox':[0,0,0],'origin_role':('head attachment / start' if suffix.startswith('Tail') else 'base centre' if suffix.startswith('Blade') else 'ground centre' if suffix=='Crater' else 'nucleus centre' if suffix.startswith(('Nucleus','Coma')) else 'tumble centre'),'orientation':('length +X; up +Z (game +X; up +Y)' if suffix.startswith(('Tail','Coma')) else 'major axis X; up +Z (game X; up +Y)' if suffix.startswith('Nucleus') else 'ground plane XY; normal +Z (game XZ; normal +Y)' if suffix=='Crater' else 'long axis +Z (game +Y)'),'qa':qa,'uv':'U is axial head=0 tip=1; V across each ribbon; intentional shared strips' if suffix=='Tail' else 'one projected UV map, packed 0..1','texture':P+('Flow.png' if suffix in ('Tail','Coma') else 'Ice.png') if 'Inlay' not in suffix and suffix!='Crater' else None}
        if suffix=='Coma':
            metrics['meshes'][ob.name]['uv']='U follows nose-to-streamer flow; V follows circumference; packed 0..1, shared inner/outer shell'
        active(ob)
        # Exact ASTREIA astral_clock.py export contract. Do not substitute defaults.
        bpy.ops.export_scene.fbx(filepath=str(OUT/(ob.name+'.fbx')),use_selection=True,colors_type='NONE',object_types={'MESH'},apply_unit_scale=True,apply_scale_options='FBX_SCALE_ALL',axis_forward='-Z',axis_up='Y',mesh_smooth_type='FACE',use_triangles=True,bake_anim=False,add_leaf_bones=False)
        print('ASSET',ob.name,qa,flush=True)
    metrics['joints']=[
        {'name':'OrbitRoot','position_roblox':[0,7,0],'axis_roblox':[0,1,0],'range_degrees':[0,360],'orbit_radius':11,'plane_tilt_degrees':25,'pieces':['Nucleus','NucleusInlay','Coma','ComaInlay'],'note':'Nucleus centre follows tangent; local -X faces velocity. Coma and inlay share nucleus frame; no skin/inlay relative motion.'},
        {'name':'TailLink0','parent':'Nucleus','axis_roblox':[0,1,0],'yaw_range_degrees':[-40,40],'pitch_range_degrees':[-18,18],'roll_range_degrees':[-20,20],'native_end_blender':[1,0,0]},
        {'name':'TailLink1','parent':'TailLink0','axis_roblox':[0,1,0],'yaw_range_degrees':[-40,40],'pitch_range_degrees':[-18,18],'roll_range_degrees':[-20,20]},
        {'name':'TailLink2','parent':'TailLink1','axis_roblox':[0,1,0],'yaw_range_degrees':[-40,40],'pitch_range_degrees':[-18,18],'roll_range_degrees':[-20,20]},
        {'name':'ShardTumble[0..8]','position_local_roblox':[0,0,0],'rotation_xyz_degrees':[[0,360],[0,360],[0,360]],'look_scale':1.8,'orbit_radius_range':[5.5,9.5],'height_range':[1.5,12],'note':'Pair inlay to same tumble frame. Independent rigid clusters, no bones.'},
        {'name':'BladeBase[0..11]','position_roblox_formula':'[7*cos(i*tau/12),0,7*sin(i*tau/12)]','position_local_roblox':[0,0,0],'axis_roblox':[0,1,0],'rise_translation_y':[0,6],'lean_degrees':[-14,14],'alternate_yaw_degrees':[0,180],'look_scale':6,'note':'Origin on ground. Rise by scaling height 0..6 about base or translate from below; not both. Alternate entire paired clusters.'},
        {'name':'CraterCentre','position_roblox':[0,0,0],'axis_roblox':[0,1,0],'range_degrees':[0,360],'look_scale':14,'native_radius':1,'duration_seconds':1}]
    previous=None
    for i,(start,rot,scale) in enumerate(tail_frames()):
        joint=metrics['joints'][i+1]
        if previous:
            p,r,s=previous
            parent_position=r.to_3x3().transposed()@(start-p)
            native_position=[parent_position[k]/s[k] for k in range(3)]
            rest_rotation=r.inverted()@rot
        else:
            parent_position=start
            native_position=list(start)
            rest_rotation=rot
        joint.update(position_parent_blender=list(parent_position),
                     position_parent_roblox=[parent_position.x,parent_position.z,-parent_position.y],
                     position_parent_native_blender=native_position,
                     rest_position_nucleus_blender=list(start),
                     rest_yaw_degrees=math.degrees(rest_rotation.to_euler().z),
                     look_scale_blender=list(scale),
                     note='Rigid CFrame does not inherit scale; native attachment includes parent scale. Links overlap by 16 percent to conceal tapered seams. Inlay inherits exactly the skin frame and size.')
        previous=(start,rot,scale)
    metrics['inlay_separation']='Surface accents are offset 0.5–1.5 percent of the relevant local surface radius. Core ornaments are intentionally inside translucent skins; pair origins and scales exactly.'
    metrics['render_rounds']=[
        {'round':1,'improvements':'Faceted ice with recessed clefts; fused three-prism shards and fractured three-prong blades; closed ribbon topology; Boolean-fused star/vein junctions without buried caps.'},
        {'round':2,'improvements':'Chamfered glacial facets, smoother bow hood, longer curved streamer edges, uncluttered heart window, tail curvature corrected into orbit plane; full shard tips in frame.'},
        {'round':3,'improvements':'One bold edge per streamer instead of competing outlines; 16-percent tail overlap; horizontal comet composition; uncropped scale figure; calibrated #0B0C22 background; exact sampled joint rest frames.'},
        {'round':4,'improvements':'Layer-compensated glass opacity, linear luminous masks, axial coma UVs, stronger frost and flow light, brighter gold clay, all-angle review sheet, single-object FBX reimport checks.'},
        {'round':5,'improvements':'Independent panel corrections: elongated nucleus proportions, full-depth twisted blade cross sections, subordinate filaments and crater rays, dominant heart and tip stars; perspective impact/scene views and UV-coordinate reimport checks.'}]
    metrics['integration_notes']=['No bones or game code. Every moving rigid piece has its own documented origin. Pair skins/inlays without relative motion.',
        'Use decorative meshes with collision, touch, query and shadow casting disabled. Closed shells need no double-sided rendering.',
        'Read both PNGs as linear grayscale light masks, not painted albedo. Tint skins ice-blue/turquoise; use ivory or gold inlays. Vertex attribute Radiance distinguishes ivory and honey within the single inlay material.',
        'Look glass uses 20 percent per surface on closed solids, 10 percent on the four-layer coma shell, for approximately 35 percent accumulated opacity. In-game skin target transparency is approximately 0.65.',
        'Impact render scales crater XY by 14 and keeps thickness .03; native radius 1 becomes radius 14. Twelve blade skins are 6 studs tall at radius 7.']
    return metrics


# ---------------- Presentation only: nothing below is exported. ----------------
def clone(suffix, location=(0,0,0), scale=(1,1,1), rotation=None):
    src=ASSETS[suffix];ob=src.copy();ob.data=src.data;ob.name='LOOK_'+suffix
    bpy.context.scene.collection.objects.link(ob);ob.hide_render=False;ob.hide_viewport=False
    ob.location=location;ob.scale=scale
    if rotation is not None:
        ob.rotation_euler=rotation.to_euler() if isinstance(rotation,Matrix) else rotation
    return ob


def pair(suffix,location=(0,0,0),scale=(1,1,1),rotation=None):
    obs=[clone(suffix,location,scale,rotation)]
    if suffix+'Inlay' in ASSETS:obs.append(clone(suffix+'Inlay',location,scale,rotation))
    return obs


def clear_look():
    for ob in list(bpy.data.objects):
        if ob.name.startswith(('LOOK_','STAGE_')):bpy.data.objects.remove(ob,do_unlink=True)
    for ob in ASSETS.values():ob.hide_render=True


def area(name,pos,power,color,size):
    d=bpy.data.lights.new('STAGE_'+name,'AREA');d.energy=power;d.color=color;d.shape='DISK';d.size=size
    ob=bpy.data.objects.new('STAGE_'+name,d);bpy.context.scene.collection.objects.link(ob);ob.location=pos
    ob.rotation_euler=(-ob.location).to_track_quat('-Z','Y').to_euler()


def camera(pos,target,ortho,perspective=False):
    d=bpy.data.cameras.new('STAGE_Camera');d.type='PERSP' if perspective else 'ORTHO';d.ortho_scale=ortho;d.lens=32 if perspective else 48
    ob=bpy.data.objects.new('STAGE_Camera',d);bpy.context.scene.collection.objects.link(ob);ob.location=pos
    ob.rotation_euler=(Vector(target)-ob.location).to_track_quat('-Z','Y').to_euler();bpy.context.scene.camera=ob


def render(name,clay=False):
    scene=bpy.context.scene
    scene.render.engine='CYCLES';scene.cycles.device='CPU';scene.cycles.samples=20 if ROUND>=4 else 12
    scene.cycles.use_denoising=True;scene.cycles.max_bounces=6;scene.cycles.transparent_max_bounces=16
    scene.render.threads_mode='FIXED';scene.render.threads=12
    scene.render.resolution_x=1600 if name=='LookHead' else 1200
    scene.render.resolution_y=1120 if name=='LookHead' else 840
    scene.render.resolution_percentage=100
    scene.render.image_settings.file_format='PNG';scene.render.film_transparent=False
    scene.render.filepath=str(OUT/(PREFIX+P+name+'_preview.png'))
    if name=='Views':
        scene.render.resolution_x=scene.render.resolution_y=2400
    scene.view_settings.view_transform='AgX';scene.view_settings.look='AgX - Medium High Contrast'
    scene.world.use_nodes=True
    # Calibrated through the AgX view transform: output background is sRGB #0B0C22.
    scene.world.node_tree.nodes['Background'].inputs['Color'].default_value=(.00986666485,.00730349016,.04535919393,1)
    scene.world.node_tree.nodes['Background'].inputs['Strength'].default_value=1.0
    tree=bpy.data.node_groups.new('Look compositor','CompositorNodeTree')
    tree.interface.new_socket(name='Image',in_out='OUTPUT',socket_type='NodeSocketColor')
    scene.compositing_node_group=tree
    n=tree.nodes;link=tree.links.new
    r=n.new('CompositorNodeRLayers');out=n.new('NodeGroupOutput')
    if not clay:
        glare=n.new('CompositorNodeGlare')
        glare.inputs['Type'].default_value='Fog Glow'
        glare.inputs['Quality'].default_value='High'
        glare.inputs['Threshold'].default_value=1.15
        link(r.outputs['Image'],glare.inputs['Image']);link(glare.outputs['Image'],out.inputs['Image'])
    else:link(r.outputs['Image'],out.inputs['Image'])
    area('Key',(-5,-8,12),1200,(.58,.81,1),8)
    area('GoldRim',(5,4,8),1500,(1,.72,.36),7)
    area('Fill',(1,-1,6),400,(.38,.69,1),5)
    bpy.ops.render.render(write_still=True)
    print('RENDER',name,'ROUND',ROUND,flush=True)


def clay_previews():
    views={'Nucleus':((3.5,-7,3),3.7),'Coma':((4,-9,4),8.0),'Tail':((.8,-1.7,.95),1.4),'Shard':((1.1,-2,.7),1.75),'Blade':((1.4,-2,1.1),1.7),'Crater':((1.4,-2,3.3),2.65)}
    for suffix,(direction,extent) in views.items():
        if ARGS.only and suffix not in ARGS.only.split(','):continue
        clear_look();obs=pair(suffix)
        saved=[]
        for ob in obs:
            old=ob.data;ob.data=old.copy();ob.data.materials.clear();ob.data.materials.append(CLAY_GOLD if 'Inlay' in ob.name or suffix=='Crater' else CLAY_ICE);saved.append(old)
        center=Vector((.5,0,0)) if suffix=='Tail' else Vector((.05,0,.50)) if suffix=='Blade' else Vector((1,0,0)) if suffix=='Coma' else Vector((0,0,0))
        camera(center+Vector(direction)*extent,center,extent)
        render(suffix,True)
        if ROUND==5 and suffix!='Crater':
            for ob in obs:
                if 'Inlay' not in ob.name:ob.hide_render=True
            render(suffix+'Inlay',True)


def figure(pos):
    # Neutral five-stud mannequin, with visible negative space between limbs.
    parts=[((0,0,4.45),(.48,.42,.55)),((0,0,3.05),(.70,.33,.84)),((-.40,0,1.15),(.28,.29,1.15)),((.40,0,1.15),(.28,.29,1.15)),((-.99,0,3.0),(.22,.26,.84)),((.99,0,3.0),(.22,.26,.84))]
    for i,(p,s) in enumerate(parts):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16,ring_count=8,location=Vector(pos)+Vector(p))
        ob=bpy.context.object;ob.name='LOOK_Figure';ob.scale=s;ob.data.materials.append(GREY)
        for f in ob.data.polygons:f.use_smooth=True


def tail_frames():
    radius=11;theta0=1/11;result=[]
    for i,length in enumerate((7,5.5,4.3)):
        a0=theta0;a1=a0+length/radius
        start=Vector((radius*math.sin(a0),-radius*(1-math.cos(a0)),0))
        end=Vector((radius*math.sin(a1),-radius*(1-math.cos(a1)),0))
        direction=end-start
        rot=Vector((1,0,0)).rotation_difference(direction.normalized()).to_matrix().to_4x4()
        width=(4,3.2,2.4)[i]
        result.append((start,rot,(direction.length,width,width)))
        theta0=a0+.84*length/radius
    return result


def comet_at(location=(0,0,0),basis=None):
    loc=Vector(location);basis=basis or Matrix.Identity(4)
    for suffix in ('Nucleus','Coma'):pair(suffix,loc,(1,1,1),basis)
    for start,rot,scale in tail_frames():
        pair('Tail',loc+basis.to_3x3()@start,scale,basis@rot)


def orbit_curve():
    m=Mesh();pts=[]
    tilt=Matrix.Rotation(math.radians(25),4,'X')
    for j in range(192):
        p=tilt@Vector((11*math.cos(TAU*j/192),11*math.sin(TAU*j/192),0))+Vector((0,0,7))
        pts.append(p)
    m.tube(pts,.018,6,TURQ,closed=True)
    ob=m.finish('LOOK_Orbit',ORBIT)
    return tilt


def looks():
    choices=set(ARGS.only.split(',')) if ARGS.only else set()
    if not choices or 'LookComet' in choices:
        clear_look();comet_at(basis=Matrix.Rotation(.6,4,'Z'));figure((-3.8,1,-2.5))
        camera((5,-16,28),(5,0,0),24)
        render('LookComet')
    if not choices or 'LookHead' in choices:
        clear_look();pair('Nucleus');figure((3.25,.4,-2.5))
        camera((4,-10,2.4),(1.0,0,0),8.5)
        render('LookHead')
    if not choices or 'LookShards' in choices:
        clear_look()
        for i in range(5):
            pair('Shard',((i-2)*1.45,0,.18*math.sin(i)),(1.8,1.8,1.8),(.18*i,.28*(i-2),.5*i))
        figure((5.5,2,-2.5))
        camera((4,-17,6),(1,0,.1),12.8)
        render('LookShards')
    if not choices or 'LookImpact' in choices:
        clear_look();pair('Crater',(0,0,.025),(14,14,1))
        for i in range(12):
            a=TAU*i/12
            pair('Blade',(7*math.cos(a),7*math.sin(a),.06),(6,6,6),(0,0,a+(math.pi if i%2 else 0)))
        figure((0,-6,0))
        bpy.ops.mesh.primitive_plane_add(size=2000,location=(0,0,-.02));bpy.context.object.name='LOOK_Ground';bpy.context.object.data.materials.append(GROUND)
        target=Vector((0,0,1.6))
        camera(target+Vector((18,-23,12.4)).normalized()*30,target,34,perspective=True)
        bpy.context.scene.camera.data.lens=30
        render('LookImpact')
    if not choices or 'LookScene' in choices:
        clear_look();tilt=orbit_curve();figure((0,0,0))
        angle=2.6
        loc=tilt@Vector((11*math.cos(angle),11*math.sin(angle),0))+Vector((0,0,7))
        x=tilt.to_3x3()@Vector((math.sin(angle),-math.cos(angle),0))
        z=tilt.to_3x3()@Vector((0,0,1));y=z.cross(x)
        basis=Matrix(((x.x,y.x,z.x,0),(x.y,y.y,z.y,0),(x.z,y.z,z.z,0),(0,0,0,1)))
        comet_at(loc,basis)
        for i in range(9):
            a=TAU*i/9+.2;r=6.7+1.3*math.sin(i*2.1)
            pair('Shard',(r*math.cos(a),r*math.sin(a),2.3+(i%4)*2.1),(1.8,1.8,1.8),(.23*i,.6*math.sin(i),a))
        target=Vector((0,0,6))
        camera(target+Vector((22,-27,9)).normalized()*35,target,35,perspective=True)
        render('LookScene')


def review_views():
    clear_look()
    black=material('Silhouette black',(0,0,0,1))
    black.node_tree.nodes.get('Principled BSDF').inputs['Specular IOR Level'].default_value=0
    paper=material('Silhouette paper',(.5,.55,.65,1),.7)
    for row,suffix in enumerate(('Nucleus','Coma','Tail','Shard','Blade','Crater')):
        sources=[ASSETS[suffix]]
        if suffix+'Inlay' in ASSETS:sources.append(ASSETS[suffix+'Inlay'])
        coords=[v.co.copy() for src in sources for v in src.data.vertices]
        lo=Vector(tuple(min(v[k] for v in coords) for k in range(3)))
        hi=Vector(tuple(max(v[k] for v in coords) for k in range(3)))
        center=(lo+hi)/2
        rotations=[Matrix.Identity(4),Matrix.Rotation(math.pi,4,'Z'),
                   Matrix.Rotation(math.pi/2,4,'X'),
                   Matrix.Rotation(.35,4,'X')@Matrix.Rotation(.30,4,'Z')]
        if suffix=='Crater':
            rotations=[Matrix.Rotation(a,4,'X') for a in (math.pi/2,-math.pi/2,math.pi/4,math.pi/2)]
        for col,rot in enumerate(rotations):
            transformed=[rot.to_3x3()@(v-center) for v in coords]
            width=max(v.x for v in transformed)-min(v.x for v in transformed)
            height=max(v.z for v in transformed)-min(v.z for v in transformed)
            scale=min(4.15/max(width,.01),2.3/max(height,.01))
            cell=Vector((-7.5+5*col,0,7.5-3*row))
            position=cell-rot.to_3x3()@center*scale
            obs=pair(suffix,position,(scale,)*3,rot)
            for ob in obs:
                ob.data=ob.data.copy();ob.data.materials.clear()
                ob.data.materials.append(black if col==3 else CLAY_GOLD if 'Inlay' in ob.name or suffix=='Crater' else CLAY_ICE)
            if col==3:
                bpy.ops.mesh.primitive_plane_add(size=2,location=cell+Vector((0,2.3,0)),rotation=(math.pi/2,0,0))
                ob=bpy.context.object;ob.name='LOOK_SilhouettePaper';ob.scale=(2.25,1.35,1);ob.data.materials.append(paper)
    camera((0,-40,0),(0,0,0),20.8)
    render('Views',True)


def roundtrip(metrics):
    clear_look()
    for suffix,src in ASSETS.items():
        before=set(bpy.data.objects)
        bpy.ops.import_scene.fbx(filepath=str(OUT/(src.name+'.fbx')),use_anim=False)
        added=set(bpy.data.objects)-before
        meshes=[ob for ob in added if ob.type=='MESH']
        assert len(meshes)==1,(src.name,len(meshes))
        ob=meshes[0]
        a=np.array([tuple(v.co) for v in src.data.vertices])
        b=np.array([tuple(ob.matrix_world@v.co) for v in ob.data.vertices])
        err=float(max(np.max(np.abs(a.min(0)-b.min(0))),np.max(np.abs(a.max(0)-b.max(0)))))
        assert err<1e-4,(src.name,err)
        assert len(ob.data.uv_layers)==1
        from mathutils.kdtree import KDTree
        kd=KDTree(len(src.data.vertices))
        source_uvs=[[] for v in src.data.vertices]
        for v in src.data.vertices:
            kd.insert(v.co,v.index)
        kd.balance()
        for loop in src.data.loops:
            source_uvs[loop.vertex_index].append(src.data.uv_layers.active.data[loop.index].uv.copy())
        uv_error=0.0
        for loop in ob.data.loops:
            position=ob.matrix_world@ob.data.vertices[loop.vertex_index].co
            matches=kd.find_range(position,3e-6)
            imported_uv=ob.data.uv_layers.active.data[loop.index].uv
            error=min((imported_uv-uv).length for _,idx,_ in matches for uv in source_uvs[idx])
            uv_error=max(uv_error,error)
        assert uv_error<1e-6,(src.name,'FBX UV coordinate drift',uv_error)
        ob.data.calc_loop_triangles();assert len(ob.data.loop_triangles)==metrics['meshes'][src.name]['triangles']
        metrics['meshes'][src.name]['fbx_roundtrip']={'mesh_objects':1,'bounds_error':err,'uv_layers':1,'uv_coordinate_max_error':uv_error,'triangles_preserved':True,'pivot_error':ob.location.length}
        for ob in added:bpy.data.objects.remove(ob,do_unlink=True)


bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
bpy.context.scene.unit_settings.system='NONE'
ICE_IMAGE,FLOW_IMAGE=textures()
ICE=material('Ice luminous glass',(.26,.65,.95,1),2.8,ICE_IMAGE,True)
FLOW=material('Flow luminous glass',(.14,.57,.86,1),3.5,FLOW_IMAGE,True)
COMA=material('Layer-compensated bow glass',(.14,.57,.86,1),3.5,FLOW_IMAGE,True,opacity=.10)
LIGHT=material('Ivory and honey starlight',GOLD,1.8,vcolor=True)
CLAY_ICE=material('Clay ice',(.12,.36,.48,1),.065)
CLAY_GOLD=material('Clay warm gold',(.95,.65,.22,1),.22)
GREY=material('Five-stud grey scale figure',(.22,.25,.30,1))
GROUND=material('Night-blue ground',(.009,.013,.034,1))
ORBIT=material('Presentation-only orbit',(.08,.38,.54,1),1.0,vcolor=True)
nucleus();coma();tail();shard();blade();crater()
for suffix in list(ASSETS):
    if suffix.endswith('Inlay'):
        ASSETS[suffix] = fuse_overlaps(ASSETS[suffix])
METRICS=export_all()
clay_previews();looks()
if ROUND==5 and not ARGS.only:review_views()
if ROUND==5:roundtrip(METRICS)
(OUT/'metrics.json').write_text(json.dumps(METRICS,indent=2)+'\n')
print('COMPLETE ROUND',ROUND,flush=True)
