extends SceneTree
# Roads as ribbon meshes instead of terrain paint (world/roads/road.gdshader).
# Each road from data/roads.json (centre line every ~2 m, half width, OSM class) becomes one strip, 7 vertices across, reaching SHOULDER
# metres outside the road edge and draped on the Terrain3D surface. Strips are merged into 512 m tiles under a "Roads" node in
# terrain3d.tscn. Every tile is drawn twice, alpha blended: first the shoulder layer (packed snow fading softly into the terrain snow),
# then the road surface on top. All shoulders are drawn before all surfaces, so one road's snow edge never crosses another road.
# Where a road ends on another road (T junction) it widens into a bell mouth, takes the other road's surface over the last metres and
# fades out inside it. Where a road continues as another one, both are extended 3 m past the shared point and cross-fade, and width
# and surface blend over ~14 m. Dead ends fade out.
# The terrain under the strips is plain snow; parking lots (in the material raster but not on a road line) get texture 3, light packed
# snow. The plowed snowbanks added to the heights by the first road tool stay.
# The terrain heights under each road are set to the road's own smoothed profile, level across (a road bed), so the ground never
# pokes through the strip. Re-run after sculpting near roads (the strips are draped on the height at build time).
# usage: godot --headless --path godot/project -s res://tools/road_mesh.gd

const SHOULDER := 1.8 # metres of snow shoulder outside the road edge
const LIFT := 0.06
const BED_FLAT := SHOULDER + 0.4 # the terrain is level with the road this far outside the road edge (the whole strip lies on the bed)
const BED_EASE := 5.0
const EXT := 3.0 # continuation ends reach this far past the shared point
const TILE := 512.0

func _cover(cls: int) -> float: # how snow-covered: main roads bare, residential packed snow with worn tracks, driveways mostly snow
	return 0.0 if cls <= 3 else (0.55 if cls <= 5 else 0.8)

