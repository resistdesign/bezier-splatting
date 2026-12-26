@tool
class_name BezierTerrainAsset
extends Resource
## Imported snapshot of one scalar object. Source units and binary64 controls are retained.

const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Semantics = preload("res://addons/bezier_splatting/contract/asset_semantics.gd")
const STORAGE_VERSION: int = 1
var _evaluator: Grid

@export_storage var _storage: Dictionary:
	set(value):
		_storage = value
		_evaluator = null
		emit_changed()
		notify_property_list_changed()


func is_valid() -> bool:
	return (_storage.get("version") == STORAGE_VERSION
		and _storage.get("kind") == "heightfield"
		and _storage.ids.size() == _storage.columns * _storage.rows
		and _storage.heights.size() == 16 * _storage.ids.size())


func geometry_kind() -> String:
	return _storage.get("kind", "")


func patch_count() -> int:
	return _storage.ids.size() if is_valid() else 0


func grid_dimensions() -> Vector2i:
	return Vector2i(_storage.columns, _storage.rows) if is_valid() else Vector2i.ZERO


func patch_size_in_source_units() -> float:
	return _storage.patch_size if is_valid() else 0.0


func patch_id(index: int) -> String:
	return _storage.ids[index] if index >= 0 and index < patch_count() else ""


func patch_heights(index: int) -> PackedFloat64Array:
	if index < 0 or index >= patch_count():
		return PackedFloat64Array()
	return _storage.heights.slice(index * 16, (index + 1) * 16)


func bounds_in_source_units() -> PackedFloat64Array:
	var bounds: PackedFloat64Array = _storage.get("bounds", PackedFloat64Array())
	return bounds.duplicate() if is_valid() else PackedFloat64Array()


## Create an isolated snapshot with the same topology, placements and source revision.
func with_patch_edits(changes: Dictionary[String, PackedFloat64Array]) -> BezierTerrainAsset:
	var count := patch_count()
	if count == 0 or changes.size() > count:
		return null
	if changes.is_empty():
		return self
	var remaining := changes.size()
	var ids: PackedStringArray = _storage.ids
	var controls: PackedFloat64Array = _storage.heights.duplicate()
	var by_index: Dictionary[int, PackedFloat64Array] = {}
	for index in count:
		if not changes.has(ids[index]):
			continue
		var heights := changes[ids[index]]
		if heights.size() != 16:
			return null
		for i in 16:
			var height := heights[i]
			if not is_finite(height) or absf(height) > Semantics.MAX_COORDINATE:
				return null
			controls[index * 16 + i] = height
		by_index[index] = heights
		remaining -= 1
	if remaining != 0:
		return null
	var bounds := bounds_in_source_units()
	bounds[1] = INF
	bounds[4] = -INF
	for height in controls:
		bounds[1] = minf(bounds[1], height)
		bounds[4] = maxf(bounds[4], height)
	var snapshot := BezierTerrainAsset.new()
	snapshot.resource_name = resource_name
	var storage := _storage.duplicate()
	storage.heights = controls
	storage.bounds = bounds
	snapshot._storage = storage
	if _evaluator != null:
		snapshot._evaluator = _evaluator.with_patch_edits(by_index, bounds)
	return snapshot


func meters_per_unit() -> float:
	return _storage.context.metersPerUnit if is_valid() else 1.0


func metadata() -> Dictionary:
	if not is_valid():
		return {}
	return _storage.context.duplicate(true)


func create_evaluator() -> Grid:
	if not is_valid():
		return null
	if _evaluator != null:
		return _evaluator
	var patches: Array[Dictionary] = []
	for index in patch_count():
		patches.append({"id": patch_id(index), "heights": Array(patch_heights(index))})
	_evaluator = Grid.create({
		"kind": geometry_kind(), "origin": _storage.origin, "patchSize": _storage.patch_size,
		"columns": _storage.columns, "rows": _storage.rows, "patches": patches,
	})
	return _evaluator


func has_placement(id: String) -> bool:
	return is_valid() and (id.is_empty() or _storage.placements.has(id))


func geometry_to_local(id: String = "") -> Transform3D:
	if not has_placement(id):
		return Transform3D.IDENTITY
	var units: float = meters_per_unit()
	var scale_basis := Basis.from_scale(Vector3.ONE * units)
	if id.is_empty():
		return Transform3D(scale_basis, Vector3.ZERO)
	var value: Dictionary = _storage.placements[id]
	var b: Array = value.basis
	var basis := Basis(Vector3(b[0], b[3], b[6]), Vector3(b[1], b[4], b[7]), Vector3(b[2], b[5], b[8]))
	var translation: Array = value.translation
	return Transform3D(scale_basis * basis, Vector3(translation[0] * units, translation[1] * units, translation[2] * units))


func _get_property_list() -> Array[Dictionary]:
	var readonly: int = PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_READ_ONLY
	return [
		{"name": "source_object", "type": TYPE_STRING, "usage": readonly},
		{"name": "patch_grid", "type": TYPE_VECTOR2I, "usage": readonly},
		{"name": "patch_size_source_units", "type": TYPE_FLOAT, "usage": readonly},
		{"name": "extent_source_units", "type": TYPE_PACKED_FLOAT64_ARRAY, "usage": readonly},
		{"name": "source_meters_per_unit", "type": TYPE_FLOAT, "usage": readonly},
	]


func _get(property: StringName) -> Variant:
	match property:
		"source_object": return _storage.get("context", {}).get("objectId", "")
		"patch_grid": return grid_dimensions()
		"patch_size_source_units": return patch_size_in_source_units()
		"extent_source_units": return bounds_in_source_units()
		"source_meters_per_unit": return meters_per_unit()
	return null
