extends SceneTree
# Plowed roads and parking lots as clear asphalt on the Terrain3D terrain. The exported material raster (data/mat.rgba8, G channel:
# distance to the asphalt edge, 170/255 = the edge, rising inwards, a 6 m ramp outside) decides where: inside the edge the ground gets
# texture 2 (asphalt) with the auto shader off, a ~1.5 m band at the edge blends in packed snow, and just outside a low plowed snowbank
# (up to 0.35 m) is added to the height. Ski trails are not in the raster and stay as they are.
# Changes the control, colour and height maps of the existing terrain (sculpting elsewhere is kept); running it twice adds the banks twice,
# so it remembers in terrain3d.tscn metadata that it has been applied.
# usage: godot --headless --path godot/project -s res://tools/roads.gd

const SIZE := 1024 # must match the other terrain textures (Terrain3D builds one texture array)

func _initialize() -> void:
	_build.call_deferred()

func _asphalt() -> Terrain3DTextureAsset:
	var n := FastNoiseLite.new(); n.seed = 5; n.frequency = 0.05; n.fractal_octaves = 5
	var g: Image = n.get_seamless_image(SIZE, SIZE, false, false, 0.15, true); g.convert(Image.FORMAT_L8)
	var n2 := FastNoiseLite.new(); n2.seed = 9; n2.frequency = 0.004; n2.fractal_octaves = 3
	var w: Image = n2.get_seamless_image(SIZE, SIZE, false, false, 0.15, true); w.convert(Image.FORMAT_L8)
	var alb := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var nrm := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var gd := g.get_data(); var wd := w.get_data()
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			var grain := gd[i] / 255.0; var wear := wd[i] / 255.0
			var v := 0.27 + 0.04 * grain + 0.035 * smoothstep(0.5, 0.85, wear) # winter asphalt: grey from salt and dust, fine grain, faint worn patches
			alb.set_pixel(x, y, Color(v, v, v * 1.03, 0.25 + 0.2 * grain)) # low height: snow overlay settles on top at the edges
			var hx := (gd[y * SIZE + (x + 1) % SIZE] - gd[y * SIZE + (x + SIZE - 1) % SIZE]) / 255.0
			var hy := (gd[((y + 1) % SIZE) * SIZE + x] - gd[((y + SIZE - 1) % SIZE) * SIZE + x]) / 255.0
			var nv := Vector3(-hx * 1.2, -hy * 1.2, 1.0).normalized()
			nrm.set_pixel(x, y, Color(nv.x * 0.5 + 0.5, nv.y * 0.5 + 0.5, nv.z * 0.5 + 0.5, 0.55 + 0.25 * wear))
	alb.generate_mipmaps(); nrm.generate_mipmaps()
	ResourceSaver.save(ImageTexture.create_from_image(alb), "res://terrain_tex/asphalt_albedo.res")
	ResourceSaver.save(ImageTexture.create_from_image(nrm), "res://terrain_tex/asphalt_normal.res")
	var ta := Terrain3DTextureAsset.new(); ta.name = "asphalt"
	ta.albedo_texture = load("res://terrain_tex/asphalt_albedo.res"); ta.normal_texture = load("res://terrain_tex/asphalt_normal.res")
	ta.uv_scale = 0.25; ta.detiling_rotation = 0.3; ta.detiling_shift = 0.5
	return ta

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")
	t.assets.set_texture_asset(2, _asphalt())
	var W: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world.json"))
	var hn: int = W.hn; var tex: float = W.tex; var half: float = W.half
	var m := FileAccess.get_file_as_bytes("res://data/mat.rgba8")
	var banks := not t.has_meta("road_banks")
	var d = t.data
	var na := 0; var ne := 0; var nb := 0
	for j in hn:
		for i in hn:
			var g := m[(j * hn + i) * 4 + 1]
			if g < 110: continue
			var p := Vector3((i + 0.5) * tex - half, 0.0, (j + 0.5) * tex - half)
			if g >= 166:
				d.set_control_auto(p, false); d.set_control_base_id(p, 2); d.set_control_overlay_id(p, 0)
				d.set_control_blend(p, clamp((184.0 - g) / 18.0, 0.0, 1.0) * 0.85) # packed snow over the last ~1.5 m
				var c: Color = d.get_color(p); d.set_color(p, Color(1, 1, 1, c.a)) # undo the old grey road tint
				if g >= 184: na += 1
				else: ne += 1
			elif banks:
				# plowed snowbank: a smooth hump peaking ~2.5 m outside the edge (g ~ 150), gone by 6 m
				var k: float = 1.0 - absf(g - 148.0) / 38.0
				if k > 0.0:
					var h: float = d.get_height(p)
					if not is_nan(h): d.set_height(p, h + 0.35 * k * k * (3.0 - 2.0 * k)); nb += 1
	if banks: t.set_meta("road_banks", true)
	d.update_maps(Terrain3DRegion.TYPE_MAX, true, false)
	d.save_directory(t.data_directory)
	print("asphalt %d texels, edge %d, bank %d (banks %s) in %d ms" % [na, ne, nb, banks, Time.get_ticks_msec() - t0])
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
