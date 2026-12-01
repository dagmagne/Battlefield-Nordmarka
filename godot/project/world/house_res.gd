@tool
# Shared meshes and materials for house.gd (one set for all ~3800 houses).
static var BOX := BoxMesh.new()
static var PRISM := PrismMesh.new()
static var ROOF_MAT := _mat(Color(0.9, 0.92, 0.95))
static var _walls := []
const COLS := [Color(0.45, 0.12, 0.08), Color(0.75, 0.6, 0.35), Color(0.85, 0.83, 0.78), Color(0.3, 0.22, 0.15), Color(0.55, 0.62, 0.6)]

static func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new(); m.albedo_color = c; m.roughness = 0.85; return m

static func wall_mat(i: int) -> StandardMaterial3D:
	if _walls.is_empty(): for c in COLS: _walls.append(_mat(c))
	return _walls[clampi(i, 0, COLS.size() - 1)]
