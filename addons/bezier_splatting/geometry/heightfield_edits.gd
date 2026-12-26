class_name BezierHeightfieldEdits
extends RefCounted
## Solve deltas in tensor products of the constant and slope modes of each seam.
## Addresses are row-major patch index times 16 plus row-major local control index.
const Patch = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const MAX_SELECTION := 64
const MAX_HEIGHT := BezierTerrainAsset.Semantics.MAX_COORDINATE

class Result:
	var changes: Dictionary[String, PackedFloat64Array] = {}
	var error: String

static func logical_address(address: int, grid: Vector2i, continuity: String) -> int:
	if continuity == "unconstrained":
		return address
	var patch := address / 16
	var u := address % 4
	var v := (address % 16) / 4
	if u == 0 and patch % grid.x > 0:
		patch -= 1
		u = 3
	if v == 0 and patch >= grid.x:
		patch -= grid.x
		v = 3
	return patch * 16 + v * 4 + u

static func coupled_charts(address: int, grid: Vector2i, continuity: String) -> Array[int]:
	var patch := address / 16
	var x := _axis(patch % grid.x, address % 4, grid.x, continuity)
	var z := _axis(patch / grid.x, (address % 16) / 4, grid.y, continuity)
	var charts: Array[int] = [patch]
	for v in [z[0], z[-1]]:
		for u in [x[0], x[-1]]:
			var index := _address(u, v, grid.x) / 16
			if not charts.has(index):
				charts.append(index)
	return charts

static func solve(asset: BezierTerrainAsset, continuity: String, requests: Dictionary[int, float]) -> Result:
	if asset == null or not asset.is_valid() or requests.size() > MAX_SELECTION \
			or continuity not in ["c0", "c1", "unconstrained"]:
		return _failure("Unsupported terrain or more than 64 controls.")
	var grid := asset.grid_dimensions()
	var addresses := requests.keys()
	addresses.sort()
	var groups: Dictionary[int, Dictionary] = {}
	for address: int in addresses:
		var delta := requests[address]
		if address < 0 or address >= asset.patch_count() * 16 or not is_finite(delta) or absf(delta) > 2.0 * MAX_HEIGHT:
			return _failure("Control or height delta is out of range.")
		var patch := address / 16
		var x := _axis(patch % grid.x, address % 4, grid.x, continuity)
		var z := _axis(patch / grid.x, (address % 16) / 4, grid.y, continuity)
		var key := _address(x[0], z[0], grid.x)
		if not groups.has(key):
			groups[key] = {"x":x, "z":z, "requests":{}}
		groups[key].requests[address] = delta
	var affected: Dictionary[int, PackedFloat64Array] = {}
	for group: Dictionary in groups.values():
		if not _solve_group(asset, grid.x, group, affected):
			return _failure("The selected heights conflict across a seam or exceed the supported range.")
	if not _validate_edges(asset, continuity, affected):
		return _failure("An affected edge exceeds the declared continuity tolerance.")
	var result := Result.new()
	for index: int in affected:
		if affected[index] != asset.patch_heights(index):
			result.changes[asset.patch_id(index)] = affected[index]
	return result

# Across a C1 seam the four occurrences have delta (b-d,b,b,b+d).
# Distinct seams never share an inner-row occurrence in a cubic patch.
static func _axis(chart: int, local: int, count: int, continuity: String) -> PackedInt32Array:
	var index := chart * 4 + local
	if continuity == "unconstrained":
		return PackedInt32Array([index])
	if continuity == "c1" and ((local <= 1 and chart > 0) or (local >= 2 and chart + 1 < count)):
		var start := chart * 4 - 2 if local <= 1 else chart * 4 + 2
		return PackedInt32Array([start, start + 1, start + 2, start + 3])
	if local == 0 and chart > 0:
		return PackedInt32Array([index - 1, index])
	if local == 3 and chart + 1 < count:
		return PackedInt32Array([index, index + 1])
	return PackedInt32Array([index])

