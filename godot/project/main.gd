extends Node3D
# Nordmarka test port: loads the data written by godot-port/exporter/export.mjs and builds terrain, forest, houses and a drivable Leopard.
# Controls: W/S drive, A/D steer, mouse orbits the camera (click to capture, Esc releases), B starts the benchmark, F1 toggles the HUD.
# F toggles the drone: a free camera for exploring the map. WASD fly, Space / C up / down, Shift fast, mouse wheel sets the speed,
# R puts the tank under the drone.
# Benchmark: `--bench` after `--` on the command line (desktop; quits when done) or `?bench` in the URL (web).

const TREE_CHUNK := 128.0
# visibility ranges (m) per tree LOD: [begin, end]; 0 end = unlimited
const TREE_LODS := [[0.0, 220.0], [220.0, 650.0], [650.0, 1500.0], [1500.0, 3200.0]]
const TERRAIN_CHUNK := 256.0
const TERRAIN_LODS := [[127, 0.0, 450.0], [63, 450.0, 1100.0], [15, 1100.0, 0.0]] # [subdivisions per chunk, begin, end]
const BENCH_TIME := 40.0
const BENCH_WARMUP := 4.0

var W: Dictionary
var HN: int
var TEX: float
var HALF: float
var heights: PackedFloat32Array

var tank: CharacterBody3D
var tank_vis: Node3D
var turret: Node3D
var cam: Camera3D
var cam_yaw := 0.0
var cam_pitch := -0.25
var cam_dist := 14.0
var speed := 0.0

var drone := false
var drone_speed := 40.0 # m/s, mouse wheel x1.25
var drone_yaw := 0.0
var drone_pitch := -0.2
var hud: Label
var hud_t := 0.0
var bench_on := false
var bench_t := 0.0
var bench_dt: PackedFloat32Array = []
var bench_dc := 0.0
var bench_prim := 0.0
var bench_gpu := 0.0
var bench_n := 0
var bench_quit := false
var load_ms := {}

func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	W = JSON.parse_string(FileAccess.get_file_as_string("res://data/world.json"))
	HN = int(W.hn); TEX = float(W.tex); HALF = float(W.half)
	heights = FileAccess.get_file_as_bytes("res://data/height.f32").to_float32_array()
	_env()
	var old := "--oldterrain" in OS.get_cmdline_user_args()
	if OS.has_feature("web"):
		var qs = JavaScriptBridge.eval("location.search")
		if qs is String and "oldterrain" in qs: old = true
	var t := Time.get_ticks_msec()
	if old: _terrain()
	else: _terrain3d()
	load_ms.terrain = Time.get_ticks_msec() - t
	if old: # with Terrain3D the forest (instancer) and the houses (Houses node) are part of terrain3d.tscn
		t = Time.get_ticks_msec(); _forest(); load_ms.forest = Time.get_ticks_msec() - t
		t = Time.get_ticks_msec(); _houses(); load_ms.houses = Time.get_ticks_msec() - t
	_tank()
	_enemy()
	_hud()
	load_ms.total = Time.get_ticks_msec() - t0
	print("load ms: ", load_ms)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var want_bench := "--bench" in OS.get_cmdline_user_args()
	bench_quit = want_bench
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("location.search")
		if q is String and "bench" in q: want_bench = true
	if want_bench: _bench_start()

