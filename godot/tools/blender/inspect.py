import bpy, sys, bmesh
from collections import Counter
for path in sys.argv[sys.argv.index("--")+1:]:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    print("=====", path)
    for o in bpy.data.objects:
        if o.type != 'MESH':
            print("  node", o.name, o.type, "parent", o.parent.name if o.parent else None); continue
        me = o.data
        me.calc_loop_triangles()
        bm = bmesh.new(); bm.from_mesh(me)
        # islands
        seen=set(); isl=0
        for v in bm.verts:
            if v.index in seen: continue
            isl+=1; st=[v]
            seen.add(v.index)
            while st:
                a=st.pop()
                for e in a.link_edges:
                    b=e.other_vert(a)
                    if b.index not in seen: seen.add(b.index); st.append(b)
        bm.free()
        d = o.dimensions
        print("  mesh %-40s parent=%-25s tris=%6d verts=%6d islands=%5d dims=%.1f,%.1f,%.1f mats=%s attrs=%s" % (o.name, o.parent.name if o.parent else None, len(me.loop_triangles), len(me.vertices), isl, d.x,d.y,d.z, [m.name for m in me.materials], [a.name for a in me.color_attributes]))
    for m in bpy.data.materials:
        print("  mat", m.name, m.blend_method if hasattr(m,'blend_method') else '', [ (n.image.name, n.image.size[:]) for n in m.node_tree.nodes if n.type=='TEX_IMAGE' and n.image])
