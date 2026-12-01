extends SceneTree
# Roads as ribbon meshes instead of terrain paint: smooth edges, wheel tracks, a snow crown and plowed shoulders (world/roads/road.gdshader).
# Each road from data/roads.json (centre line every ~2 m, half width, OSM class) becomes a strip 7 vertices across, out to 1.35 × the
# half width, draped on the Terrain3D surface; strips are merged into 512 m tiles under a "Roads" node in terrain3d.tscn.
# The terrain under them goes back to the auto shader (snow); parking lots (in the material raster but not on a road line) get texture 3,
# light packed snow, so their 2 m steps do not show. The plowed snowbanks from tools/roads.gd stay.
# Re-run after sculpting near roads (the strips are draped on the height at build time).
# usage: godot --headless --path godot/project -s res://tools/road_mesh.gd

const ACROSS := [-1.3, -1.08, -0.6, 0.0, 0.6, 1.08, 1.3]
const SINK := 0.22 # the outermost shoulder vertices sit this far under the terrain: the strip's edge is where it dips under the snow
const PAD_RING := [0.0, 0.4, 0.75, 1.0]
const PAD_SEG := 28
const TILE := 512.0

func _initialize() -> void:
	_build.call_deferred()

func _packed_snow_tex() -> Terrain3DTextureAsset:
	var S := 1024 # same size as the other terrain textures
	var n := FastNoiseLite.new(); n.seed = 31; n.frequency = 0.006; n.fractal_octaves = 5
	var a: Image = n.get_seamless_image(S, S, false, false, 0.15, true); a.convert(Image.FORMAT_L8)
	var n2 := FastNoiseLite.new(); n2.seed = 37; n2.frequency = 0.05; n2.fractal_octaves = 3
	var b: Image = n2.get_seamless_image(S, S, false, false, 0.15, true); b.convert(Image.FORMAT_L8)
	var ad := a.get_data(); var bd := b.get_data()
	var alb := Image.create_empty(S, S, false, Image.FORMAT_RGBA8)
	var nrm := Image.create_empty(S, S, false, Image.FORMAT_RGBA8)
	for y in S:
		for x in S:
			var i := y * S + x
			var v := 0.74 + 0.1 * ad[i] / 255.0 + 0.04 * bd[i] / 255.0
			alb.set_pixel(x, y, Color(v, v + 0.01, v + 0.04, 0.5))
			var hx := (bd[y * S + (x + 1) % S] - bd[y * S + (x + S - 1) % S]) / 255.0
			var hy := (bd[((y + 1) % S) * S + x] - bd[((y + S - 1) % S) * S + x]) / 255.0
			var nv := Vector3(-hx * 2.0, -hy * 2.0, 1.0).normalized()
			nrm.set_pixel(x, y, Color(nv.x * 0.5 + 0.5, nv.y * 0.5 + 0.5, nv.z * 0.5 + 0.5, 0.7))
	alb.generate_mipmaps(); nrm.generate_mipmaps()
	ResourceSaver.save(ImageTexture.create_from_image(alb), "res://terrain_tex/packed_albedo.res")
	ResourceSaver.save(ImageTexture.create_from_image(nrm), "res://terrain_tex/packed_normal.res")
	var ta := Terrain3DTextureAsset.new(); ta.name = "packed snow"
	ta.albedo_texture = load("res://terrain_tex/packed_albedo.res"); ta.normal_texture = load("res://terrain_tex/packed_normal.res")
	ta.uv_scale = 0.1; ta.detiling_rotation = 0.6; ta.detiling_shift = 0.5
	return ta

