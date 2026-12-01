# Builds the tree variants for the Godot port from the three Sketchfab models (CC-BY, see ../../README.md):
#   - several variants per species: limbs removed / rotated round the trunk / lengthened, twist, width, bend, colour tint (vertex colours)
#   - bare winter birches: leaf cards carry a generated bare-twig texture with a little snow; the snow on the branches is a shader in Godot
#   - per variant three LODs (LOD0 full, LOD1, LOD2) in one .glb, unit height, base at the origin
#   - an impostor atlas: every variant rendered from 3 directions (0, 60, 120 degrees), unlit albedo x ambient occlusion, for crossed cards far away
# Output goes to project/world/trees/ (glb without textures: the Godot side reuses the Sketchfab textures), then run project/tools/blender_trees.gd.
# usage: blender -b --python tools/blender/build_trees.py            (from godot/)
import bpy, bmesh, os, sys, math, json, random
import numpy as np
from mathutils import Vector, Matrix, kdtree

HERE = os.path.dirname(os.path.abspath(__file__))
PROJ = os.path.normpath(os.path.join(HERE, "..", "..", "project"))
SRC = os.path.join(PROJ, "world", "sketchfab")
OUT = os.path.join(PROJ, "world", "trees")
os.makedirs(OUT, exist_ok=True)
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ONLY = [a for a in ARGS if not a.startswith("-")]

TILE_W, TILE_H, PAD = 160, 256, 4      # impostor tile (pixels), transparent border inside the tile
VIEWS = 3                              # directions per tree: k * 60 degrees
ATLAS_COLS = 6                         # two variants per atlas row
ATLAS_W, ATLAS_H = 1024, 2048
SINK = 0.015                           # trees are sunk 1.5 % of their height: no gap on slopes

# variant parameters: remove = chance a limb is cut, clear = limbs attached below this height are cut (chance clear_p), rot = limb rotation
# round the trunk (deg), length = limb length range, droop = limb tilt (deg), twist (deg over the height), width, bend, gamma (>1 lowers the crown),
# tint = (foliage rgb, bark rgb), twigs = share of the twig cards kept (birch)
D = dict(remove=0.0, clear=0.0, clear_p=0.85, rot=0.0, length=(1.0, 1.0), droop=0.0, twist=0.0, width=1.0, bend=0.0, gamma=1.0,
         tint=((1, 1, 1), (1, 1, 1)), twigs=1.0, seed=1)
def V(**k): return dict(D, **k)

