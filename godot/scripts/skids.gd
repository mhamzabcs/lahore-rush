extends Node3D
## Tyre marks: a ring buffer of dark quads laid behind the rear wheels while drifting / handbraking /
## hard braking (port of the web build's skids in src/30_game.js). 900 segments, cleared on reset.

const N := 900
const HALF_W := 0.13

var _mi: MeshInstance3D
var _mesh: ArrayMesh
var _verts := PackedVector3Array()
var _idx := PackedInt32Array()
var _last: Array = [null, null]
var _n := 0
var _dirty := false


func _ready() -> void:
	name = "Skids"
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.012, 0.012, 0.016, 0.8)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_verts.resize(N * 4)
	_idx.resize(N * 6)
	for i in N:
		var v := i * 4
		var b := i * 6
		_idx[b] = v
		_idx[b + 1] = v + 1
		_idx[b + 2] = v + 2
		_idx[b + 3] = v + 2
		_idx[b + 4] = v + 1
		_idx[b + 5] = v + 3
	_mesh = ArrayMesh.new()
	_mi = MeshInstance3D.new()
	_mi.mesh = _mesh
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mi.extra_cull_margin = 10000.0
	add_child(_mi)
	_rebuild(mat)


func _rebuild(mat: Material) -> void:
	_mesh.clear_surfaces()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts
	arrays[Mesh.ARRAY_INDEX] = _idx
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh.surface_set_material(0, mat)
	_mi.material_override = mat


func clear() -> void:
	_verts.fill(Vector3.ZERO)
	_last[0] = null
	_last[1] = null
	_n = 0
	_dirty = true


## Lay marks behind the rear wheels. `xf` = car render transform (interpolated), `ground_y` = road height.
func lay(on: bool, xf: Transform3D, ground_y: float) -> void:
	var any := false
	for k in 2:
		if not on:
			_last[k] = null
			continue
		var side := 0.91 if k == 0 else -0.91
		var wp: Vector3 = xf * Vector3(side, 0.0, 1.4)
		var y := ground_y + 0.03
		var x := wp.x
		var z := wp.z
		var l = _last[k]
		if l != null:
			var lx: float = l.x
			var lz: float = l.z
			var dx := x - lx
			var dz := z - lz
			var d := sqrt(dx * dx + dz * dz)
			if d < 0.4:
				continue
			var m := HALF_W / d
			var q := (_n % N) * 4
			_verts[q] = Vector3(lx + dz * m, l.y, lz - dx * m)
			_verts[q + 1] = Vector3(lx - dz * m, l.y, lz + dx * m)
			_verts[q + 2] = Vector3(x + dz * m, y, z - dx * m)
			_verts[q + 3] = Vector3(x - dz * m, y, z + dx * m)
			_n += 1
			any = true
		_last[k] = Vector3(x, y, z)
	if any:
		_dirty = true


func _process(_delta: float) -> void:
	if _dirty:
		_dirty = false
		_mi.visible = true
		_rebuild(_mi.material_override)