# ---------------------------------------------------------------- data helpers
func height_at(x: float, z: float) -> float:
	if t3d: # follows sculpting done in the editor
		# data.get_height gives the vertex at the lower corner of the 2 m cell without interpolating: blend the four corners here
		var dd = t3d.data; var gx := x / TEX; var gz := z / TEX
		var x0 := floorf(gx) * TEX + 0.01; var z0 := floorf(gz) * TEX + 0.01; gx -= floorf(gx); gz -= floorf(gz)
		var a: float = dd.get_height(Vector3(x0, 0, z0)); var b: float = dd.get_height(Vector3(x0 + TEX, 0, z0))
		var c: float = dd.get_height(Vector3(x0, 0, z0 + TEX)); var e: float = dd.get_height(Vector3(x0 + TEX, 0, z0 + TEX))
		if not (is_nan(a) or is_nan(b) or is_nan(c) or is_nan(e)): return lerp(lerp(a, b, gx), lerp(c, e, gx), gz)
		if not is_nan(a): return a
	var fx: float = clamp((x + HALF) / TEX - 0.5, 0.0, HN - 1.001)
	var fz: float = clamp((z + HALF) / TEX - 0.5, 0.0, HN - 1.001)
	var ix := int(fx); var iz := int(fz); fx -= ix; fz -= iz
	var i := iz * HN + ix
	return lerp(lerp(heights[i], heights[i + 1], fx), lerp(heights[i + HN], heights[i + HN + 1], fx), fz)

func normal_at(x: float, z: float) -> Vector3:
	var e := 2.0
	return Vector3(height_at(x - e, z) - height_at(x + e, z), 2.0 * e, height_at(x, z - e) - height_at(x, z + e)).normalized()

func _glb_meshes(path: String) -> Dictionary:
	var out := {}
	var root: Node = load(path).instantiate()
	var stack: Array = [root]
	while stack.size():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D: out[String(n.name)] = n.mesh
		stack.append_array(n.get_children())
	root.free()
	return out

# ---------------------------------------------------------------- environment
func _env() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.35, 0.5, 0.75); sm.sky_horizon_color = Color(0.75, 0.8, 0.88)
	sm.ground_horizon_color = Color(0.75, 0.8, 0.88); sm.ground_bottom_color = Color(0.5, 0.52, 0.55)
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY; env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY; env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true; env.fog_light_color = Color(0.78, 0.82, 0.9); env.fog_density = 0.0004; env.fog_aerial_perspective = 0.5
	var we := WorldEnvironment.new(); we.environment = env; add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-28), deg_to_rad(150), 0)
	sun.light_energy = 1.6; sun.light_color = Color(1.0, 0.95, 0.88)
	sun.shadow_enabled = true; sun.directional_shadow_max_distance = 250.0
	add_child(sun)

# ---------------------------------------------------------------- terrain
# Terrain3D (addons/terrain_3d): the scene res://terrain3d.tscn, built by tools/build_terrain3d.gd and editable in the editor.
# It brings its own LOD clipmap, collision (FULL_GAME) and texturing. --oldterrain / ?oldterrain uses the hand-made chunks below instead.
var t3d: Node
func _terrain3d() -> void:
	var sc: Node3D = load("res://terrain3d.tscn").instantiate()
	add_child(sc)
	t3d = sc.get_node("Terrain3D")
	load_ms.terrain_kind = "terrain3d"