SPECIES = {
    "spruce": dict(src="spruce_evolveduk.glb", variants=[
        V(seed=11, rot=8, tint=((1.0, 1.0, 1.0), (1, 1, 1))),
        V(seed=12, rot=40, remove=0.12, length=(0.78, 1.05), twist=50, width=0.84, tint=((0.86, 0.93, 0.90), (0.95, 0.95, 0.95))),
        V(seed=13, rot=60, clear=0.34, length=(0.9, 1.15), twist=-35, width=1.08, bend=0.035, tint=((1.0, 0.97, 0.86), (1.0, 0.97, 0.93))),
        V(seed=14, rot=90, remove=0.28, length=(0.7, 1.25), droop=9, gamma=0.9, width=0.95, bend=-0.02, tint=((0.92, 0.88, 0.80), (0.9, 0.9, 0.9))),
    ]),
    "pine": dict(src="scots_pine_set/scene.gltf", variants=[
        V(pick="7_", seed=21, rot=6),
        V(pick="3_", seed=22, rot=15, length=(0.92, 1.08), tint=((0.92, 0.96, 0.9), (1, 1, 1))),
        V(pick="9_", seed=23, rot=15, length=(0.92, 1.08), tint=((1.0, 0.98, 0.88), (1.0, 0.95, 0.9))),
        V(pick="1_", seed=24, rot=20, length=(0.9, 1.1), twist=20, tint=((0.95, 1.0, 0.95), (0.95, 0.95, 0.95))),
        V(pick="2_", seed=25, rot=20, length=(0.9, 1.1), twist=-20, width=0.92, tint=((0.88, 0.92, 0.86), (1, 1, 1))),
        V(pick="5_", seed=26, rot=20, length=(0.9, 1.1), width=1.05, tint=((1.0, 0.95, 0.84), (1.0, 0.96, 0.92))),
    ]),
    "birch": dict(src="birch_evolveduk/scene.gltf", winter=True, variants=[
        V(seed=31, rot=8),
        V(seed=32, rot=45, remove=0.15, length=(0.8, 1.05), twist=40, width=0.82, twigs=0.85, tint=((0.95, 0.92, 0.9), (0.97, 0.97, 0.97))),
        V(seed=33, rot=70, length=(0.9, 1.2), twist=-30, width=1.1, bend=0.05, tint=((1.0, 0.95, 0.9), (1.0, 0.98, 0.95))),
        V(seed=34, rot=120, remove=0.25, clear=0.3, clear_p=0.6, length=(0.75, 1.2), droop=8, bend=-0.04, twigs=0.75, tint=((0.9, 0.9, 0.92), (0.93, 0.93, 0.93))),
    ]),
}
# LOD recipes: bark = decimate ratio of the wood, keep/scale = share of the foliage cards kept and how much the kept ones grow,
# fol = decimate ratio of the cards, twig = limbs with a bounding box smaller than this (unit height) are dropped
LODS = [None,
        dict(bark=0.34, keep=0.7, scale=1.12, fol=0.7, twig=0.0),
        dict(bark=0.09, keep=0.4, scale=1.35, fol=0.45, twig=0.16)]

def log(*a): print("[trees]", *a); sys.stdout.flush()

# ---------------------------------------------------------------------------------------------------------------- load
def is_bark(name): n = name.lower(); return "bark" in n or "trunk" in n

def load(path, pick):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.data.objects if o.type == 'MESH' and not o.name.startswith("Box") and (pick is None or o.name.startswith(pick))]
    for o in objs:
        M = o.matrix_world.copy()
        o.data = o.data.copy()
        o.parent = None
        o.matrix_world = Matrix.Identity(4)
        o.data.transform(M)
        if M.determinant() < 0: o.data.flip_normals()
    for o in bpy.data.objects: o.select_set(o in objs)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    tree = bpy.context.view_layer.objects.active
    for o in list(bpy.data.objects):
        if o != tree: bpy.data.objects.remove(o)
    tree.name = "src"
    return tree

class Base: pass

