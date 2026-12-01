extends SceneTree
# Puts realistic Sketchfab trees in as the close-up LOD of the Terrain3D tree assets, with the game's own trees as the far LODs.
# The model is normalised to unit height (the instance transforms scale every tree by its own height), its textured materials kept.
# Only the mesh assets in terrain3d.tscn change: the tree instances, the terrain and the houses stay as they are.
# usage: godot --headless --path godot-port/project -s res://tools/realistic_trees.gd
# Credits (CC-BY 4.0): "Spruce" by evolveduk, https://sketchfab.com/3d-models/spruce-a50a5df3164246a5af97992cec33a143

#   "Birch tree" by evolveduk, https://sketchfab.com/3d-models/birch-tree-aa842dffd9654d33b8b91170ce83c172
#   "Scots Pine Trees Set" by Maksim Batyrev (c3posw01), https://sketchfab.com/3d-models/scots-pine-trees-set-422b961ff3d14e7baa7e9077572b2247

# asset id -> [species, realistic model, node-name prefix that picks one tree out of a set ("" = whole model)]
# Pine uses three trees of the set: assets 1, 3 and 4, and the pine instances are split between them.
const MODELS := {
	0: ["spruce", "res://world/sketchfab/spruce_evolveduk.glb", ""],
	1: ["pine", "res://world/sketchfab/scots_pine_set/scene.gltf", "7_"],
	3: ["pine", "res://world/sketchfab/scots_pine_set/scene.gltf", "3_"],
	4: ["pine", "res://world/sketchfab/scots_pine_set/scene.gltf", "9_"],
	2: ["birch", "res://world/sketchfab/birch_evolveduk/scene.gltf", ""],
}
const SPLIT := {1: [1, 3, 4]} # game species -> assets its instances are spread over
# LODs: realistic, realistic simplified to ~30 % and ~8 % (meshoptimizer via ImporterMesh), then the game's generic tree far out
const RANGES := [90.0, 260.0, 650.0, 1500.0, 3200.0]
const SIMPLIFY := [0.3, 0.08]

func _initialize() -> void:
	_build.call_deferred()

func _meshes(path: String) -> Dictionary:
	var root: Node = load(path).instantiate()
	var m := {}
	var stack: Array = [root]
	while stack.size():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D: m[String(n.name)] = n
		stack.append_array(n.get_children())
	return m

# all MeshInstance3D of a model merged into one ArrayMesh in model space, scaled to unit height, base at y = 0
func _picked(n: Node, root: Node, prefix: String) -> bool:
	if prefix == "": return not String(n.name).begins_with("Box")
	while n and n != root:
		if String(n.name).begins_with(prefix): return true
		n = n.get_parent()
	return false

# alpha-blended leaves sort badly in a dense forest and cost more: use alpha scissor, both sides
func _cutout(m: Material) -> Material:
	if not m is BaseMaterial3D: return m
	var c: BaseMaterial3D = m.duplicate()
	if c.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		# low threshold + alpha to coverage: needles stay visible at a distance (mipmapped alpha otherwise fades them to bare poles)
		c.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR; c.alpha_scissor_threshold = 0.15
		c.alpha_antialiasing_mode = BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE
		c.cull_mode = BaseMaterial3D.CULL_DISABLED
	return c

func _unit_mesh(path: String, prefix: String) -> ArrayMesh:
	var root: Node3D = load(path).instantiate()
	get_root().add_child(root)
	var parts := []
	var lo := INF; var hi := -INF
	var stack: Array = [root]
	while stack.size():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not n is MeshInstance3D or not _picked(n, root, prefix): continue
		var xf: Transform3D = root.global_transform.affine_inverse() * n.global_transform
		var aabb: AABB = xf * n.mesh.get_aabb()
		lo = min(lo, aabb.position.y); hi = max(hi, aabb.end.y)
		parts.append([n.mesh, xf])
	var s := 1.0 / (hi - lo)
	# the trunk base (mean x, z of everything in the lowest 3 % of the height) goes to the origin: trees from a set stand off-centre
	var bx := 0.0; var bz := 0.0; var bn := 0
	for p in parts:
		var mesh: Mesh = p[0]
		for si in mesh.get_surface_count():
			for q in mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
				var w: Vector3 = p[1] * q
				if w.y < lo + 0.03 * (hi - lo): bx += w.x; bz += w.z; bn += 1
	bx /= max(bn, 1); bz /= max(bn, 1)
	var out := ArrayMesh.new()
	for p in parts:
		var mesh: Mesh = p[0]; var xf: Transform3D = Transform3D(Basis().scaled(Vector3(s, s, s)), Vector3(-bx * s, -lo * s - 0.015, -bz * s)) * p[1] # 1.5 % sunk: no gap on slopes
		for si in mesh.get_surface_count():
			var st := SurfaceTool.new()
			st.create_from(mesh, si)
			var am := st.commit()
			var arr := am.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i in v.size(): v[i] = xf * v[i]
			arr[Mesh.ARRAY_VERTEX] = v
			if arr[Mesh.ARRAY_NORMAL] != null:
				var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				for i in nn.size(): nn[i] = (xf.basis * nn[i]).normalized()
				arr[Mesh.ARRAY_NORMAL] = nn
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			out.surface_set_material(out.get_surface_count() - 1, _cutout(mesh.surface_get_material(si)))
	root.queue_free()
	print("  %s %s: %.1f units tall, base offset %.2f, %.2f, %d surfaces" % [path, prefix, hi - lo, bx * s, bz * s, out.get_surface_count()])
	return out