func _terrain() -> void:
	load_ms.terrain_kind = "chunks"
	var img := Image.create_from_data(HN, HN, false, Image.FORMAT_RF, FileAccess.get_file_as_bytes("res://data/height.f32"))
	var mimg := Image.create_from_data(HN, HN, false, Image.FORMAT_RGBA8, FileAccess.get_file_as_bytes("res://data/mat.rgba8"))
	var mat := ShaderMaterial.new()
	mat.shader = load("res://terrain.gdshader")
	mat.set_shader_parameter("hmap", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("matmap", ImageTexture.create_from_image(mimg))
	mat.set_shader_parameter("tex", TEX); mat.set_shader_parameter("half_ws", HALF); mat.set_shader_parameter("hn", HN)
	var meshes := []
	for l in TERRAIN_LODS:
		var pm := PlaneMesh.new(); pm.size = Vector2(TERRAIN_CHUNK, TERRAIN_CHUNK)
		pm.subdivide_width = l[0]; pm.subdivide_depth = l[0]
		meshes.append(pm)
	var n := int(2.0 * HALF / TERRAIN_CHUNK)
	var root := Node3D.new(); root.name = "Terrain"; add_child(root)
	var hmin: float = W.hmin; var hmax: float = W.hmax
	for j in n:
		for i in n:
			var c := Vector3(-HALF + (i + 0.5) * TERRAIN_CHUNK, 0.0, -HALF + (j + 0.5) * TERRAIN_CHUNK)
			for k in TERRAIN_LODS.size():
				var mi := MeshInstance3D.new()
				mi.mesh = meshes[k]; mi.material_override = mat; mi.position = c
				mi.custom_aabb = AABB(Vector3(-TERRAIN_CHUNK / 2, hmin - 5.0, -TERRAIN_CHUNK / 2), Vector3(TERRAIN_CHUNK, hmax - hmin + 10.0, TERRAIN_CHUNK))
				mi.visibility_range_begin = TERRAIN_LODS[k][1]; mi.visibility_range_end = TERRAIN_LODS[k][2]
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if k > 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				root.add_child(mi)
	# collision: heightmap shape at uniform scale 2 (texel centres land on the game's (i + 0.5) * 2 - 2048)
	var hs := HeightMapShape3D.new()
	hs.map_width = HN; hs.map_depth = HN
	var half_h := PackedFloat32Array(); half_h.resize(heights.size())
	for k in heights.size(): half_h[k] = heights[k] * 0.5
	hs.map_data = half_h
	var body := StaticBody3D.new(); var cs := CollisionShape3D.new()
	cs.shape = hs; cs.scale = Vector3(TEX, TEX, TEX)
	body.add_child(cs); add_child(body)

# ---------------------------------------------------------------- forest
func _forest() -> void:
	var tm := _glb_meshes("res://data/trees.glb")
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true; mat.cull_mode = BaseMaterial3D.CULL_DISABLED; mat.roughness = 0.9
	# per LOD: one mesh per species (0 spruce, 1 pine, 2 birch); the far LODs use the generic tree for all three
	var lod_mesh := [[tm.spruce0, tm.pine0, tm.birch0], [tm.spruce1, tm.pine1, tm.birch1], [tm.generic2, tm.generic2, tm.generic2], [tm.generic3, tm.generic3, tm.generic3]]
	var d := FileAccess.get_file_as_bytes("res://data/trees.f32").to_float32_array()
	var cnt := d.size() / 8
	var nc := int(2.0 * HALF / TREE_CHUNK)
	# pass 1: count per (chunk, species); pass 2: fill transform buffers (12 floats: basis rows + origin, relative to the chunk centre)
	var counts := PackedInt32Array(); counts.resize(nc * nc * 3)
	var key := PackedInt32Array(); key.resize(cnt)
	for t in cnt:
		var o := t * 8
		var cx := clampi(int((d[o] + HALF) / TREE_CHUNK), 0, nc - 1); var cz := clampi(int((d[o + 2] + HALF) / TREE_CHUNK), 0, nc - 1)
		var k := (cz * nc + cx) * 3 + clampi(int(d[o + 5]), 0, 2)
		key[t] = k; counts[k] += 1
	var bufs := []; bufs.resize(counts.size())
	var fill := PackedInt32Array(); fill.resize(counts.size())
	for k in counts.size():
		var b := PackedFloat32Array()
		if counts[k] > 0: b.resize(counts[k] * 12)
		bufs[k] = b
	for t in cnt:
		var o := t * 8; var k := key[t]
		var c := int(k / 3); var cx := c % nc; var cz := c / nc
		var ox := -HALF + (cx + 0.5) * TREE_CHUNK; var oz := -HALF + (cz + 0.5) * TREE_CHUNK
		var ht: float = d[o + 3]; var yaw: float = d[o + 4]; var wd: float = d[o + 7]
		var cy := cos(yaw); var sy := sin(yaw); var sx := ht * wd
		var b: PackedFloat32Array = bufs[k]; var p := fill[k] * 12; fill[k] += 1
		# basis = rotY(yaw) * scale(sx, ht, sx), stored row-major
		b[p] = cy * sx; b[p + 1] = 0.0; b[p + 2] = sy * sx; b[p + 3] = d[o] - ox
		b[p + 4] = 0.0; b[p + 5] = ht; b[p + 6] = 0.0; b[p + 7] = d[o + 1]
		b[p + 8] = -sy * sx; b[p + 9] = 0.0; b[p + 10] = cy * sx; b[p + 11] = d[o + 2] - oz
		bufs[k] = b
	var root := Node3D.new(); root.name = "Forest"; add_child(root)
	for k in counts.size():
		if counts[k] == 0: continue
		var c := int(k / 3); var sp := k % 3
		var pos := Vector3(-HALF + (c % nc + 0.5) * TREE_CHUNK, 0.0, -HALF + (c / nc + 0.5) * TREE_CHUNK)
		for l in TREE_LODS.size():
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = lod_mesh[l][sp]
			mm.instance_count = counts[k]
			mm.buffer = bufs[k]
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm; mmi.material_override = mat; mmi.position = pos
			mmi.visibility_range_begin = TREE_LODS[l][0]; mmi.visibility_range_end = TREE_LODS[l][1]
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if l == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mmi)
	print("trees: ", cnt)