def analyse(tree):
    me = tree.data
    n = len(me.vertices)
    co = np.zeros(n * 3, np.float32); me.vertices.foreach_get("co", co); co = co.reshape(n, 3).astype(np.float64)
    # unit height, trunk base (mean of the lowest 3 %) at the origin
    lo, hi = co[:, 2].min(), co[:, 2].max()
    low = co[co[:, 2] < lo + 0.03 * (hi - lo)]
    co = (co - np.array([low[:, 0].mean(), low[:, 1].mean(), lo])) / (hi - lo)
    # islands (union-find over the edges)
    par = list(range(n))
    def find(a):
        while par[a] != a: par[a] = par[par[a]]; a = par[a]
        return a
    ev = np.zeros(len(me.edges) * 2, np.int32); me.edges.foreach_get("vertices", ev)
    for a, b in ev.reshape(-1, 2):
        ra, rb = find(int(a)), find(int(b))
        if ra != rb: par[ra] = rb
    roots = np.array([find(i) for i in range(n)])
    _, isl = np.unique(roots, return_inverse=True)
    ni = isl.max() + 1
    # material per vertex -> per island
    vmat = np.zeros(n, np.int32)
    for p in me.polygons:
        for v in p.vertices: vmat[v] = p.material_index
    bark_slots = [i for i, m in enumerate(me.materials) if is_bark(m.name)]
    imat = np.zeros(ni, np.int32); imat[isl] = vmat
    ibark = np.isin(imat, bark_slots)
    iverts = [np.where(isl == i)[0] for i in range(ni)]
    ext = np.array([co[v][:, 2].max() - co[v][:, 2].min() for v in iverts])
    trunk = int(np.argmax(np.where(ibark, ext, -1)))
    branches = [i for i in range(ni) if ibark[i] and i != trunk]
    # trunk centre line
    tv = co[iverts[trunk]]
    zs = np.linspace(0, 1, 25); cx = []; cy = []
    for z in zs:
        m = np.abs(tv[:, 2] - z) < 0.04
        if m.sum() >= 3: cx.append(tv[m, 0].mean()); cy.append(tv[m, 1].mean())
        else: cx.append(np.nan); cy.append(np.nan)
    cx = np.array(cx); cy = np.array(cy); ok = ~np.isnan(cx)
    cx = np.interp(zs, zs[ok], cx[ok]); cy = np.interp(zs, zs[ok], cy[ok])
    # trunk radius per height, then the hierarchy: branches that reach the trunk are limbs of their own,
    # the rest joins the closest attached branch (Prim)
    rad = []
    for i, z in enumerate(zs):
        m = np.abs(tv[:, 2] - z) < 0.04
        rad.append(np.hypot(tv[m, 0] - cx[i], tv[m, 1] - cy[i]).mean() if m.sum() >= 3 else np.nan)
    rad = np.array(rad); ok = ~np.isnan(rad); rad = np.interp(zs, zs[ok], rad[ok])
    parent = {trunk: None}; attach = {}
    todo = set(branches)
    for b_ in branches:
        p = co[iverts[b_]]
        gap = np.hypot(p[:, 0] - np.interp(p[:, 2], zs, cx), p[:, 1] - np.interp(p[:, 2], zs, cy)) - np.interp(p[:, 2], zs, rad) * 1.25
        j = int(np.argmin(gap))
        if gap[j] < 0.006: parent[b_] = trunk; attach[b_] = p[j].copy(); todo.discard(b_)
    while todo:
        kd = kdtree.KDTree(sum(len(iverts[i]) for i in parent)); owner = []
        for i in parent:
            for v in iverts[i]: kd.insert(co[v], len(owner)); owner.append(i)
        kd.balance()
        best = (1e9, None, None, None)
        for b_ in todo:
            for v in iverts[b_][::2]:
                _, idx, dist = kd.find(co[v])
                if dist < best[0]: best = (dist, b_, owner[idx], co[v].copy())
        _, b_, o, p = best
        parent[b_] = o; attach[b_] = p; todo.discard(b_)
    def limb_of(i):
        while parent[i] is not None and parent[i] != trunk: i = parent[i]
        return i
    limb = {i: limb_of(i) for i in branches}
    # foliage cards go with the branch they touch
    kd = kdtree.KDTree(sum(len(iverts[i]) for i in parent)); owner = []
    for i in parent:
        for v in iverts[i]: kd.insert(co[v], len(owner)); owner.append(i)
    kd.balance()
    vlimb = np.full(n, -1, np.int32)      # limb (island id of its first-order branch) per vertex, -1 = trunk
    for i in branches: vlimb[iverts[i]] = limb[i]
    for i in range(ni):
        if ibark[i]: continue
        best = (1e9, trunk)
        for v in iverts[i]:
            _, idx, dist = kd.find(co[v])
            if dist < best[0]: best = (dist, owner[idx])
        o = best[1]
        vlimb[iverts[i]] = -1 if o == trunk else limb[o]
    kind = np.where(np.isin(isl, [trunk]), 0, np.where(ibark[isl], 1, 2)).astype(np.int32)
    b = Base(); b.tree = tree; b.co = co; b.isl = isl; b.kind = kind; b.vlimb = vlimb; b.zs = zs; b.cx = cx; b.cy = cy
    b.limbs = sorted(set(limb.values())); b.attach = {l: attach[l] for l in b.limbs}
    b.bark_slots = bark_slots
    log("  %d verts, %d islands, %d limbs, %d foliage cards" % (n, ni, len(b.limbs), int((~ibark).sum())))
    return b

