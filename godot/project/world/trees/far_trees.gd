@tool
extends Node3D
# The forest beyond the reach of the Terrain3D instancer: every tree the instancer holds is drawn as three crossed cards from the
# impostor atlas, in one MultiMesh per ground tile (all species and variants together, so a few hundred draw calls for the whole map).
# The cards switch on per tree at `start_distance`; the instancer's last LOD must reach a little further than that (see tools/blender_trees.gd).
# Built when the scene loads; press "Rebuild" after painting or erasing trees in the editor.

@export var terrain_path: NodePath = ^"../Terrain3D"
@export var start_distance := 270.0:
	set(v): start_distance = v; if _mat: _mat.set_shader_parameter("near_start", v)
@export var tile_size := 256.0
@export var far_distance := 3600.0
@export_tool_button("Rebuild") var _rebuild_button = rebuild

var _mat: ShaderMaterial
var build_ms := 0

func _ready() -> void:
	rebuild.call_deferred()

func _card_mesh(meta: Dictionary) -> ArrayMesh:
	var v := PackedVector3Array(); var n := PackedVector3Array(); var uv := PackedVector2Array(); var uv2 := PackedVector2Array(); var idx := PackedInt32Array()
	for k in int(meta.views):
		var a := deg_to_rad(60.0 * k)
		var r := Vector3(-sin(a), 0, -cos(a)) # the camera's right vector for that view, in Godot axes
		for c in [[-1.0, -0.02, 0.0, 1.0], [1.0, -0.02, 1.0, 1.0], [1.0, 1.02, 1.0, 0.0], [-1.0, 1.02, 0.0, 0.0]]:
			v.append(r * c[0] + Vector3(0, c[1], 0))
			n.append((r * c[0] * 0.55 + Vector3(0, 0.85, 0)).normalized())
			uv.append(Vector2(c[2], c[3])); uv2.append(Vector2(k, 0))
		idx.append_array([k * 4, k * 4 + 1, k * 4 + 2, k * 4, k * 4 + 2, k * 4 + 3])
	var arr := []; arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v; arr[Mesh.ARRAY_NORMAL] = n; arr[Mesh.ARRAY_TEX_UV] = uv; arr[Mesh.ARRAY_TEX_UV2] = uv2; arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new(); m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.surface_set_material(0, _mat)
	return m

func rebuild() -> void:
	var t0 := Time.get_ticks_msec()
	for c in get_children(): c.queue_free()
	var t := get_node_or_null(terrain_path)
	if t == null or t.data == null or t.assets == null: return
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://world/trees/trees.json"))
	var by_name := {}
	for tr in meta.trees: by_name[tr.name] = tr
	if _mat == null:
		_mat = ShaderMaterial.new(); _mat.shader = load("res://world/trees/far_trees.gdshader")
		_mat.set_shader_parameter("atlas", load("res://world/trees/impostor_atlas.png"))
		_mat.set_shader_parameter("atlas_size", Vector2(meta.atlas[0], meta.atlas[1]))
		_mat.set_shader_parameter("tile", Vector2(meta.tile[0], meta.tile[1])); _mat.set_shader_parameter("pad", float(meta.pad))
	_mat.set_shader_parameter("near_start", start_distance)
	var mesh := _card_mesh(meta)
	# mesh asset id -> [atlas column, atlas row, half width] (assets that are not one of the baked trees are skipped)
	var per_row := int(meta.atlas[0]) / int(meta.tile[0]) / int(meta.views)
	var card := {}
	for id in t.assets.get_mesh_count():
		var ma = t.assets.get_mesh_asset(id)
		if ma == null or ma.scene_file == null: continue
		var tr = by_name.get(ma.scene_file.resource_path.get_file().get_basename())
		if tr: card[id] = [float(int(tr.slot) % per_row * int(meta.views)), float(int(tr.slot) / per_row), float(tr.half_width)]
	var tiles := {} # Vector2i -> PackedFloat32Array (12 transform + 4 custom floats per tree)
	var total := 0
	for region in t.data.get_regions_active():
		var o: Vector3 = Vector3(region.location.x, 0, region.location.y) * float(region.region_size) * float(region.vertex_spacing)
		var inst: Dictionary = region.instances
		for id in inst:
			if not card.has(id): continue
			var cd: Array = card[id]
			var cells: Dictionary = inst[id]
			for cell in cells:
				var xfs: Array = cells[cell][0]
				if xfs.is_empty(): continue
				var first: Transform3D = xfs[0]
				var key := Vector2i(floori((first.origin.x + o.x) / tile_size), floori((first.origin.z + o.z) / tile_size))
				var buf: PackedFloat32Array = tiles.get(key, PackedFloat32Array())
				var p := buf.size()
				buf.resize(p + xfs.size() * 16)
				for xf: Transform3D in xfs:
					var b := xf.basis; var q := xf.origin + o
					buf[p] = b.x.x; buf[p + 1] = b.y.x; buf[p + 2] = b.z.x; buf[p + 3] = q.x
					buf[p + 4] = b.x.y; buf[p + 5] = b.y.y; buf[p + 6] = b.z.y; buf[p + 7] = q.y
					buf[p + 8] = b.x.z; buf[p + 9] = b.y.z; buf[p + 10] = b.z.z; buf[p + 11] = q.z
					buf[p + 12] = cd[0]; buf[p + 13] = cd[1]; buf[p + 14] = cd[2]; buf[p + 15] = 0.86 + 0.28 * fposmod(q.x * 0.731 + q.z * 0.387, 1.0)
					p += 16
				tiles[key] = buf
				total += xfs.size()
	for key in tiles:
		var buf: PackedFloat32Array = tiles[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D; mm.use_custom_data = true; mm.mesh = mesh
		mm.instance_count = buf.size() / 16; mm.buffer = buf
		var mi := MultiMeshInstance3D.new(); mi.multimesh = mm; mi.name = "Far_%d_%d" % [key.x, key.y]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = far_distance
		add_child(mi)
	build_ms = Time.get_ticks_msec() - t0
	print("FarTrees: %d trees in %d tiles, %d ms" % [total, tiles.size(), build_ms])
