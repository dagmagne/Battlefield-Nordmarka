extends SceneTree
# Adds the game's landmarks and props to res://terrain3d.tscn as a "Landmarks" node: Holmenkollbakken and Midtstubakken, the arena,
# Tryvannstårnet, the chapel, Frognerseteren lodge, the ski lift, Holmenkollbanen, power pylons, lamps, signs and boulders
# (exported by exporter/export.mjs from the game's buildProps, in 256 m tiles). Each tile gets trimesh collision; the game's
# circle colliders (pylon legs, lamps, boulders) become cylinders. Re-running replaces the Landmarks node only.
# usage: godot --headless --path godot-port/project -s res://tools/add_landmarks.gd

func _initialize() -> void:
	_build.call_deferred()

func _build() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://world/props"))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true; mat.roughness = 0.8; mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ResourceSaver.save(mat, "res://world/props/props_mat.tres"); mat = load("res://world/props/props_mat.tres")

	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")
	var old := scene.get_node_or_null("Landmarks")
	if old: scene.remove_child(old); old.free()
	var lm := Node3D.new(); lm.name = "Landmarks"
	scene.add_child(lm); lm.owner = scene

	var src: Node = load("res://data/props.glb").instantiate()
	var tris := 0
	for n in src.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = n
		var mesh: Mesh = mi.mesh.duplicate()
		for i in mesh.get_surface_count(): mesh.surface_set_material(i, mat)
		var name := String(mi.name)
		ResourceSaver.save(mesh, "res://world/props/%s.res" % name)
		var shape := mesh.create_trimesh_shape()
		ResourceSaver.save(shape, "res://world/props/%s_col.res" % name)
		var body := StaticBody3D.new(); body.name = name
		var xf := mi.transform; var p := mi.get_parent()
		while p and p != src: xf = (p as Node3D).transform * xf; p = p.get_parent()
		body.transform = xf
		lm.add_child(body); body.owner = scene
		var m := MeshInstance3D.new(); m.name = "Mesh"; m.mesh = load("res://world/props/%s.res" % name)
		m.visibility_range_end = 2500.0
		body.add_child(m); m.owner = scene
		var cs := CollisionShape3D.new(); cs.name = "Shape"; cs.shape = load("res://world/props/%s_col.res" % name)
		body.add_child(cs); cs.owner = scene
		for i in mesh.get_surface_count(): tris += (mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	src.free()

	var C: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/colliders.json"))
	var cb := StaticBody3D.new(); cb.name = "Colliders"
	lm.add_child(cb); cb.owner = scene
	for i in range(0, C.size(), 3):
		var cs := CollisionShape3D.new(); var cy := CylinderShape3D.new()
		cy.radius = max(0.2, float(C[i + 2])); cy.height = 8.0
		cs.shape = cy
		var x := float(C[i]); var z := float(C[i + 1]); var y: float = t.data.get_height(Vector3(x, 0, z))
		cs.position = Vector3(x, (0.0 if is_nan(y) else y) + 3.0, z)
		cb.add_child(cs); cs.owner = scene
	print("landmarks: %d tiles, %d triangles, %d circle colliders" % [lm.get_child_count() - 1, tris, C.size() / 3])

	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