def centre(b, z): return np.array([np.interp(z, b.zs, b.cx), np.interp(z, b.zs, b.cy)])

def rot_z(p, c, ang):
    s, co_ = math.sin(ang), math.cos(ang)
    x = p[:, 0] - c[0]; y = p[:, 1] - c[1]
    out = p.copy(); out[:, 0] = c[0] + x * co_ - y * s; out[:, 1] = c[1] + x * s + y * co_
    return out

# ---------------------------------------------------------------------------------------------------------------- variant
def variant(b, P, name, winter):
    rng = random.Random(P["seed"])
    co = b.co.copy(); n = len(co)
    keep = np.ones(n, bool); bright = np.ones(n)
    for l in b.limbs:
        vs = np.where(b.vlimb == l)[0]
        a = b.attach[l].copy()
        cut = rng.random() < P["remove"] or (a[2] < P["clear"] and rng.random() < P["clear_p"])
        ang = math.radians(rng.uniform(-P["rot"], P["rot"])); s = rng.uniform(*P["length"]); dr = math.radians(rng.uniform(-P["droop"], P["droop"]))
        br = rng.uniform(0.88, 1.06)
        if cut: keep[vs] = False; continue
        c = centre(b, a[2])
        p = rot_z(co[vs], c, ang); a = rot_z(a[None, :], c, ang)[0]
        p = a + (p - a) * s
        if dr != 0.0: # tilt round the horizontal axis through the attachment, perpendicular to the limb
            rad = a[:2] - c; rl = np.linalg.norm(rad)
            if rl > 1e-5:
                axis = Vector((-rad[1] / rl, rad[0] / rl, 0.0))
                R = np.array(Matrix.Rotation(dr, 3, axis))
                p = a + (p - a) @ R.T
        co[vs] = p; bright[vs] = br
    # twig cards thinned (whole cards)
    if P["twigs"] < 1.0:
        for i in np.unique(b.isl[b.kind == 2]):
            if rng.random() > P["twigs"]: keep[b.isl == i] = False
    # whole-tree deformation: twist, width, bend, crown height
    z = np.clip(co[:, 2], 0, None)
    tw = np.radians(P["twist"]) * (z - 0.3)
    x = co[:, 0].copy(); y = co[:, 1].copy()
    co[:, 0] = (x * np.cos(tw) - y * np.sin(tw)) * P["width"] + P["bend"] * z * z
    co[:, 1] = (x * np.sin(tw) + y * np.cos(tw)) * P["width"] + P["bend"] * 0.5 * z * z
    co[:, 2] = np.sign(co[:, 2]) * np.abs(co[:, 2]) ** P["gamma"]
    hi = co[keep][:, 2].max(); co /= hi
    co[:, 2] -= SINK

    me = b.tree.data.copy(); me.name = name
    me.vertices.foreach_set("co", co.astype(np.float32).ravel())
    for nm, arr in (("isl", b.isl), ("kind", b.kind), ("limb", b.vlimb)):
        at = me.attributes.new(nm, 'INT', 'POINT'); at.data.foreach_set("value", arr.astype(np.int32))
    ft, bt = P["tint"]
    col = np.ones((n, 4), np.float32)
    col[:, :3] = np.where((b.kind == 2)[:, None], np.array(ft)[None, :], np.array(bt)[None, :]) * bright[:, None]
    ca = me.color_attributes.new("Col", 'FLOAT_COLOR', 'POINT'); ca.data.foreach_set("color", col.ravel())
    me.color_attributes.active_color = ca; me.color_attributes.render_color_index = 0
    bm = bmesh.new(); bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.verts[i] for i in np.where(~keep)[0]], context='VERTS')
    bm.to_mesh(me); bm.free()
    me.update()
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob)
    return ob

# ---------------------------------------------------------------------------------------------------------------- LODs
def get(me, nm):
    a = np.zeros(len(me.vertices), np.int32); me.attributes[nm].data.foreach_get("value", a); return a