# ---------------------------------------------------------------- houses
func _houses() -> void:
	var L: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	var wall := BoxMesh.new()
	var roof := PrismMesh.new()
	var mat := StandardMaterial3D.new(); mat.vertex_color_use_as_albedo = true; mat.roughness = 0.85
	var rmat := StandardMaterial3D.new(); rmat.albedo_color = Color(0.9, 0.92, 0.95); rmat.roughness = 0.9
	wall.material = mat; roof.material = rmat
	var mw := MultiMesh.new(); mw.transform_format = MultiMesh.TRANSFORM_3D; mw.use_colors = true; mw.mesh = wall; mw.instance_count = L.size()
	var mr := MultiMesh.new(); mr.transform_format = MultiMesh.TRANSFORM_3D; mr.mesh = roof; mr.instance_count = L.size()
	var body := StaticBody3D.new(); add_child(body)
	var cols := [Color(0.45, 0.12, 0.08), Color(0.75, 0.6, 0.35), Color(0.85, 0.83, 0.78), Color(0.3, 0.22, 0.15), Color(0.55, 0.62, 0.6)]
	var nr := 0
	for i in L.size():
		var B: Dictionary = L[i]
		var w: float = B.w; var dd: float = B.d
		var eave: float = B.eave if B.eave > 0.0 else 5.5
		var rise: float = B.rise if (B.rise > 0.0 or B.flat) else 2.5
		var bas := Basis(Vector3.UP, -float(B.yaw))
		var base := Vector3(B.x, float(B.y) - 0.5, B.z)
		mw.set_instance_transform(i, Transform3D(bas.scaled_local(Vector3(w, eave + 0.5, dd)), base + Vector3(0, (eave + 0.5) / 2, 0)))
		mw.set_instance_color(i, cols[int(abs(hash(i))) % cols.size()])
		if rise > 0.05:
			# PrismMesh: ridge along local z; flag 'flat' = no pitched roof
			var rb := bas if dd >= w else bas * Basis(Vector3.UP, PI / 2)
			var rw := w if dd >= w else dd; var rd := dd if dd >= w else w
			mr.set_instance_transform(nr, Transform3D(rb.scaled_local(Vector3(rw * 1.08, rise, rd * 1.04)), base + Vector3(0, eave + 0.5 + rise / 2, 0)))
			nr += 1
		var cs := CollisionShape3D.new(); var bs := BoxShape3D.new(); bs.size = Vector3(w, eave + rise, dd)
		cs.shape = bs; cs.transform = Transform3D(bas, base + Vector3(0, (eave + rise) / 2, 0)); body.add_child(cs)
	mr.visible_instance_count = nr
	for m in [mw, mr]:
		var mmi := MultiMeshInstance3D.new(); mmi.multimesh = m; add_child(mmi)
	print("houses: ", L.size())