# simplified copies of a mesh (same vertices and materials, fewer triangles), one per SIMPLIFY ratio
func _simplified(m: ArrayMesh) -> Array:
	var im := ImporterMesh.new()
	for si in m.get_surface_count(): im.add_surface(Mesh.PRIMITIVE_TRIANGLES, m.surface_get_arrays(si), [], {}, m.surface_get_material(si))
	im.generate_lods(60.0, 25.0, [])
	var outs := []
	for r in SIMPLIFY:
		var o := ArrayMesh.new(); var tri := 0
		for si in m.get_surface_count():
			var arr := m.surface_get_arrays(si)
			var full: int = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
			var best: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var mt = m.surface_get_material(si)
			if mt is BaseMaterial3D and mt.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				# leaf and needle cards do not survive edge collapse: keep every n-th card (two triangles) instead
				var keep := PackedInt32Array(); var stride := 2 if r > 0.15 else 4
				for q in range(0, best.size() - 5, 6):
					if (q / 6) % stride == 0: keep.append_array(best.slice(q, q + 6))
				arr[Mesh.ARRAY_INDEX] = keep; tri += keep.size() / 3
				o.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr); o.surface_set_material(si, mt)
				continue
			for l in im.get_surface_lod_count(si):
				var idx := im.get_surface_lod_indices(si, l)
				if idx.size() >= 3 and abs(float(idx.size()) / full - r) < abs(float(best.size()) / full - r): best = idx
			arr[Mesh.ARRAY_INDEX] = best; tri += best.size() / 3
			o.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			o.surface_set_material(si, m.surface_get_material(si))
		print("    simplified %.0f %%: %d triangles" % [r * 100, tri])
		outs.append(o)
	return outs

func _with_mat(mesh: Mesh, mat: Material) -> Mesh:
	var m: Mesh = mesh.duplicate()
	for i in m.get_surface_count(): m.surface_set_material(i, mat)
	return m

func _build() -> void:
	var g := _meshes("res://data/trees.glb")
	var vmat: Material = load("res://world/tree_mat.tres")
	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")
	for id in MODELS:
		var sp: String = MODELS[id][0]
		var real := _unit_mesh(MODELS[id][1], MODELS[id][2])
		var lods: Array = [real] + _simplified(real) + [g.generic2.mesh, g.generic3.mesh]
		var s := Node3D.new(); s.name = sp
		for k in lods.size():
			var mi := MeshInstance3D.new(); mi.name = "LOD%d" % k
			mi.mesh = lods[k] if k <= SIMPLIFY.size() else _with_mat(lods[k], vmat)
			s.add_child(mi); mi.owner = s
		var ps := PackedScene.new(); ps.pack(s)
		var path := "res://world/tree_%s_real_%d.tscn" % [sp, id]
		ResourceSaver.save(ps, path)
		var ma: Terrain3DMeshAsset = t.assets.get_mesh_asset(id)
		if ma == null:
			ma = Terrain3DMeshAsset.new(); ma.name = "%s %d" % [sp.capitalize(), id]; t.assets.set_mesh_asset(id, ma)
		ma.material_override = null # the realistic LOD brings its own textured materials; the game LODs carry the vertex-colour one
		ma.scene_file = load(path)
		for k in RANGES.size(): ma.set_lod_range(k, RANGES[k])
		ma.last_lod = RANGES.size() - 1; ma.last_shadow_lod = 1; ma.shadow_impostor = 0
		print("  asset %d %s: %d LODs, instances %d" % [id, sp, ma.get_lod_count(), ma.get_instance_count()])
	# spread the instances of a species over its variants (deterministic per tree)
	var d := FileAccess.get_file_as_bytes("res://data/trees.f32").to_float32_array()
	for sp_id in SPLIT:
		var ids: Array = SPLIT[sp_id]
		var xf := []; for i in ids: xf.append([]); t.get_instancer().clear_by_mesh(i)
		for i in d.size() / 8:
			var o := i * 8
			if int(d[o + 5]) != sp_id: continue
			var ht: float = d[o + 3]; var sx: float = ht * d[o + 7]
			var b := Basis(Vector3.UP, d[o + 4]).scaled_local(Vector3(sx, ht, sx))
			xf[int(abs(d[o] * 13.7 + d[o + 2] * 7.1)) % ids.size()].append(Transform3D(b, Vector3(d[o], d[o + 1], d[o + 2])))
		for k in ids.size():
			var arr: Array[Transform3D] = []; arr.assign(xf[k])
			t.get_instancer().add_transforms(ids[k], arr, PackedColorArray(), true)
			print("  asset %d: %d instances" % [ids[k], arr.size()])
	t.data.save_directory(t.data_directory)
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