def tris(ob):
    ob.data.calc_loop_triangles(); return len(ob.data.loop_triangles)

def decimated(ob, group, ratio):
    if ratio >= 0.999: return
    mod = ob.modifiers.new("d", 'DECIMATE'); mod.ratio = ratio; mod.vertex_group = group; mod.use_collapse_triangulate = True
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    ob.modifiers.remove(mod)
    old = ob.data; ob.data = me; me.name = old.name; bpy.data.meshes.remove(old)

def make_lod(src, name, R, seed):
    rng = random.Random(seed)
    me = src.data.copy(); me.name = name
    n = len(me.vertices)
    co = np.zeros(n * 3, np.float32); me.vertices.foreach_get("co", co); co = co.reshape(n, 3)
    isl = get(me, "isl"); kind = get(me, "kind"); limb = get(me, "limb")
    keep = np.ones(n, bool)
    cards = np.unique(isl[kind == 2])
    for i in cards:
        m = (isl == i) & (kind == 2)
        if rng.random() > R["keep"]: keep[m] = False
        else:
            c = co[m].mean(axis=0); co[m] = c + (co[m] - c) * R["scale"]
    if R["twig"] > 0:
        for i in np.unique(isl[kind == 1]):
            m = (isl == i) & ((kind == 1) | (kind == 3))
            e = co[m].max(axis=0) - co[m].min(axis=0)
            if np.linalg.norm(e) < R["twig"]: keep[m] = False
    me.vertices.foreach_set("co", co.ravel())
    bm = bmesh.new(); bm.from_mesh(me); bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.verts[i] for i in np.where(~keep)[0]], context='VERTS')
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob)
    kind = get(me, "kind")
    gw = ob.vertex_groups.new(name="wood"); gw.add([int(i) for i in np.where(kind != 2)[0]], 1.0, 'REPLACE')
    gf = ob.vertex_groups.new(name="cards"); gf.add([int(i) for i in np.where(kind == 2)[0]], 1.0, 'REPLACE')
    decimated(ob, "wood", R["bark"])
    decimated(ob, "cards", R["fol"])
    return ob

# ---------------------------------------------------------------------------------------------------------------- twig texture
def twig_texture(size=512, seed=5):
    rng = random.Random(seed)
    col = np.zeros((size, size, 3), np.float32); col[:] = (0.34, 0.26, 0.245)
    alpha = np.zeros((size, size), np.float32)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    def stamp(x, y, r, c, a=1.0):
        x0, x1 = int(max(0, x - r - 2)), int(min(size, x + r + 3)); y0, y1 = int(max(0, y - r - 2)), int(min(size, y + r + 3))
        if x0 >= x1 or y0 >= y1: return
        d = np.sqrt((xx[y0:y1, x0:x1] - x) ** 2 + (yy[y0:y1, x0:x1] - y) ** 2)
        m = np.clip(r + 0.6 - d, 0, 1) * a
        col[y0:y1, x0:x1] = col[y0:y1, x0:x1] * (1 - m[..., None]) + np.array(c, np.float32) * m[..., None]
        alpha[y0:y1, x0:x1] = np.maximum(alpha[y0:y1, x0:x1], m)
    snow = []
    def twig(x, y, ang, length, r, depth):
        steps = max(2, int(length / 1.4)); side = 1
        nxt = rng.uniform(0.08, 0.2) * steps
        snowy = 0
        for i in range(steps):
            t = i / steps
            rr = max(0.95, r * (1 - 0.75 * t))
            g = 0.45 if rr > 1.6 else 0.0      # thicker wood is greyer, fine twigs dark red-brown
            stamp(x, y, rr, (0.34 + 0.16 * g, 0.26 + 0.24 * g, 0.245 + 0.26 * g))
            if snowy > 0: snow.append((x, y, rr)); snowy -= 1
            elif rng.random() < 0.016: snowy = rng.randint(4, 14)
            ang += rng.uniform(-0.05, 0.05)
            x += math.cos(ang) * 1.4; y += math.sin(ang) * 1.4
            if depth < 3 and i >= nxt:
                nxt = i + rng.uniform(0.09, 0.2) * steps * (1.0 + 0.8 * depth)
                twig(x, y, ang + side * rng.uniform(0.45, 0.95), length * (1 - t) * rng.uniform(0.45, 0.8) + 14, rr * 0.62, depth + 1)
                side = -side
    # the stems follow the lay-out of the original leaf texture (root in the top-left corner), image y down
    twig(8, 6, math.radians(44), 1080 * size / 1024, 3.2 * size / 512, 0)
    twig(70, 50, math.radians(-2), 360 * size / 1024, 2.0 * size / 512, 1)
    twig(140, 135, math.radians(86), 420 * size / 1024, 2.0 * size / 512, 1)
    twig(225, 210, math.radians(14), 430 * size / 1024, 2.0 * size / 512, 1)
    twig(300, 295, math.radians(68), 260 * size / 1024, 1.8 * size / 512, 1)
    for x, y, r in snow: stamp(x + 0.4, y - 0.6, r + 0.7, (0.9, 0.92, 0.96), 0.9)
    rgba = np.dstack([col, np.clip(alpha, 0, 1)])
    return rgba

