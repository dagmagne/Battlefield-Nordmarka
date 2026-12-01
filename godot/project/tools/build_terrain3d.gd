extends SceneTree
# Builds res://terrain3d.tscn: a Terrain3D node holding the exported Nordmarka heightmap (2 m vertex spacing, 4 x 4 km),
# a colour map from the material raster (roads grey, lake ice blue-grey), and two generated textures (snow on flat ground, rock on slopes).
# After this the terrain is ordinary editor data in res://terrain_data/: sculpt and paint it in the editor; re-running this script overwrites it.
# usage: godot --headless --path godot-port/project -s res://tools/build_terrain3d.gd

const DATA_DIR := "res://terrain_data"

func _tex(name: String, c0: Color, c1: Color, freq: float, rough: float, h0: float, h1: float) -> Terrain3DTextureAsset:
	var n := FastNoiseLite.new(); n.frequency = freq; n.fractal_octaves = 5
	var img: Image = n.get_seamless_image(512, 512, false, false, 0.1, true)
	img.convert(Image.FORMAT_RGBA8)
	for y in 512:
		for x in 512:
			var v := img.get_pixel(x, y).r
			var c := c0.lerp(c1, v); c.a = lerp(h0, h1, v) # alpha = height for blending: snow sits high, rock low
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	var nimg: Image = n.get_seamless_image(512, 512, false, false, 0.1, true)
	nimg.convert(Image.FORMAT_RGBA8)
	var nm := Image.create_empty(512, 512, false, Image.FORMAT_RGBA8)
	for y in 512:
		for x in 512:
			var hx := nimg.get_pixel((x + 1) % 512, y).r - nimg.get_pixel((x + 511) % 512, y).r
			var hy := nimg.get_pixel(x, (y + 1) % 512).r - nimg.get_pixel(x, (y + 511) % 512).r
			var nv := Vector3(-hx * 2.0, -hy * 2.0, 1.0).normalized()
			nm.set_pixel(x, y, Color(nv.x * 0.5 + 0.5, nv.y * 0.5 + 0.5, nv.z * 0.5 + 0.5, rough))
	nm.generate_mipmaps()
	var at := ImageTexture.create_from_image(img); var nt := ImageTexture.create_from_image(nm)
	ResourceSaver.save(at, "res://terrain_tex/%s_albedo.res" % name); ResourceSaver.save(nt, "res://terrain_tex/%s_normal.res" % name)
	var ta := Terrain3DTextureAsset.new()
	ta.name = name
	ta.albedo_texture = load("res://terrain_tex/%s_albedo.res" % name)
	ta.normal_texture = load("res://terrain_tex/%s_normal.res" % name)
	return ta

func _initialize() -> void:
	_build.call_deferred()

func _build() -> void:
	var W: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world.json"))
	var hn: int = W.hn
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://terrain_tex"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DATA_DIR))
	for f in DirAccess.get_files_at(DATA_DIR): DirAccess.remove_absolute(DATA_DIR + "/" + f)

	print("start ", Time.get_ticks_msec())
	var root := Node3D.new(); root.name = "TerrainScene"
	get_root().add_child(root)
	var cam := Camera3D.new(); root.add_child(cam)
	var t := Terrain3D.new(); t.name = "Terrain3D"
	t.free_editor_textures = false
	t.material = Terrain3DMaterial.new(); t.assets = Terrain3DAssets.new()
	root.add_child(t); t.owner = root
	await process_frame
	print("data ", t.data, " material ", t.material)
	t.region_size = Terrain3D.SIZE_1024
	t.vertex_spacing = W.tex
	t.material.world_background = Terrain3DMaterial.NONE
	t.material.auto_shader_enabled = true
	t.assets.set_texture_asset(0, _tex("snow", Color(0.82, 0.85, 0.9), Color(0.97, 0.98, 1.0), 0.02, 0.85, 0.55, 1.0))
	t.assets.set_texture_asset(1, _tex("rock", Color(0.18, 0.17, 0.16), Color(0.45, 0.43, 0.4), 0.04, 0.7, 0.0, 0.35))
	t.material.set_shader_param("auto_base_texture", 1)    # steep ground
	t.material.set_shader_param("auto_overlay_texture", 0) # flat ground
	t.material.set_shader_param("auto_slope", 1.2)
	t.material.set_shader_param("blend_sharpness", 0.9)
	t.collision.mode = Terrain3DCollision.FULL_GAME

	print("textures done ", Time.get_ticks_msec())
	var himg := Image.create_from_data(hn, hn, false, Image.FORMAT_RF, FileAccess.get_file_as_bytes("res://data/height.f32"))
	var m := FileAccess.get_file_as_bytes("res://data/mat.rgba8")
	var cimg := Image.create_empty(hn, hn, false, Image.FORMAT_RGBA8)
	for j in hn:
		for i in hn:
			var k := (j * hn + i) * 4
			var c := Color(1, 1, 1, 0.5)
			var lake := smoothstep(115.0, 153.0, float(m[k]))
			var road := smoothstep(153.0, 184.0, float(m[k + 1]))
			c = c.lerp(Color(0.72, 0.8, 0.88, 0.25), lake)
			c = c.lerp(Color(0.78, 0.79, 0.8, 0.6), road)
			cimg.set_pixel(i, j, c)
	print("colour map done ", Time.get_ticks_msec())
	# texel centres sit at (i + 0.5) * 2 - 2048: place the grid on the 2 m lattice, 1 m off (below the vertex spacing)
	t.data.import_images([himg, null, cimg], Vector3(-W.half, 0, -W.half), 0.0, 1.0)
	print("imported ", Time.get_ticks_msec())
	t.data_directory = DATA_DIR
	t.data.save_directory(DATA_DIR)

	var ps := PackedScene.new()
	var err := ps.pack(root)
	print("pack ", err, "  save ", ResourceSaver.save(ps, "res://terrain3d.tscn"))
	print("check heights: ", t.data.get_height(Vector3(-317, 0, -314)), " (start, expected ~", W.start.y, ")")
	quit()
