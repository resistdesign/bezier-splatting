extends RefCounted
## Cooperative, single-owner generation. Each work unit is one knot or patch row.

const FieldV1 = preload("res://addons/bezier_splatting/generation/world_explorer_v1.gd")
const Patch = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const VERSION: String = "1"
const PRESETS: Array[String] = ["original", "lake", "hills", "river", "islands", "ridges"]
const WORLD_SIZES: Array[int] = [24, 48, 96, 192, 384]
const GRIDS: Array[int] = [6, 12, 18, 24, 48, 96]

enum Status { RUNNING, COMPLETE, CANCELLED, FAILED }

var _status: Status = Status.FAILED
var _error: String
var _options: Dictionary
var _material: String
var _field: FieldV1
var _knots: PackedFloat64Array
var _patches: Array[Dictionary] = []
var _grid: int
var _side: int
var _origin: float
var _step: float
var _row: int
var _total_rows: int
var _active_usec: int
var _peak_numeric_bytes: int
var _low: float = INF
var _high: float = -INF


func _init(version: String, options: Dictionary, material_id: String) -> void:
	var started: int = Time.get_ticks_usec()
	_error = _validate(version, options, material_id)
	if _error.is_empty():
		_options = options.duplicate()
		_material = material_id
		_grid = int(options.grid)
		_side = _grid + 3
		_total_rows = _grid + _side
		_origin = -float(options.size) / 2.0
		_step = float(options.size) / _grid
		_field = FieldV1.new(_options)
		_knots.resize(_side * _side)
		_peak_numeric_bytes = _knots.size() * 8
		_status = Status.RUNNING
	_active_usec = Time.get_ticks_usec() - started


static func _validate(version: String, options: Dictionary, material_id: String) -> String:
	if version != VERSION:
		return "Unsupported landscape generator version."
	if options.size() != 7 or not options.get("preset") is String or not options.preset in PRESETS:
		return "Expected a supported preset and seven generator settings."
	if not _in_range(options.get("seed"), 0.0, 4294967295.0, true):
		return "Seed must be an unsigned 32-bit integer."
	if (not _in_range(options.get("size"), 24.0, 384.0, true) or not int(options.size) in WORLD_SIZES
			or not _in_range(options.get("grid"), 6.0, 96.0, true) or not int(options.grid) in GRIDS):
		return "Unsupported v9 world size or patch grid."
	if (not _in_range(options.get("relief"), 0.30, 2.0) or not _in_range(options.get("scale"), 0.55, 1.65)
			or not _in_range(options.get("detail"), 0.0, 1.0)):
		return "Relief, scale or detail is outside the v9 range."
	var id_pattern := RegEx.create_from_string("^[a-z][a-z0-9_-]{0,63}$")
	var id_match := id_pattern.search(material_id)
	if id_match == null or id_match.get_end() != material_id.length():
		return "Expected a portable material ID."
	return ""


static func _in_range(value: Variant, low: float, high: float, integer: bool = false) -> bool:
	if not (value is int or value is float):
		return false
	var number: float = float(value)
	return is_finite(number) and number >= low and number <= high and (not integer or number == floor(number))


func advance(rows: int = 1) -> Status:
	var started: int = Time.get_ticks_usec()
	if _status != Status.RUNNING:
		return _status
	for i in clampi(rows, 0, _total_rows - _row):
		if _row < _side:
			for x in _side:
				_knots[_row * _side + x] = _field.height(_origin + (x - 1) * _step, _origin + (_row - 1) * _step)
		else:
			for x in _grid:
				if not _append_patch(x, _row - _side):
					_status = Status.FAILED
					_error = "Coefficient conversion produced an invalid patch."
					_release_work()
					_patches.clear()
					_active_usec += Time.get_ticks_usec() - started
					return _status
		_row += 1
	if _row == _total_rows:
		_status = Status.COMPLETE
		_release_work()
	_active_usec += Time.get_ticks_usec() - started
	return _status


func cancel() -> void:
	if _status != Status.RUNNING:
		return
	var started: int = Time.get_ticks_usec()
	_status = Status.CANCELLED
	_release_work()
	_patches.clear()
	_active_usec += Time.get_ticks_usec() - started


func status() -> Status:
	return _status


func error_message() -> String:
	return _error


func geometry() -> Dictionary:
	if _status != Status.COMPLETE:
		return {}
	var parameters: Dictionary = _options.duplicate()
	parameters.erase("size")
	parameters.erase("grid")
	return {
		"kind": "heightfield", "origin": [_origin, _origin], "patchSize": _step,
		"columns": _grid, "rows": _grid, "materialId": _material, "patches": _patches.duplicate(true),
		"generator": {"id": "world-explorer", "version": VERSION, "parameters": parameters},
	}


func bounds() -> PackedFloat64Array:
	if _status != Status.COMPLETE:
		return PackedFloat64Array()
	var end: float = _origin + _grid * _step
	return PackedFloat64Array([_origin, _low, _origin, end, _high, end])


func metrics() -> Dictionary:
	return {
		"active_usec": _active_usec, "completed_rows": _row, "total_rows": _total_rows,
		"retained_numeric_bytes": (_knots.size() + 16 * _patches.size()) * 8,
		"peak_numeric_bytes": _peak_numeric_bytes,
	}


func _release_work() -> void:
	_knots.clear()
	_field = null


static func _convert(a: float, b: float, c: float, d: float) -> PackedFloat64Array:
	return PackedFloat64Array([b, b + (c - a) / 6.0, c - (d - b) / 6.0, c])


func _append_patch(x: int, z: int) -> bool:
	var rows: Array[PackedFloat64Array] = []
	for j in 4:
		var start: int = (z + j) * _side + x
		rows.append(_convert(_knots[start], _knots[start + 1], _knots[start + 2], _knots[start + 3]))
	var net := PackedFloat64Array()
	net.resize(16)
	for i in 4:
		var column := _convert(rows[0][i], rows[1][i], rows[2][i], rows[3][i])
		for j in 4:
			net[j * 4 + i] = column[j]
	var patch: Patch = Patch.create(net)
	if patch == null:
		return false
	var hull := patch.bounds()
	_low = minf(_low, hull[0])
	_high = maxf(_high, hull[1])
	_patches.append({"id": "patch-%d-%d" % [z, x], "heights": Array(net)})
	_peak_numeric_bytes = maxi(_peak_numeric_bytes, (_knots.size() + 16 * _patches.size()) * 8)
	return true