def save_png(path, rgba, srgb=True):
    h, w = rgba.shape[:2]
    img = bpy.data.images.new(os.path.basename(path), w, h, alpha=True)
    img.colorspace_settings.name = 'sRGB' if srgb else 'Non-Color'
    img.alpha_mode = 'STRAIGHT'
    img.pixels.foreach_set(np.flipud(rgba).astype(np.float32).ravel())
    img.filepath_raw = path; img.file_format = 'PNG'; img.save()
    return img

# ---------------------------------------------------------------------------------------------------------------- impostors
def bake_material(m, twig_img, winter=False):
    # unlit: base colour x vertex tint x ambient occlusion, cut out by the texture alpha
    tex = None
    if m.node_tree:
        for nd in m.node_tree.nodes:
            if nd.type == 'BSDF_PRINCIPLED':
                l = nd.inputs["Base Color"].links
                if l and l[0].from_node.type == 'TEX_IMAGE': tex = l[0].from_node.image
    if m.name.startswith("birch_twig"): tex = twig_img
    cut = not is_bark(m.name) and m.name != "snow"
    nm = "bake_" + m.name
    b = bpy.data.materials.get(nm)
    if b: return b
    b = bpy.data.materials.new(nm); b.use_nodes = True
    nt = b.node_tree; nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial"); em = nt.nodes.new("ShaderNodeEmission")
    vc = nt.nodes.new("ShaderNodeVertexColor"); vc.layer_name = "Col"
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion"); ao.inputs["Distance"].default_value = 0.12; ao.samples = 8
    aom = nt.nodes.new("ShaderNodeMapRange"); aom.inputs["To Min"].default_value = 0.5; aom.inputs["To Max"].default_value = 1.05
    nt.links.new(ao.outputs["AO"], aom.inputs["Value"])
    mul = nt.nodes.new("ShaderNodeMixRGB"); mul.blend_type = 'MULTIPLY'; mul.inputs[0].default_value = 1.0
    mul2 = nt.nodes.new("ShaderNodeMixRGB"); mul2.blend_type = 'MULTIPLY'; mul2.inputs[0].default_value = 1.0
    nt.links.new(vc.outputs["Color"], mul.inputs[2])
    if tex:
        ti = nt.nodes.new("ShaderNodeTexImage"); ti.image = tex
        nt.links.new(ti.outputs["Color"], mul.inputs[1])
    else: mul.inputs[1].default_value = (0.9, 0.92, 0.95, 1) if m.name == "snow" else (0.5, 0.5, 0.5, 1)
    nt.links.new(mul.outputs[0], mul2.inputs[1]); nt.links.new(aom.outputs[0], mul2.inputs[2])
    if winter and is_bark(m.name): # the snow the Godot bark shader puts on upward faces
        geo = nt.nodes.new("ShaderNodeNewGeometry"); sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs["From Min"].default_value = 0.25; mr.inputs["From Max"].default_value = 0.6
        sm = nt.nodes.new("ShaderNodeMixRGB"); sm.inputs[2].default_value = (0.9, 0.92, 0.96, 1)
        nt.links.new(geo.outputs["Normal"], sep.inputs[0]); nt.links.new(sep.outputs["Z"], mr.inputs["Value"])
        nt.links.new(mr.outputs[0], sm.inputs[0]); nt.links.new(mul2.outputs[0], sm.inputs[1])
        nt.links.new(sm.outputs[0], em.inputs["Color"])
    else: nt.links.new(mul2.outputs[0], em.inputs["Color"])
    if tex and cut:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent"); mix = nt.nodes.new("ShaderNodeMixShader")
        gt = nt.nodes.new("ShaderNodeMath"); gt.operation = 'GREATER_THAN'; gt.inputs[1].default_value = 0.2 if m.name.startswith('birch_twig') else 0.15
        nt.links.new(ti.outputs["Alpha"], gt.inputs[0]); nt.links.new(gt.outputs[0], mix.inputs[0])
        nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    else: nt.links.new(em.outputs[0], out.inputs["Surface"])
    return b

