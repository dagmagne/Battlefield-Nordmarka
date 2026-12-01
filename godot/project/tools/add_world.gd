extends SceneTree
# Adds the forest and the houses to res://terrain3d.tscn without touching the terrain itself (sculpting and painting are kept):
#  - trees: Terrain3D instancer, mesh assets 0 spruce, 1 pine, 2 birch (LOD scenes in res://world/tree_*.tscn); instances live in the
#    region files and follow the ground when you sculpt; paint more or erase with the instancer tool in the editor
#  - houses: a "Houses" node with one res://world/house.gd StaticBody3D per house (move, rotate, resize in the inspector)
# Re-running replaces all trees and houses with the exported ones.
# usage: godot --headless --path godot-port/project -s res://tools/add_world.gd

const LODS := [220.0, 650.0, 1500.0, 3200.0]

func _initialize() -> void:
	_build.call_deferred()

func _tree_scenes() -> Array:
	var root: Node = load("res://data/trees.glb").instantiate()
	var m := {}
	var stack: Array = [root]
	while stack.size():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D: m[String(n.name)] = n.mesh
		stack.append_array(n.get_children())
	root.free()
	var out := []
	for sp in ["spruce", "pine", "birch"]:
		var s := Node3D.new(); s.name = sp
		var lods := [m[sp + "0"], m[sp + "1"], m.generic2, m.generic3]
		for k in 4:
			var mi := MeshInstance3D.new(); mi.name = "LOD%d" % k; mi.mesh = lods[k]
			s.add_child(mi); mi.owner = s
		var ps := PackedScene.new(); ps.pack(s); s.free()
		var path := "res://world/tree_%s.tscn" % sp
		ResourceSaver.save(ps, path)
		out.append(load(path))
	return out

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")

	# ---- trees ----
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true; mat.cull_mode = BaseMaterial3D.CULL_DISABLED; mat.roughness = 0.9
	ResourceSaver.save(mat, "res://world/tree_mat.tres"); mat = load("res://world/tree_mat.tres")
	var scenes := _tree_scenes()
	var names := ["Spruce", "Pine", "Birch"]
	for sp in 3:
		var ma := Terrain3DMeshAsset.new()
		ma.name = names[sp]
		ma.scene_file = scenes[sp]
		ma.material_override = mat
		ma.height_offset = 0.0
		for k in 4: ma.set_lod_range(k, LODS[k])
		ma.last_lod = 3; ma.last_shadow_lod = 0; ma.fade_margin = 0.0
		t.assets.set_mesh_asset(sp, ma)
		t.get_instancer().clear_by_mesh(sp)
	var d := FileAccess.get_file_as_bytes("res://data/trees.f32").to_float32_array()
	var xf := [[], [], []]
	for i in d.size() / 8:
		var o := i * 8
		var ht: float = d[o + 3]; var sx: float = ht * d[o + 7]
		var b := Basis(Vector3.UP, d[o + 4]).scaled_local(Vector3(sx, ht, sx))
		xf[clampi(int(d[o + 5]), 0, 2)].append(Transform3D(b, Vector3(d[o], d[o + 1], d[o + 2])))
	for sp in 3:
		var arr: Array[Transform3D] = []; arr.assign(xf[sp])
		t.get_instancer().add_transforms(sp, arr, PackedColorArray(), true)
		print("%s: %d trees" % [names[sp], arr.size()])

	# ---- houses ----
	var old := scene.get_node_or_null("Houses")
	if old: scene.remove_child(old); old.free()
	var hs := Node3D.new(); hs.name = "Houses"; hs.set_script(load("res://world/houses.gd"))
	scene.add_child(hs); hs.owner = scene
	var L: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	var HS = load("res://world/house.gd")
	for i in L.size():
		var B: Dictionary = L[i]
		var h := StaticBody3D.new(); h.set_script(HS); h.name = "House%04d" % i
		h.width = B.w; h.depth = B.d
		h.eave = B.eave if B.eave > 0.0 else 5.5
		h.rise = B.rise if (B.rise > 0.0 or B.flat) else 2.5
		h.colour = int(abs(hash(i))) % 5
		h.position = Vector3(B.x, B.y, B.z); h.rotation.y = -float(B.yaw)
		hs.add_child(h); h.owner = scene
	# the generated children are rebuilt by house.gd at load: do not store them in the scene
	for h in hs.get_children():
		for c in h.get_children(): c.owner = null
	print("houses: ", L.size())

	t.data.save_directory(t.data_directory)
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"), "  in ", Time.get_ticks_msec() - t0, " ms")
	quit()