# ---------------------------------------------------------------- vehicles
func _vehicle_scene(path: String) -> Node3D:
	var n: Node3D = load(path).instantiate()
	var mat := StandardMaterial3D.new(); mat.vertex_color_use_as_albedo = true; mat.roughness = 0.7
	var stack: Array = [n]
	while stack.size():
		var c: Node = stack.pop_back()
		if c is MeshInstance3D: c.material_override = mat
		stack.append_array(c.get_children())
	return n

func _tank() -> void:
	tank = CharacterBody3D.new()
	var cs := CollisionShape3D.new(); var bs := BoxShape3D.new(); bs.size = Vector3(3.6, 1.6, 7.0)
	cs.shape = bs; cs.position = Vector3(0, 1.2, 0); tank.add_child(cs)
	tank.floor_max_angle = deg_to_rad(40); tank.floor_snap_length = 1.5
	tank_vis = _vehicle_scene("res://data/leopard.glb"); tank.add_child(tank_vis)
	turret = tank_vis.find_child("Turret", true, false)
	add_child(tank)
	var s: Dictionary = W.start
	tank.position = Vector3(s.x, height_at(s.x, s.z) + 0.5, s.z)
	tank.rotation.y = float(s.yaw)
	cam_yaw = tank.rotation.y
	cam = Camera3D.new(); cam.far = 6000.0; cam.near = 0.1; cam.fov = 65; add_child(cam); cam.current = true
	if t3d: t3d.set_camera(cam)

func _enemy() -> void:
	var s: Dictionary = W.start
	var e := _vehicle_scene("res://data/t72.glb")
	var f := Vector3(-sin(float(s.yaw)), 0, -cos(float(s.yaw)))
	var p := Vector3(s.x, 0, s.z) + f * 25.0 + Vector3(f.z, 0, -f.x) * 6.0
	p.y = height_at(p.x, p.z)
	e.position = p; e.rotation.y = float(s.yaw) + PI
	add_child(e)

func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed:
		if ev.button_index == MOUSE_BUTTON_LEFT: Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif ev.button_index == MOUSE_BUTTON_WHEEL_UP:
			if drone: drone_speed = min(400.0, drone_speed * 1.25)
			else: cam_dist = max(6.0, cam_dist * 0.9)
		elif ev.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if drone: drone_speed = max(2.0, drone_speed / 1.25)
			else: cam_dist = min(60.0, cam_dist * 1.1)
	elif ev is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and drone:
		drone_yaw -= ev.relative.x * 0.003; drone_pitch = clamp(drone_pitch - ev.relative.y * 0.003, -1.5, 1.5)
	elif ev is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		cam_yaw -= ev.relative.x * 0.004; cam_pitch = clamp(cam_pitch - ev.relative.y * 0.004, -1.2, 0.4)
	elif ev is InputEventKey and ev.pressed and not ev.echo:
		if ev.keycode == KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif ev.keycode == KEY_B and not bench_on: _bench_start()
		elif ev.keycode == KEY_F1: hud.visible = not hud.visible
		elif ev.keycode == KEY_F and not bench_on:
			drone = not drone
			if drone: # take off from the chase camera
				drone_yaw = cam.rotation.y; drone_pitch = cam.rotation.x
				cam.position.y += 3.0
		elif ev.keycode == KEY_R and drone: # bring the tank here
			var p := cam.position
			tank.position = Vector3(p.x, height_at(p.x, p.z) + 1.0, p.z); tank.rotation.y = drone_yaw; tank.velocity = Vector3.ZERO; speed = 0.0
			cam_yaw = drone_yaw

