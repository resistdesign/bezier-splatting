extends RefCounted
## Axis-aligned scalar grid, local X/Z expressed in scene units.
## Construct from a validated contract geometry (or migrate legacy first).

const Patch = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const OPPOSITE_EDGE := {"u0":"u1", "u1":"u0", "v0":"v1", "v1":"v0"}

class Sample:
	var index: int
	var u: float
	var v: float
	var height: float
	var dx: float
	var dz: float
	var dxx: float
	var dxz: float
	var dzz: float
	var normal: PackedFloat64Array

var _origin: PackedFloat64Array
var _step: float
var _columns: int
var _rows: int
var _patches: Array[Patch] = []
var _ids: Array[String] = []
var _bounds: PackedFloat64Array

func dimensions() -> Vector2i:
	return Vector2i(_columns, _rows)

func patch_size() -> float:
	return _step

func patch_id(index: int) -> String:
	return _ids[index] if index >= 0 and index < _ids.size() else ""


static func create(geometry: Dictionary) -> RefCounted:
	if geometry.get("kind") != "heightfield":
		return null
	var grid := new()
	grid._origin = PackedFloat64Array(geometry["origin"])
	grid._step = geometry["patchSize"]
	grid._columns = int(geometry["columns"])
	grid._rows = int(geometry["rows"])
	if grid._step <= 0.0 or grid._columns <= 0 or grid._rows <= 0 or geometry["patches"].size() != grid._columns*grid._rows:
		return null
	for record: Dictionary in geometry["patches"]:
		var patch: Patch = Patch.create(PackedFloat64Array(record["heights"]))
		if patch == null:
			return null
		grid._patches.append(patch)
		grid._ids.append(record["id"])
	grid._bounds = grid._compute_bounds()
	return grid


func patch_at(index: int) -> Patch:
	return _patches[index] if index >= 0 and index < _patches.size() else null

## Retain immutable evaluated patches across revision-scoped coefficient edits.
func with_patch_edits(changes: Dictionary[int, PackedFloat64Array], bounds_hint: PackedFloat64Array) -> RefCounted:
	var next := new()
	next._origin = _origin
	next._step = _step
	next._columns = _columns
	next._rows = _rows
	next._ids = _ids
	next._patches = _patches.duplicate()
	next._bounds = bounds_hint.duplicate()
	for index in changes:
		next._patches[index] = Patch.create(changes[index])
	return next


func query(x: float, z: float, horner: bool = false) -> Sample:
	if not is_finite(x) or not is_finite(z):
		return null
	var end_x: float = _origin[0]+_columns*_step
	var end_z: float = _origin[1]+_rows*_step
	if x < _origin[0] or x > end_x or z < _origin[1] or z > end_z:
		return null
	var gx: float = (x-_origin[0])/_step
	var gz: float = (z-_origin[1])/_step
	# Right/up patch owns an interior seam; final patch owns the outer boundary.
	var i: int = mini(floori(gx),_columns-1)
	var j: int = mini(floori(gz),_rows-1)
	var u: float = minf(gx-i,1.0)
	var v: float = minf(gz-j,1.0)
	var index: int = j*_columns+i
	var jet: Patch.Jet = _patches[index].evaluate(u,v,horner)
	if jet == null:
		return null
	var sample := Sample.new()
	sample.index = index
	sample.u = u
	sample.v = v
	sample.height = jet.value
	sample.dx = jet.du/_step
	sample.dz = jet.dv/_step
	sample.dxx = jet.duu/_step/_step
	sample.dxz = jet.duv/_step/_step
	sample.dzz = jet.dvv/_step/_step
	var scale: float = maxf(1.0,maxf(absf(sample.dx),absf(sample.dz)))
	var n := PackedFloat64Array([-sample.dx/scale,1.0/scale,-sample.dz/scale])
	var length: float = sqrt(n[0]*n[0]+n[1]*n[1]+n[2]*n[2])
	sample.normal = PackedFloat64Array([n[0]/length,n[1]/length,n[2]/length])
	return sample


func bounds() -> PackedFloat64Array:
	return _bounds.duplicate()

func _compute_bounds() -> PackedFloat64Array:
	var lo: float = INF
	var hi: float = -INF
	for patch: Patch in _patches:
		var b := patch.bounds()
		lo = minf(lo,b[0])
		hi = maxf(hi,b[1])
	return PackedFloat64Array([_origin[0],lo,_origin[1],_origin[0]+_columns*_step,hi,_origin[1]+_rows*_step])


func second_bounds(index: int) -> PackedFloat64Array:
	var patch := patch_at(index)
	if patch == null:
		return PackedFloat64Array()
	var result := patch.second_bounds()
	for i in 3:
		result[i] = result[i]/_step/_step
	return result


func neighbor(index: int, side: String) -> int:
	if index < 0 or index >= _patches.size():
		return -1
	match side:
		"u0": return index-1 if index%_columns > 0 else -1
		"u1": return index+1 if index%_columns < _columns-1 else -1
		"v0": return index-_columns if index >= _columns else -1
		"v1": return index+_columns if index < _patches.size()-_columns else -1
	return -1


func seam_errors() -> Dictionary:
	var height: float = 0.0
	var slope: float = 0.0
	var count: int = 0
	for i in _patches.size():
		for side: String in ["u1","v1"]:
			var other: int = neighbor(i,side)
			if other < 0:
				continue
			var errors := seam_pair_errors(_patches[i], _patches[other], side, _step)
			height = maxf(height, errors[0])
			slope = maxf(slope, errors[1])
			count += 1
	return {"edges":count,"c0":height,"c1":slope}

## Binary64 physical seam errors, shared by full and local document validation.
static func seam_pair_errors(patch: Patch, other: Patch, side: String, step: float) -> PackedFloat64Array:
	var a := patch.edge(side)
	var b := other.edge(OPPOSITE_EDGE[side])
	var da := patch.inward_edge(side)
	var db := other.inward_edge(OPPOSITE_EDGE[side])
	var height := 0.0
	var slope := 0.0
	for k in 4:
		height = maxf(height, absf(a[k] - b[k]))
		slope = maxf(slope, absf(da[k] + db[k]) / step)
	for k in 3:
		slope = maxf(slope, absf(3.0 * ((a[k+1] - a[k]) - (b[k+1] - b[k]))) / step)
	return PackedFloat64Array([height, slope])