static func _address(x: int, z: int, columns: int) -> int:
	return ((z / 4) * columns + x / 4) * 16 + (z % 4) * 4 + x % 4

static func _basis(x: PackedInt32Array, z: PackedInt32Array, i: int, j: int) -> PackedFloat64Array:
	var row := PackedFloat64Array([1.0])
	var sx := float(int(i == 3) - int(i == 0)) * sqrt(2.0)
	var sz := float(int(j == 3) - int(j == 0)) * sqrt(2.0)
	if x.size() == 4:
		row.append(sx)
	if z.size() == 4:
		row.append(sz)
		if x.size() == 4:
			row.append(sx * sz)
	return row

static func _dot(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var sum := 0.0
	for k in a.size():
		sum += a[k] * b[k]
	return sum

static func _solve_group(asset: BezierTerrainAsset, columns: int, group: Dictionary,
		affected: Dictionary[int, PackedFloat64Array]) -> bool:
	var x: PackedInt32Array = group.x
	var z: PackedInt32Array = group.z
	var requests: Dictionary = group.requests
	var solution := _basis(x, z, 0, 0)
	solution.fill(0.0)
	var equations: Array[PackedFloat64Array] = []
	for j in z.size():
		for i in x.size():
			var address := _address(x[i], z[j], columns)
			if not requests.has(address):
				continue
			var row := _basis(x, z, i, j)
			var residual: float = requests[address] - _dot(row, solution)
			for equation in equations:
				var projection := _dot(row, equation)
				for k in row.size():
					row[k] -= projection * equation[k]
			var length := sqrt(_dot(row, row))
			if length < 1e-10:
				if absf(residual) > 1e-9:
					return false
				continue
			for k in row.size():
				row[k] /= length
				solution[k] += row[k] * residual / length
			equations.append(row)
	for j in z.size():
		for i in x.size():
			var address := _address(x[i], z[j], columns)
			var index := address / 16
			var delta := _dot(_basis(x, z, i, j), solution)
			if delta == 0.0:
				continue
			if not affected.has(index):
				affected[index] = asset.patch_heights(index)
			var values := affected[index]
			var height := values[address % 16] + delta
			if not is_finite(height) or absf(height) > MAX_HEIGHT:
				return false
			values[address % 16] = height
			affected[index] = values
	return true

static func _validate_edges(asset: BezierTerrainAsset, continuity: String,
		affected: Dictionary[int, PackedFloat64Array]) -> bool:
	if continuity == "unconstrained":
		return true
	var grid := asset.grid_dimensions()
	var step := asset.patch_size_in_source_units()
	for index: int in affected:
		var neighbors := [index - 1 if index % grid.x > 0 else -1,
			index + 1 if index % grid.x + 1 < grid.x else -1,
			index - grid.x if index >= grid.x else -1,
			index + grid.x if index + grid.x < asset.patch_count() else -1]
		var patch := Patch.create(affected[index])
		for side in 4:
			var neighbor: int = neighbors[side]
			if neighbor < 0:
				continue
			var other := Patch.create(affected[neighbor] if affected.has(neighbor) else asset.patch_heights(neighbor))
			var here: String = ["u0", "u1", "v0", "v1"][side]
			var there: String = ["u1", "u0", "v1", "v0"][side]
			var a: PackedFloat64Array = patch.edge(here)
			var b: PackedFloat64Array = other.edge(there)
			var da: PackedFloat64Array = patch.inward_edge(here)
			var db: PackedFloat64Array = other.inward_edge(there)
			for k in 4:
				if absf(a[k] - b[k]) > 1e-9:
					return false
				if continuity == "c1" and absf(da[k] + db[k]) / step > 1e-6:
					return false
			for k in 3:
				if continuity == "c1" and absf(3.0 * ((a[k+1]-a[k])-(b[k+1]-b[k]))) / step > 1e-6:
					return false
	return true

static func _failure(message: String) -> Result:
	var result := Result.new()
	result.error = message
	return result
