@tool
extends Node3D
# Parent of all houses. "Snap to terrain" puts every house back on the Terrain3D surface (after sculpting).
@export_tool_button("Snap houses to terrain") var snap_btn = snap

func snap() -> void:
	var t = get_parent().get_node_or_null("Terrain3D")
	if t == null: return
	var n := 0
	for h in get_children():
		var p: Vector3 = h.global_position
		var y: float = t.data.get_height(p)
		if not is_nan(y): h.global_position.y = y; n += 1
	print("snapped %d houses" % n)