def render_views(ob, twig_img, tmp, winter):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 64; sc.cycles.use_denoising = False
    sc.cycles.transparent_max_bounces = 32; sc.cycles.max_bounces = 0
    sc.render.film_transparent = True; sc.render.filter_size = 1.2
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    sc.render.image_settings.file_format = 'PNG'; sc.render.image_settings.color_mode = 'RGBA'
    rw, rh = TILE_W - 2 * PAD, TILE_H - 2 * PAD
    sc.render.resolution_x = rw; sc.render.resolution_y = rh; sc.render.resolution_percentage = 100
    me = ob.data
    n = len(me.vertices); co = np.zeros(n * 3, np.float32); me.vertices.foreach_get("co", co); co = co.reshape(n, 3)
    W = float(np.sqrt(co[:, 0] ** 2 + co[:, 1] ** 2).max()) * 1.03      # half width of the cards (unit height)
    Hc = 1.04                                                         # the tile spans z = -0.02 .. 1.02
    k = (Hc * rw / rh) / (2 * W)                                      # squeeze the tree sideways so it fills the tile
    tmp_ob = bpy.data.objects.new("bake", me.copy()); sc.collection.objects.link(tmp_ob)
    tmp_ob.scale = (k, k, 1)
    for i, m in enumerate(tmp_ob.data.materials): tmp_ob.data.materials[i] = bake_material(m, twig_img, winter)
    hidden = [o for o in sc.objects if o != tmp_ob and o.type == 'MESH']
    for o in hidden: o.hide_render = True
    cam_d = bpy.data.cameras.new("cam"); cam_d.type = 'ORTHO'; cam_d.ortho_scale = Hc; cam_d.clip_start = 0.1; cam_d.clip_end = 50
    cam = bpy.data.objects.new("cam", cam_d); sc.collection.objects.link(cam); sc.camera = cam
    tiles = []
    for v in range(VIEWS):
        a = math.radians(60.0 * v)
        d = Vector((math.cos(a), math.sin(a), 0.0))
        cam.location = d * 10 + Vector((0, 0, 0.5))
        cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = os.path.join(tmp, "v.png")
        bpy.ops.render.render(write_still=True)
        img = bpy.data.images.load(sc.render.filepath); img.colorspace_settings.name = 'sRGB'
        # pixels come back linear when the colourspace is sRGB: read them raw instead
        img.colorspace_settings.name = 'Non-Color'
        px = np.zeros(rw * rh * 4, np.float32); img.pixels.foreach_get(px)
        tiles.append(np.flipud(px.reshape(rh, rw, 4)).copy())
        bpy.data.images.remove(img)
    for o in hidden: o.hide_render = False
    bpy.data.objects.remove(cam); bpy.data.objects.remove(tmp_ob)
    return W, tiles