func _physics_process(dt: float) -> void:
	if bench_on: return
	if drone: # the tank stands still while the drone flies
		tank.velocity = Vector3(0, tank.velocity.y - 9.81 * dt, 0) if not tank.is_on_floor() else Vector3.ZERO
		tank.move_and_slide(); speed = 0.0
		return
	var thr := Input.get_action_strength("fwd") - Input.get_action_strength("back")
	var steer := Input.get_action_strength("left") - Input.get_action_strength("right")
	var vmax := 18.0 if thr >= 0 else 6.0
	speed = move_toward(speed, thr * vmax, (4.0 if thr != 0.0 else 6.0) * dt)
	tank.rotation.y += steer * (0.7 - 0.25 * clamp(abs(speed) / 18.0, 0.0, 1.0)) * dt
	var fwd := -tank.global_transform.basis.z
	var v := tank.velocity
	v.x = fwd.x * speed; v.z = fwd.z * speed
	v.y = 0.0 if tank.is_on_floor() else v.y - 9.81 * dt
	tank.velocity = v
	tank.move_and_slide()
	# keep out of the ground if the shape ever slips through
	var gy := height_at(tank.position.x, tank.position.z)
	if tank.position.y < gy - 0.3: tank.position.y = gy
	# hull visually follows the terrain slope (the body itself stays upright)
	var p := tank.position; var fx := fwd * 2.8; var rx := Vector3(fwd.z, 0, -fwd.x) * 1.5
	var pitch := atan2(height_at(p.x + fx.x, p.z + fx.z) - height_at(p.x - fx.x, p.z - fx.z), 5.6)
	var roll := atan2(height_at(p.x - rx.x, p.z - rx.z) - height_at(p.x + rx.x, p.z + rx.z), 3.0)
	tank_vis.rotation = tank_vis.rotation.lerp(Vector3(pitch, 0, roll), clamp(dt * 8.0, 0.0, 1.0))

var shot_frames := 0
func _shot(dt: float) -> void:
	# --shot=<file.png> [--shot-t=<bench seconds>]: render one frame (tank view, or the benchmark camera at that time) to a PNG and quit
	var a := OS.get_cmdline_user_args(); var path := ""; var st := -1.0
	for x in a:
		if x.begins_with("--shot="): path = x.substr(7)
		elif x.begins_with("--shot-t="): st = float(x.substr(9))
		elif x.begins_with("--cam="): # x,z,height over ground,yaw,pitch (degrees)
			var c := x.substr(6).split_floats(",")
			cam.position = Vector3(c[0], height_at(c[0], c[1]) + c[2], c[1]); cam.rotation = Vector3(deg_to_rad(c[4]), deg_to_rad(c[3]), 0)
			st = -2.0
	if path == "": return
	if st == -2.0: pass
	elif st >= 0.0:
		var p := _bench_cam(st); var q := _bench_cam(st + 0.6); q.y = p.y - 2.0
		cam.position = p; cam.look_at(q)
	shot_frames += 1
	if shot_frames == 90:
		get_viewport().get_texture().get_image().save_png(path); get_tree().quit()