func _noise_tex(seed: int, freq: float, path: String) -> Texture2D:
	var n := FastNoiseLite.new(); n.seed = seed; n.frequency = freq; n.fractal_octaves = 4
	var img: Image = n.get_seamless_image(512, 512, false, false, 0.15, true)
	img.convert(Image.FORMAT_L8); img.generate_mipmaps()
	ResourceSaver.save(ImageTexture.create_from_image(img), path)
	return load(path)

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://world/roads"))
	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")
	var d = t.data
	var W: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world.json"))
	var hn: int = W.hn; var tex: float = W.tex; var half: float = W.half
	var R: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/roads.json"))

	# ---- which material-raster texels lie under a road strip ----
	var under := PackedByteArray(); under.resize(hn * hn)
	for r in R:
		var P: Array = r.pts; var hw: float = r.hw * 1.2
		for q in range(0, P.size() - 2, 2):
			var a := Vector2(P[q], P[q + 1]); var b := Vector2(P[q + 2], P[q + 3])
			var i0 := int(floor((min(a.x, b.x) - hw + half) / tex)); var i1 := int(ceil((max(a.x, b.x) + hw + half) / tex))
			var j0 := int(floor((min(a.y, b.y) - hw + half) / tex)); var j1 := int(ceil((max(a.y, b.y) + hw + half) / tex))
			for j in range(max(0, j0), min(hn, j1 + 1)):
				for i in range(max(0, i0), min(hn, i1 + 1)):
					var p := Vector2((i + 0.5) * tex - half, (j + 0.5) * tex - half)
					if Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) <= hw: under[j * hn + i] = 1
	# ---- terrain control: snow under roads, packed snow on parking lots ----
	t.assets.set_texture_asset(3, _packed_snow_tex())
	var m := FileAccess.get_file_as_bytes("res://data/mat.rgba8")
	var nr := 0; var nl := 0
	for j in hn:
		for i in hn:
			var k := j * hn + i
			var g := m[k * 4 + 1]
			if g < 166: continue
			var p := Vector3((i + 0.5) * tex - half, 0.0, (j + 0.5) * tex - half)
			if under[k]:
				d.set_control_auto(p, true); d.set_control_base_id(p, 0); d.set_control_overlay_id(p, 0); d.set_control_blend(p, 0.0); nr += 1
			else:
				d.set_control_auto(p, false); d.set_control_base_id(p, 3); d.set_control_overlay_id(p, 0)
				d.set_control_blend(p, clamp((182.0 - g) / 16.0, 0.0, 1.0)); nl += 1
	d.update_maps(Terrain3DRegion.TYPE_MAX, true, false)

	# ---- ribbon meshes ----
	var mat := ShaderMaterial.new()
	mat.shader = load("res://world/roads/road.gdshader")
	mat.set_shader_parameter("noise_a", _noise_tex(41, 0.01, "res://world/roads/noise_a.res"))
	mat.set_shader_parameter("noise_b", _noise_tex(43, 0.03, "res://world/roads/noise_b.res"))
	ResourceSaver.save(mat, "res://world/roads/road_mat.tres"); mat = load("res://world/roads/road_mat.tres")
	var tiles := {}
	var nv := 0
	for ri in R.size():
		var r: Dictionary = R[ri]
		var P: Array = r.pts; var hw: float = r.hw; var n := P.size() / 2
		if n < 2: continue
		var cls: int = r.cls
		var cover := 0.0 if cls <= 3 else (0.55 if cls <= 5 else 0.8)
		var lift := 0.05 + 0.006 * (ri % 7) # small per-road step: overlapping strips at junctions do not flicker
		var seed := randf()
		# vertex colour: r snow cover, g per-road seed, a = 1 two lanes (wide roads) or 0 one
		var mx := 0.0; var mz := 0.0
		for q in n: mx += P[q * 2]; mz += P[q * 2 + 1]
		var key := Vector2i(int(floor((mx / n + half) / TILE)), int(floor((mz / n + half) / TILE)))
		if not tiles.has(key):
			var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES); tiles[key] = [st, 0]
		var st: SurfaceTool = tiles[key][0]; var base: int = tiles[key][1]
		var total := 0.0
		for q in range(1, n): total += Vector2(P[q * 2], P[q * 2 + 1]).distance_to(Vector2(P[(q - 1) * 2], P[(q - 1) * 2 + 1]))
		var s := 0.0
		for q in n:
			var c := Vector2(P[q * 2], P[q * 2 + 1])
			var a := Vector2(P[max(0, q - 1) * 2], P[max(0, q - 1) * 2 + 1]); var b := Vector2(P[min(n - 1, q + 1) * 2], P[min(n - 1, q + 1) * 2 + 1])
			var dir := (b - a).normalized(); var side := Vector2(-dir.y, dir.x)
			if q > 0: s += c.distance_to(Vector2(P[(q - 1) * 2], P[(q - 1) * 2 + 1]))
			for u in ACROSS:
				var p: Vector2 = c + side * float(u) * hw
				var h: float = d.get_height(Vector3(p.x, 0, p.y))
				if is_nan(h): h = 0.0
				st.set_color(Color(cover, seed, 0.0, 1.0 if hw >= 2.6 else 0.0)); st.set_uv(Vector2(float(u), s)); st.set_uv2(Vector2(s, total - s)); st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(p.x, h + (lift if absf(u) < 1.2 else -SINK), p.y))
			if q > 0:
				var k0 := base + (q - 1) * ACROSS.size(); var k1 := base + q * ACROSS.size()
				for c2 in ACROSS.size() - 1:
					st.add_index(k0 + c2); st.add_index(k1 + c2); st.add_index(k0 + c2 + 1)
					st.add_index(k0 + c2 + 1); st.add_index(k1 + c2); st.add_index(k1 + c2 + 1)
		tiles[key][1] = base + n * ACROSS.size(); nv += n * ACROSS.size()
	# ---- junction pads: where a road ends on another road, a round plowed patch covers the meeting (rounded corners, no hard seam) ----
	var grid := {}
	for ri in R.size():
		var P: Array = R[ri].pts
		for q in range(0, P.size() / 2 - 1):
			var key := Vector2i(int(floor(P[q * 2] / 32.0)), int(floor(P[q * 2 + 1] / 32.0)))
			if not grid.has(key): grid[key] = []
			grid[key].append(Vector2i(ri, q))
	var pads := [] # [centre, radius, cover]
	for ri in R.size():
		var r: Dictionary = R[ri]; var P: Array = r.pts; var n := P.size() / 2
		if n < 2: continue
		for e in [0, n - 1]:
			var c := Vector2(P[e * 2], P[e * 2 + 1])
			var best := INF; var bo := -1
			var ck := Vector2i(int(floor(c.x / 32.0)), int(floor(c.y / 32.0)))
			for dj in range(-1, 2):
				for di in range(-1, 2):
					for sg in grid.get(ck + Vector2i(di, dj), []):
						if sg.x == ri: continue
						var Q: Array = R[sg.x].pts
						var dd := Geometry2D.get_closest_point_to_segment(c, Vector2(Q[sg.y * 2], Q[sg.y * 2 + 1]), Vector2(Q[sg.y * 2 + 2], Q[sg.y * 2 + 3])).distance_to(c)
						if dd < best: best = dd; bo = sg.x
			if bo < 0 or best > float(R[bo].hw) + 2.0: continue
			var cv := func(cls): return 0.0 if cls <= 3 else (0.55 if cls <= 5 else 0.8)
			var rad := float(R[bo].hw) + float(r.hw) * 1.2 + 1.5
			var merged := false
			for p in pads:
				if p[0].distance_to(c) < 3.0: p[1] = maxf(p[1], rad); merged = true; break
			if not merged: pads.append([c, rad, cv.call(r.cls)]) # the pad takes the joining road's surface
	for p in pads:
		var c: Vector2 = p[0]; var rad: float = p[1]
		var key := Vector2i(int(floor((c.x + half) / TILE)), int(floor((c.y + half) / TILE)))
		if not tiles.has(key):
			var st0 := SurfaceTool.new(); st0.begin(Mesh.PRIMITIVE_TRIANGLES); tiles[key] = [st0, 0]
		var st: SurfaceTool = tiles[key][0]; var base: int = tiles[key][1]
		for ring in PAD_RING.size():
			var fr: float = PAD_RING[ring]
			var segs := 1 if ring == 0 else PAD_SEG
			for k in segs:
				var a := TAU * k / PAD_SEG
				var q := c + Vector2(cos(a), sin(a)) * fr * rad
				var h: float = d.get_height(Vector3(q.x, 0, q.y))
				if is_nan(h): h = 0.0
				st.set_color(Color(p[2], 0.0, 1.0)); st.set_uv(Vector2(fr, 0.0)); st.set_uv2(Vector2(99.0, 99.0)); st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(q.x, h + (0.03 if fr < 0.9 else -SINK), q.y)) # under the strips (lift 0.05+): only the rounded corners show
		# centre fan, then quads between rings (ring i starts at 1 + (i - 1) * PAD_SEG)
		for k in PAD_SEG:
			st.add_index(base); st.add_index(base + 1 + (k + 1) % PAD_SEG); st.add_index(base + 1 + k)
		for ring in range(1, PAD_RING.size() - 1):
			var r0 := base + 1 + (ring - 1) * PAD_SEG; var r1 := r0 + PAD_SEG
			for k in PAD_SEG:
				var k1 := (k + 1) % PAD_SEG
				st.add_index(r0 + k); st.add_index(r0 + k1); st.add_index(r1 + k)
				st.add_index(r0 + k1); st.add_index(r1 + k1); st.add_index(r1 + k)
		tiles[key][1] = base + 1 + (PAD_RING.size() - 1) * PAD_SEG
	print("junction pads: ", pads.size())
	var old := scene.get_node_or_null("Roads")
	if old: scene.remove_child(old); old.free()
	var rn := Node3D.new(); rn.name = "Roads"; scene.add_child(rn); rn.owner = scene
	for key in tiles:
		var st: SurfaceTool = tiles[key][0]
		st.generate_normals()
		var mesh := st.commit()
		var path := "res://world/roads/roads_%d_%d.res" % [key.x, key.y]
		ResourceSaver.save(mesh, path)
		var mi := MeshInstance3D.new(); mi.name = "Roads_%d_%d" % [key.x, key.y]
		mi.mesh = load(path); mi.material_override = mat; mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rn.add_child(mi); mi.owner = scene
	d.save_directory(t.data_directory)
	print("roads: %d strips, %d vertices in %d tiles; terrain texels under roads %d, parking %d; %d ms" % [R.size(), nv, tiles.size(), nr, nl, Time.get_ticks_msec() - t0])
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