# Terrain height with bilinear interpolation between the terrain vertices (data.get_height returns the height of the vertex at the
# lower corner of the cell, without interpolating, so a strip draped with it ends up in 2 m steps and the ground pokes through).
func _h(d, x: float, z: float, vs: float) -> float:
	var fx := x / vs; var fz := z / vs
	var x0 := floorf(fx) * vs + 0.01; var z0 := floorf(fz) * vs + 0.01; fx -= floorf(fx); fz -= floorf(fz)
	var a: float = d.get_height(Vector3(x0, 0, z0)); var b: float = d.get_height(Vector3(x0 + vs, 0, z0))
	var c: float = d.get_height(Vector3(x0, 0, z0 + vs)); var e: float = d.get_height(Vector3(x0 + vs, 0, z0 + vs))
	if is_nan(a) or is_nan(b) or is_nan(c) or is_nan(e): return 0.0 if is_nan(a) else a
	return lerpf(lerpf(a, b, fx), lerpf(c, e, fx), fz)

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
			var v := 0.79 + 0.05 * ad[i] / 255.0 + 0.02 * bd[i] / 255.0
			alb.set_pixel(x, y, Color(v, v + 0.01, v + 0.04, 0.5))
			var hx := (bd[y * S + (x + 1) % S] - bd[y * S + (x + S - 1) % S]) / 255.0
			var hy := (bd[((y + 1) % S) * S + x] - bd[((y + S - 1) % S) * S + x]) / 255.0
			var nv := Vector3(-hx * 0.5, -hy * 0.5, 1.0).normalized()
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

	var vs: float = t.vertex_spacing
	# ---- how each road end meets the rest: 0 dead end, 1 T junction (ends on another road), 2 continues as another road ----
	var grid := {}
	for ri in R.size():
		var P: Array = R[ri].pts
		for q in range(0, P.size() / 2 - 1):
			var key := Vector2i(int(floor(P[q * 2] / 32.0)), int(floor(P[q * 2 + 1] / 32.0)))
			if not grid.has(key): grid[key] = []
			grid[key].append(Vector2i(ri, q))
	var ends := [] # per road: [[kind, other hw, other cover], [same for the far end]]
	var nt := 0; var nc := 0
	for ri in R.size():
		var P: Array = R[ri].pts; var n := P.size() / 2
		var pair := []
		for e in [0, n - 1]:
			var c := Vector2(P[e * 2], P[e * 2 + 1])
			var best := INF; var bo := -1; var at_end := false
			var ck := Vector2i(int(floor(c.x / 32.0)), int(floor(c.y / 32.0)))
			for dj in range(-1, 2):
				for di in range(-1, 2):
					for sg in grid.get(ck + Vector2i(di, dj), []):
						if sg.x == ri: continue
						var Q: Array = R[sg.x].pts; var qn := Q.size() / 2
						var dd := Geometry2D.get_closest_point_to_segment(c, Vector2(Q[sg.y * 2], Q[sg.y * 2 + 1]), Vector2(Q[sg.y * 2 + 2], Q[sg.y * 2 + 3])).distance_to(c)
						if dd < best:
							best = dd; bo = sg.x
							at_end = minf(c.distance_to(Vector2(Q[0], Q[1])), c.distance_to(Vector2(Q[qn * 2 - 2], Q[qn * 2 - 1]))) < 2.0
			if n < 2 or bo < 0 or best > float(R[bo].hw) + 2.0: pair.append([0, 0.0, 0.0])
			else:
				pair.append([2 if at_end else 1, float(R[bo].hw), _cover(R[bo].cls)])
				if at_end: nc += 1
				else: nt += 1
		ends.append(pair)

	# ---- rows of every strip: [centre, side, metres from the start, metres to the end, half width, snow cover, junction, fade, height] ----
	var strips := []
	for ri in R.size():
		var r: Dictionary = R[ri]
		var P: Array = r.pts; var hw: float = r.hw; var n := P.size() / 2
		if n < 2: strips.append([]); continue
		var cover := _cover(r.cls)
		var E: Array = ends[ri]
		var total := 0.0
		for q in range(1, n): total += Vector2(P[q * 2], P[q * 2 + 1]).distance_to(Vector2(P[(q - 1) * 2], P[(q - 1) * 2 + 1]))
		var rows := []
		var s := 0.0
		for q in n:
			var c := Vector2(P[q * 2], P[q * 2 + 1])
			var a := Vector2(P[max(0, q - 1) * 2], P[max(0, q - 1) * 2 + 1]); var b := Vector2(P[min(n - 1, q + 1) * 2], P[min(n - 1, q + 1) * 2 + 1])
			var dir := (b - a).normalized(); var side := Vector2(-dir.y, dir.x)
			if q > 0: s += c.distance_to(Vector2(P[(q - 1) * 2], P[(q - 1) * 2 + 1]))
			if q == 0 and E[0][0] == 2:
				for k in [2, 1]: rows.append([c - dir * EXT * 0.5 * k, side, -EXT * 0.5 * k, total + EXT * 0.5 * k])
			rows.append([c, side, s, total - s])
			if q == n - 1 and E[1][0] == 2:
				for k in [1, 2]: rows.append([c + dir * EXT * 0.5 * k, side, total + EXT * 0.5 * k, -EXT * 0.5 * k])
		var zs := PackedFloat32Array()
		for row in rows:
			var w := hw; var cv := cover; var junc := 0.0; var fade := 1.0
			for e in 2:
				var dd: float = row[2 + e]; var kind: int = E[e][0]; var ohw: float = E[e][1]; var ocv: float = E[e][2]
				if kind == 0: fade *= smoothstep(0.0, 4.0, dd)
				elif kind == 1:
					var k := 1.0 - smoothstep(ohw + 1.0, ohw + 12.0, dd)
					cv = lerpf(cv, minf(cover, ocv), k); junc = maxf(junc, k) # a snow road is worn bare where it meets a bare one
					fade *= smoothstep(0.0, minf(ohw * 0.6, 2.0), dd)
					var bm := clampf((dd - ohw) / 7.0, 0.0, 1.0)
					w += minf(3.0, hw * 1.2) * (1.0 - bm) * (1.0 - bm) # bell mouth
				else:
					var k := 1.0 - smoothstep(0.0, 14.0, dd)
					cv = lerpf(cv, (cover + ocv) * 0.5, k); junc = maxf(junc, k * 0.6)
					w = lerpf(w, (hw + ohw) * 0.5, 1.0 - smoothstep(0.0, 10.0, dd))
					fade *= clampf(1.0 + dd / EXT, 0.0, 1.0)
			row.append_array([w, cv, junc, fade])
			zs.append(_h(d, row[0].x, row[0].y, vs))
		# the road's own height profile: the terrain along the centre line, smoothed (ends stay put so roads meet at the same height)
		for it in 6:
			var z2 := zs.duplicate()
			for q in range(1, zs.size() - 1): z2[q] = (zs[q - 1] + 2.0 * zs[q] + zs[q + 1]) * 0.25
			zs = z2
		for q in rows.size(): rows[q].append(zs[q])
		strips.append(rows)

	# ---- road bed: the terrain under each road takes the road's profile, level across, and eases back to the ground BED_EASE m outside ----
	var gn := int(2.0 * half / vs)
	var sw := PackedFloat32Array(); sw.resize(gn * gn); var swh := PackedFloat32Array(); swh.resize(gn * gn); var mw := PackedFloat32Array(); mw.resize(gn * gn)
	for rows in strips:
		for q in range(1, rows.size()):
			var A: Array = rows[q - 1]; var B: Array = rows[q]
			var a: Vector2 = A[0]; var b: Vector2 = B[0]
			var reach: float = maxf(A[4], B[4]) + BED_FLAT + BED_EASE
			var i0 := int(ceil((minf(a.x, b.x) - reach + half) / vs)); var i1 := int(floor((maxf(a.x, b.x) + reach + half) / vs))
			var j0 := int(ceil((minf(a.y, b.y) - reach + half) / vs)); var j1 := int(floor((maxf(a.y, b.y) + reach + half) / vs))
			var ab := b - a; var l2 := maxf(ab.length_squared(), 0.0001)
			for j in range(max(0, j0), min(gn - 1, j1) + 1):
				for i in range(max(0, i0), min(gn - 1, i1) + 1):
					var p := Vector2(i * vs - half, j * vs - half)
					var u := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
					var dd := p.distance_to(a + ab * u)
					var w: float = lerpf(A[4], B[4], u)
					var k := (1.0 - smoothstep(w + BED_FLAT, w + BED_FLAT + BED_EASE, dd)) * lerpf(A[7], B[7], u) if dd < reach else 0.0
					if k <= 0.0: continue
					var gi := j * gn + i
					sw[gi] += k * k; swh[gi] += k * k * lerpf(A[8], B[8], u); mw[gi] = maxf(mw[gi], k)
	var nbed := 0
	for j in gn:
		for i in gn:
			var gi := j * gn + i
			if mw[gi] <= 0.0: continue
			var p := Vector3(i * vs - half + 0.01, 0.0, j * vs - half + 0.01)
			var h: float = d.get_height(p)
			if is_nan(h): continue
			d.set_height(p, lerpf(h, swh[gi] / sw[gi], mw[gi])); nbed += 1
			# plain snow on the bed and its side slopes (the auto shader would show rock where the cut is steep)
			d.set_control_auto(p, false); d.set_control_base_id(p, 0); d.set_control_overlay_id(p, 0); d.set_control_blend(p, 0.0)
	print("road bed: %d terrain points" % nbed)

	# ---- which material-raster texels lie under a road strip ----
	var under := PackedByteArray(); under.resize(hn * hn)
	for r in R:
		var P: Array = r.pts; var hw: float = r.hw + 1.5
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
				d.set_control_auto(p, false); d.set_control_base_id(p, 0); d.set_control_overlay_id(p, 0); d.set_control_blend(p, 0.0); nr += 1
			else:
				d.set_control_auto(p, false); d.set_control_base_id(p, 3); d.set_control_overlay_id(p, 0)
				d.set_control_blend(p, clamp((182.0 - g) / 16.0, 0.0, 1.0)); nl += 1
	d.update_maps(Terrain3DRegion.TYPE_MAX, true, false)

	# ---- ribbon meshes ----
	var sh: Shader = load("res://world/roads/road.gdshader")
	var na := _noise_tex(41, 0.01, "res://world/roads/noise_a.res"); var nb := _noise_tex(43, 0.03, "res://world/roads/noise_b.res")
	var mats := []
	for layer in 2:
		var mm := ShaderMaterial.new(); mm.shader = sh
		mm.set_shader_parameter("noise_a", na); mm.set_shader_parameter("noise_b", nb); mm.set_shader_parameter("surface", float(layer))
		mm.render_priority = -2 + layer # before any other transparent thing; shoulders, then surfaces
		var mp := "res://world/roads/road_mat_%d.tres" % layer
		ResourceSaver.save(mm, mp); mats.append(load(mp))
	var tiles := {}
	var nv := 0
	for ri in R.size():
		var r: Dictionary = R[ri]
		var P: Array = r.pts; var hw: float = r.hw; var n := P.size() / 2
		var rows: Array = strips[ri]
		if rows.is_empty(): continue
		var seed := randf()
		var mx := 0.0; var mz := 0.0
		for q in n: mx += P[q * 2]; mz += P[q * 2 + 1]
		var key := Vector2i(int(floor((mx / n + half) / TILE)), int(floor((mz / n + half) / TILE)))
		if not tiles.has(key):
			var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES); tiles[key] = [st, 0]
		var st: SurfaceTool = tiles[key][0]; var base: int = tiles[key][1]
		for q in rows.size():
			var row: Array = rows[q]
			var w: float = row[4]; var cv: float = row[5]; var junc: float = row[6]; var fade: float = row[7]
			for off in [-(w + SHOULDER), -(w + 0.5), -w * 0.5, 0.0, w * 0.5, w + 0.5, w + SHOULDER]:
				var p: Vector2 = row[0] + row[1] * float(off)
				var h := _h(d, p.x, p.y, vs)
				# UV: metres from the centre line, metres along; UV2: half width here, two lanes; colour: snow cover, per-road seed, junction, end fade
				st.set_uv(Vector2(float(off), row[2])); st.set_uv2(Vector2(w, 1.0 if hw >= 2.6 else 0.0))
				st.set_color(Color(cv, seed, junc, fade)); st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(p.x, h + LIFT, p.y))
			if q > 0:
				var k0 := base + (q - 1) * 7; var k1 := base + q * 7
				for c2 in 6:
					st.add_index(k0 + c2); st.add_index(k1 + c2); st.add_index(k0 + c2 + 1)
					st.add_index(k0 + c2 + 1); st.add_index(k1 + c2); st.add_index(k1 + c2 + 1)
		tiles[key][1] = base + rows.size() * 7; nv += rows.size() * 7
	print("road ends: %d T junctions, %d continuations" % [nt, nc])
	var old := scene.get_node_or_null("Roads")
	if old: scene.remove_child(old); old.free()
	var rn := Node3D.new(); rn.name = "Roads"; scene.add_child(rn); rn.owner = scene
	var da := DirAccess.open("res://world/roads")
	for f in da.get_files():
		if f.begins_with("roads_") and f.ends_with(".res"): da.remove(f)
	da.remove("road_mat.tres")
	for key in tiles:
		var st: SurfaceTool = tiles[key][0]
		st.generate_normals()
		var mesh := st.commit()
		var path := "res://world/roads/roads_%d_%d.res" % [key.x, key.y]
		ResourceSaver.save(mesh, path)
		for layer in 2:
			var mi := MeshInstance3D.new(); mi.name = "%s_%d_%d" % ["Surface" if layer == 1 else "Shoulder", key.x, key.y]
			mi.mesh = load(path); mi.material_override = mats[layer]; mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rn.add_child(mi); mi.owner = scene
	d.save_directory(t.data_directory)
	print("roads: %d strips, %d vertices in %d tiles; terrain texels under roads %d, parking %d; %d ms" % [R.size(), nv, tiles.size(), nr, nl, Time.get_ticks_msec() - t0])
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	quit()