def dilate(rgba, it=24):
    # bleed the colours into the transparent texels (no dark fringes in the mipmaps)
    rgb = rgba[..., :3].copy(); a = rgba[..., 3]
    known = a > 0.02
    rgb[~known] = 0
    for _ in range(it):
        if known.all(): break
        acc = np.zeros_like(rgb); cnt = np.zeros(a.shape, np.float32)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)):
            sh = np.roll(np.roll(rgb, dy, 0), dx, 1); sk = np.roll(np.roll(known, dy, 0), dx, 1)
            acc += sh * sk[..., None]; cnt += sk
        new = (~known) & (cnt > 0)
        rgb[new] = acc[new] / cnt[new][:, None]
        known = known | new
    if not known.all(): rgb[~known] = rgb[known].mean(axis=0)
    out = rgba.copy(); out[..., :3] = rgb
    return out

# ---------------------------------------------------------------------------------------------------------------- main
def export(objs, path):
    for o in bpy.data.objects: o.select_set(o in objs)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_image_format='NONE', export_yup=True,
                              export_normals=True, export_tangents=False, export_vertex_color='ACTIVE', export_all_vertex_colors=False,
                              export_active_vertex_color_when_no_material=True, export_materials='EXPORT', export_apply=False)

def main():
    tmp = os.path.join(OUT, ".tmp"); os.makedirs(tmp, exist_ok=True)
    atlas = np.zeros((ATLAS_H, ATLAS_W, 4), np.float32)
    meta = {"tile": [TILE_W, TILE_H], "pad": PAD, "atlas": [ATLAS_W, ATLAS_H], "views": VIEWS, "sink": SINK, "trees": []}
    twig_rgba = twig_texture()
    slot = 0
    for sp, S in SPECIES.items():
        winter = S.get("winter", False)
        cache = {}
        for vi, P in enumerate(S["variants"]):
            name = "%s_%d" % (sp, vi)
            log(name)
            pick = P.get("pick")
            tree = load(os.path.join(SRC, S["src"]), pick)
            twig_img = None
            if winter:
                twig_img = save_png(os.path.join(OUT, "birch_twig.png"), twig_rgba)
                for m in tree.data.materials:
                    if not is_bark(m.name): m.name = "birch_twig"
            b = analyse(tree)
            l0 = variant(b, P, "LOD0", winter)
            lods = [l0] + [make_lod(l0, "LOD%d" % k, LODS[k], P["seed"] * 10 + k) for k in (1, 2)]
            bpy.data.objects.remove(tree)
            W, tiles = render_views(l0, twig_img, tmp, winter)
            for v, t in enumerate(tiles):
                c = slot % (ATLAS_COLS // VIEWS) * VIEWS + v; r = slot // (ATLAS_COLS // VIEWS)
                atlas[r * TILE_H + PAD:(r + 1) * TILE_H - PAD, c * TILE_W + PAD:(c + 1) * TILE_W - PAD] = t
            export(lods, os.path.join(OUT, name + ".glb"))
            meta["trees"].append({"name": name, "species": sp, "slot": slot, "half_width": W, "tris": [tris(o) for o in lods]})
            log("  half width %.3f, triangles %s" % (W, [tris(o) for o in lods]))
            slot += 1
    # dilate per tile so neighbours do not bleed into each other
    for r in range(ATLAS_H // TILE_H):
        for c in range(ATLAS_W // TILE_W):
            t = atlas[r * TILE_H:(r + 1) * TILE_H, c * TILE_W:(c + 1) * TILE_W]
            if t[..., 3].max() > 0: atlas[r * TILE_H:(r + 1) * TILE_H, c * TILE_W:(c + 1) * TILE_W] = dilate(t)
    save_png(os.path.join(OUT, "impostor_atlas.png"), atlas)
    json.dump(meta, open(os.path.join(OUT, "trees.json"), "w"), indent=1)
    import shutil; shutil.rmtree(tmp, ignore_errors=True)
    log("done:", slot, "variants")

main()