func _process(dt: float) -> void:
	if bench_on: _bench_step(dt)
	elif drone:
		cam.rotation = Vector3(drone_pitch, drone_yaw, 0)
		var b := cam.global_transform.basis
		var mv := -b.z * (Input.get_action_strength("fwd") - Input.get_action_strength("back")) + b.x * (Input.get_action_strength("right") - Input.get_action_strength("left"))
		if Input.is_key_pressed(KEY_SPACE): mv.y += 1.0
		if Input.is_key_pressed(KEY_C): mv.y -= 1.0
		var v := drone_speed * (4.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
		cam.position += mv.limit_length(1.0) * v * dt
		cam.position.y = max(cam.position.y, height_at(cam.position.x, cam.position.z) + 1.0)
	else:
		# turret turns towards the camera direction at 40 deg/s
		var want := wrapf(cam_yaw - tank.rotation.y, -PI, PI)
		turret.rotation.y = move_toward(turret.rotation.y, want, deg_to_rad(40) * dt) if abs(wrapf(want - turret.rotation.y, -PI, PI)) < PI else want
		var tgt := tank.position + Vector3(0, 2.5, 0)
		var off := Vector3(sin(cam_yaw) * cos(cam_pitch), -sin(cam_pitch), cos(cam_yaw) * cos(cam_pitch)) * cam_dist
		var cp := tgt + off
		cp.y = max(cp.y, height_at(cp.x, cp.z) + 1.0)
		cam.position = cp; cam.look_at(tgt)
		_shot(dt)
	hud_t -= dt
	if hud_t <= 0.0 and hud.visible:
		hud_t = 0.25
		hud.text = "%d fps  (%.2f ms)\n%s / %s\ndraw calls %d   primitives %.2f M\nGPU %.2f ms   CPU %.2f ms\npos %.0f, %.0f   speed %.0f km/h\n%s" % [
			Engine.get_frames_per_second(), 1000.0 / max(1, Engine.get_frames_per_second()),
			RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1e6,
			RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
			RenderingServer.viewport_get_measured_render_time_cpu(get_viewport().get_viewport_rid()) + RenderingServer.get_frame_setup_time_cpu(),
			tank.position.x, tank.position.z, abs(speed) * 3.6,
			"BENCHMARK %.0f s" % (BENCH_TIME - bench_t) if bench_on else ("DRONE %.0f m/s, %.0f m over ground, at %.0f, %.0f  |  WASD fly, Space/C up/down, Shift x4, wheel speed, R tank here, F back to tank" % [drone_speed, cam.position.y - height_at(cam.position.x, cam.position.z), cam.position.x, cam.position.z] if drone else "WASD drive, mouse look (click), F drone, B benchmark")]

func _hud() -> void:
	var cl := CanvasLayer.new(); add_child(cl)
	hud = Label.new(); hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_color", Color.WHITE); hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	hud.add_theme_constant_override("shadow_offset_x", 1); hud.add_theme_constant_override("shadow_offset_y", 1)
	cl.add_child(hud)

# ---------------------------------------------------------------- benchmark
# Scripted camera: a 40 s loop at 6 m over the ground on a 500 m circle around the start (forest, houses, open fields), looking ahead.
func _bench_start() -> void:
	print("bench start")
	bench_on = true; bench_t = 0.0; bench_dt = PackedFloat32Array(); bench_dc = 0.0; bench_prim = 0.0; bench_gpu = 0.0; bench_n = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

func _bench_cam(t: float) -> Vector3:
	var s: Dictionary = W.start
	var a := t / BENCH_TIME * TAU
	var c := Vector3(float(s.x), 0, float(s.z)) + Vector3(cos(a), 0, sin(a)) * 500.0 - Vector3(500.0, 0, 0)
	c.y = height_at(c.x, c.z) + 6.0
	return c

func _bench_step(dt: float) -> void:
	bench_t += dt
	var p := _bench_cam(bench_t); var q := _bench_cam(bench_t + 0.6)
	q.y = p.y - 2.0
	cam.position = p; cam.look_at(q)
	if bench_t > BENCH_WARMUP:
		bench_dt.append(dt)
		bench_dc += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		bench_prim += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		bench_gpu += RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
		bench_n += 1
	if bench_t >= BENCH_TIME: _bench_end()

func _bench_end() -> void:
	bench_on = false
	var s := bench_dt.duplicate(); s.sort()
	var n := s.size()
	var sum := 0.0
	for x in s: sum += x
	var avg := sum / n
	var p99: float = s[min(n - 1, int(n * 0.99))]
	var p50: float = s[n / 2]
	var res := "BENCH renderer=%s driver=%s gpu=%s res=%s frames=%d avg_fps=%.1f median_fps=%.1f low1pct_fps=%.1f worst_ms=%.2f avg_gpu_ms=%.2f avg_draw_calls=%.0f avg_primitives=%.2fM load_ms=%s" % [
		RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name(),
		str(get_viewport().get_visible_rect().size), n, 1.0 / avg, 1.0 / p50, 1.0 / p99, s[n - 1] * 1000.0, bench_gpu / bench_n,
		bench_dc / bench_n, bench_prim / bench_n / 1e6, str(load_ms)]
	print(res)
	var f := FileAccess.open("user://bench.txt", FileAccess.WRITE)
	if f: f.store_line(res); f.close()
	hud.text = res.replace(" ", "\n")
	hud_t = 30.0
	if bench_quit: get_tree().quit()
