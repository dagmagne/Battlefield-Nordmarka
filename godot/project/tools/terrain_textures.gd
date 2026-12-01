extends SceneTree
# Less repetitive snow and rock on the Terrain3D terrain. Regenerates the two ground textures (1024², several noise scales, softer
# normals) and turns on the shader's anti-tiling tools: per-texture detiling (random rotation and shift per tile), dual scaling for the
# snow (the far ground samples the texture at a much larger scale, so the tile pattern does not show at a distance) and macro variation
# (two large noise tints). Only the texture assets and material settings in terrain3d.tscn change; the terrain, trees and houses stay.
# usage: godot --headless --path godot/project -s res://tools/terrain_textures.gd

const SIZE := 1024

func _initialize() -> void:
	_build.call_deferred()

# layers: [frequency, weight] of seamless noise, summed and normalised to 0..1
func _height(seed: int, layers: Array) -> PackedFloat32Array:
	var h := PackedFloat32Array(); h.resize(SIZE * SIZE)
	var wsum := 0.0
	for L in layers:
		var n := FastNoiseLite.new(); n.seed = seed; n.frequency = L[0]; n.fractal_octaves = 4; seed += 17
		if L.size() > 2: n.noise_type = L[2]
		var img: Image = n.get_seamless_image(SIZE, SIZE, false, false, 0.15, true)
		img.convert(Image.FORMAT_L8)
		var d := img.get_data()
		for i in d.size(): h[i] += d[i] / 255.0 * L[1]
		wsum += L[1]
	for i in h.size(): h[i] /= wsum
	return h

func _save(name: String, h: PackedFloat32Array, c0: Color, c1: Color, h0: float, h1: float, nstr: float, rough: float, contrast: float) -> Terrain3DTextureAsset:
	var alb := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var nrm := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			var v: float = clamp((h[i] - 0.5) * contrast + 0.5, 0.0, 1.0)
			var c := c0.lerp(c1, v); c.a = lerp(h0, h1, h[i])
			alb.set_pixel(x, y, c)
			var hx: float = h[y * SIZE + (x + 1) % SIZE] - h[y * SIZE + (x + SIZE - 1) % SIZE]
			var hy: float = h[((y + 1) % SIZE) * SIZE + x] - h[((y + SIZE - 1) % SIZE) * SIZE + x]
			var n := Vector3(-hx * nstr, -hy * nstr, 1.0).normalized()
			nrm.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, rough))
	alb.generate_mipmaps(); nrm.generate_mipmaps()
	ResourceSaver.save(ImageTexture.create_from_image(alb), "res://terrain_tex/%s_albedo.res" % name)
	ResourceSaver.save(ImageTexture.create_from_image(nrm), "res://terrain_tex/%s_normal.res" % name)
	var ta := Terrain3DTextureAsset.new()
	ta.name = name
	ta.albedo_texture = load("res://terrain_tex/%s_albedo.res" % name)
	ta.normal_texture = load("res://terrain_tex/%s_normal.res" % name)
	return ta

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	# snow: gentle wind-blown drifts at 3 scales, low colour contrast (fresh snow is nearly uniform), soft normals
	var snow_h := _height(11, [[0.004, 1.0], [0.012, 0.6], [0.04, 0.25, FastNoiseLite.TYPE_CELLULAR]])
	var snow := _save("snow", snow_h, Color(0.86, 0.89, 0.94), Color(0.97, 0.98, 1.0), 0.55, 1.0, 6.0, 0.8, 0.8)
	# rock: blocky cellular structure plus cracks and fine grain, more contrast and stronger normals
	var rock_h := _height(23, [[0.006, 1.0, FastNoiseLite.TYPE_CELLULAR], [0.02, 0.6], [0.08, 0.3]])
	var rock := _save("rock", rock_h, Color(0.16, 0.15, 0.145), Color(0.48, 0.46, 0.43), 0.0, 0.35, 14.0, 0.75, 1.3)
	print("textures in ", Time.get_ticks_msec() - t0, " ms")

	var scene: Node3D = load("res://terrain3d.tscn").instantiate()
	get_root().add_child(scene)
	var cam := Camera3D.new(); scene.add_child(cam)
	await process_frame
	var t = scene.get_node("Terrain3D")
	snow.uv_scale = 0.07   # ~14 m per tile close up
	rock.uv_scale = 0.045  # ~22 m
	for ta in [snow, rock]:
		ta.detiling_rotation = 0.6; ta.detiling_shift = 0.5
	t.assets.set_texture_asset(0, snow)
	t.assets.set_texture_asset(1, rock)
	var m = t.material
	m.dual_scaling_enabled = true
	m.set_shader_param("dual_scale_texture", 0)
	m.set_shader_param("dual_scale_reduction", 0.18) # far snow ~5.5x larger
	m.set_shader_param("dual_scale_near", 40.0)
	m.set_shader_param("dual_scale_far", 140.0)
	m.macro_variation_enabled = true
	m.set_shader_param("macro_variation1", Color(0.9, 0.93, 0.98))  # cooler, slightly shaded patches
	m.set_shader_param("macro_variation2", Color(1.0, 0.98, 0.95))  # warmer patches
	m.set_shader_param("noise1_scale", 0.012)
	m.set_shader_param("noise2_scale", 0.035)
	m.set_shader_param("macro_variation_slope", 0.5)
	var ps := PackedScene.new()
	print("pack ", ps.pack(scene), "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"), "  total ", Time.get_ticks_msec() - t0, " ms")
	quit()
