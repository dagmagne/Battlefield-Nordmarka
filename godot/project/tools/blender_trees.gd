extends SceneTree
# Puts the tree variants built in Blender (godot/tools/blender/build_trees.py -> res://world/trees/*.glb) into terrain3d.tscn:
#  - one Terrain3D mesh asset per variant (LOD0-2 as res://world/trees/<name>.scn, textures shared with the Sketchfab originals)
#  - the trees already in the instancer are kept where they are (also painted or erased ones) and spread over the variants of their species
#  - a "FarTrees" node (world/trees/far_trees.gd) draws everything beyond the last LOD as crossed impostor cards
# Run `godot --headless --path godot/project --import` first when the glb files are new, then
# usage: godot --headless --path godot/project -s res://tools/blender_trees.gd
# Credits (CC-BY 4.0): "Spruce" and "Birch tree" by evolveduk, "Scots Pine Trees Set" by Maksim Batyrev (c3posw01); links in README.md

const DIR := "res://world/trees/"
const SRC := {
	"spruce": "res://world/sketchfab/spruce_evolveduk.glb",
	"pine": "res://world/sketchfab/scots_pine_set/scene.gltf",
	"birch": "res://world/sketchfab/birch_evolveduk/scene.gltf",
}
const SNOWY := {"birch": 1.0}         # species whose bark gets the snow shader, and how much
const RANGES := [80.0, 180.0, 340.0]  # LOD0, LOD1, LOD2 (the instancer switches per 32 m cell)
const FAR_START := 310.0              # impostor cards from here (per tree): must be at least ~25 m less than the last range

func _initialize() -> void:
	_build.call_deferred()

func _mesh_nodes(path: String) -> Array:
	var root: Node = load(path).instantiate()
	var out := []
	var stack: Array = [root]
	while stack.size():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D: out.append(n)
		stack.append_array(n.get_children())
	return out

# the Sketchfab material with alpha scissor instead of blending, and the vertex colours (variant tint) multiplied in
func _material(sp: String, mname: String, src: Dictionary) -> Material:
	var path := DIR + "mat_%s_%s.tres" % [sp, mname.to_snake_case()]
	var m: BaseMaterial3D
	if false: pass
	elif mname == "birch_twig":
		m = StandardMaterial3D.new(); m.albedo_texture = load(DIR + "birch_twig.png"); m.roughness = 0.9
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	elif src.has(mname): m = src[mname].duplicate()
	else:
		push_warning("no source material " + mname); m = StandardMaterial3D.new()
	if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		# low threshold + alpha to coverage: needles stay visible at a distance (mipmapped alpha otherwise fades them to bare poles)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR; m.alpha_scissor_threshold = 0.15
		m.alpha_antialiasing_mode = BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		if mname == "birch_twig": m.alpha_scissor_threshold = 0.2 # bare twigs should thin out with distance, not clump
	m.vertex_color_use_as_albedo = true
	m.resource_name = mname
	if SNOWY.has(sp) and m.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
		# bark with snow on the upward sides (world/trees/snow_bark.gdshader); `snow` = 0 in the .tres switches it off
		var sm := ShaderMaterial.new(); sm.shader = load(DIR + "snow_bark.gdshader"); sm.resource_name = mname
		sm.set_shader_parameter("albedo_tex", m.albedo_texture); sm.set_shader_parameter("normal_tex", m.normal_texture)
		sm.set_shader_parameter("snow", SNOWY[sp])
		ResourceSaver.save(sm, path)
		return load(path)
	ResourceSaver.save(m, path)
	return load(path)

