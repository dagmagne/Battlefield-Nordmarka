@tool
extends StaticBody3D
# One house: walls (box) + pitched roof (prism, ridge along the longer side) + a box collider. Edit size, colour and roof in the inspector;
# move and rotate it like any node. The meshes and materials are shared between all houses (see house_res.gd).

@export var width := 8.0: set = _set_w
@export var depth := 10.0: set = _set_d
@export var eave := 5.5: set = _set_e # wall height above the ground
@export var rise := 2.5: set = _set_r # roof height above the eave; 0 = flat roof
@export_range(0, 4) var colour := 0: set = _set_c

func _set_w(v): width = v; _rebuild()
func _set_d(v): depth = v; _rebuild()
func _set_e(v): eave = v; _rebuild()
func _set_r(v): rise = v; _rebuild()
func _set_c(v): colour = v; _rebuild()

func _ready() -> void: _rebuild()

func _rebuild() -> void:
	if not is_inside_tree(): return
	var R = preload("res://world/house_res.gd")
	var walls: MeshInstance3D = get_node_or_null("Walls")
	if walls == null:
		walls = MeshInstance3D.new(); walls.name = "Walls"; add_child(walls)
		var roof := MeshInstance3D.new(); roof.name = "Roof"; add_child(roof)
		var cs := CollisionShape3D.new(); cs.name = "Shape"; cs.shape = BoxShape3D.new(); add_child(cs)
		for c in [walls, roof]: c.visibility_range_end = 1600.0
	var roof: MeshInstance3D = $Roof
	var cs: CollisionShape3D = $Shape
	walls.mesh = R.BOX; walls.material_override = R.wall_mat(colour)
	walls.scale = Vector3(width, eave + 0.5, depth); walls.position = Vector3(0, (eave + 0.5) / 2 - 0.5, 0)
	roof.visible = rise > 0.05
	roof.mesh = R.PRISM; roof.material_override = R.ROOF_MAT
	var along_d := depth >= width
	roof.rotation = Vector3(0, 0 if along_d else PI / 2, 0)
	roof.scale = Vector3((width if along_d else depth) * 1.08, max(rise, 0.01), (depth if along_d else width) * 1.04)
	roof.position = Vector3(0, eave + max(rise, 0.01) / 2, 0)
	(cs.shape as BoxShape3D).size = Vector3(width, eave + rise, depth)
	cs.position = Vector3(0, (eave + rise) / 2 - 0.5, 0)