func _build() -> void:
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + "trees.json"))
	var packed: PackedScene = load("res://terrain3d.tscn")
	if packed == null: # e.g. a material or tree scene it refers to was deleted by hand
		push_error("terrain3d.tscn does not load: nothing changed"); quit(1); return
	var scene: Node3D = packed.instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")

	# ---- the trees that are in the instancer now, by species (asset names start with the species) ----
	var have := {"spruce": [], "pine": [], "birch": []}
	var old_species := {}
	for id in t.assets.get_mesh_count():
		var ma = t.assets.get_mesh_asset(id)
		if ma == null: continue
		for sp in have:
			if String(ma.name).to_lower().begins_with(sp): old_species[id] = sp
	for region in t.data.get_regions_active():
		var o: Vector3 = Vector3(region.location.x, 0, region.location.y) * float(region.region_size) * float(region.vertex_spacing)
		var inst: Dictionary = region.instances
		for id in inst:
			if not old_species.has(id): continue
			var list: Array = have[old_species[id]]
			for cell in inst[id]:
				for xf: Transform3D in inst[id][cell][0]: list.append(Transform3D(xf.basis, xf.origin + o))
	for sp in have: print("  in the instancer: %d %s" % [have[sp].size(), sp])
	for id in old_species: t.get_instancer().clear_by_mesh(id)

	# ---- one mesh asset per variant ----
	var ids := {"spruce": [], "pine": [], "birch": []}
	var mats := {}
	var id := 0
	for tr in meta.trees:
		var sp: String = tr.species
		if not mats.has(sp):
			var src := {}
			for n in _mesh_nodes(SRC[sp]):
				for si in n.mesh.get_surface_count():
					var m: Material = n.mesh.surface_get_material(si)
					if m: src[m.resource_name] = m
			mats[sp] = [src, {}]
		var s := Node3D.new(); s.name = tr.name
		var lods := {}
		for n in _mesh_nodes(DIR + tr.name + ".glb"): lods[String(n.name)] = n.mesh
		for k in RANGES.size():
			var im: Mesh = lods["LOD%d" % k]
			var am := ArrayMesh.new()
			for si in im.get_surface_count():
				am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, im.surface_get_arrays(si))
				var mname: String = im.surface_get_material(si).resource_name
				if not mats[sp][1].has(mname): mats[sp][1][mname] = _material(sp, mname, mats[sp][0])
				am.surface_set_material(si, mats[sp][1][mname])
			var mi := MeshInstance3D.new(); mi.name = "LOD%d" % k; mi.mesh = am
			s.add_child(mi); mi.owner = s
		var ps := PackedScene.new(); ps.pack(s); s.free()
		var path: String = DIR + tr.name + ".scn"
		ResourceSaver.save(ps, path)
		var ma := Terrain3DMeshAsset.new()
		ma.name = "%s %d" % [sp.capitalize(), ids[sp].size() + 1]
		t.assets.set_mesh_asset(id, ma)
		ma.scene_file = load(path)
		ma.material_override = null
		ma.height_offset = 0.0
		for k in RANGES.size(): ma.set_lod_range(k, RANGES[k])
		ma.last_lod = RANGES.size() - 1; ma.last_shadow_lod = RANGES.size() - 1; ma.shadow_impostor = 0; ma.fade_margin = 0.0
		ids[sp].append(id)
		print("  asset %d %s: %d LODs, triangles %s" % [id, ma.name, ma.get_lod_count(), str(tr.tris)])
		id += 1
	while t.assets.get_mesh_count() > id: # leftovers from an earlier set-up
		var l: Array = t.assets.mesh_list; l.resize(id); t.assets.mesh_list = l

	# ---- spread the trees over the variants of their species (deterministic per tree) ----
	for sp in have:
		var n: int = ids[sp].size()
		var xf := []; for i in n: xf.append([])
		for x: Transform3D in have[sp]: xf[int(abs(x.origin.x * 13.7 + x.origin.z * 7.1 + x.origin.y * 3.3)) % n].append(x)
		for k in n:
			var arr: Array[Transform3D] = []; arr.assign(xf[k])
			t.get_instancer().add_transforms(ids[sp][k], arr, PackedColorArray(), true)
			print("  asset %d: %d trees" % [ids[sp][k], arr.size()])

	# ---- far trees ----
	var old := scene.get_node_or_null("FarTrees")
	if old: scene.remove_child(old); old.free()
	var far := Node3D.new(); far.name = "FarTrees"; far.set_script(load(DIR + "far_trees.gd"))
	scene.add_child(far); far.owner = scene
	far.start_distance = FAR_START
	for c in far.get_children(): c.owner = null
	scene.remove_child(cam); cam.free()

	t.data.save_directory(t.data_directory)
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
