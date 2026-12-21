@tool
class_name BezierTerrain3D
extends Node3D
## A scene-owned terrain instance. Geometry consumers subscribe to terrain_changed.

const Asset = preload("res://addons/bezier_splatting/runtime/terrain_asset.gd")

signal terrain_changed

@export var asset: Asset:
	set(value):
		if asset == value:
			return
		_disconnect()
		asset = value
		if is_inside_tree():
			_connect()
		_invalidate()

@export var placement_id: String:
	set(value):
		if placement_id == value:
			return
		placement_id = value
		_invalidate()

@export var material_override: Material:
	set(value):
		if material_override == value:
			return
		material_override = value
		_invalidate()


func _enter_tree() -> void:
	_connect()
	_schedule_rebuild()


func _exit_tree() -> void:
	_disconnect()


func is_configured() -> bool:
	return asset != null and asset.has_placement(placement_id)


func geometry_to_world() -> Transform3D:
	return global_transform * asset.geometry_to_local(placement_id) if is_configured() else global_transform


func _get_configuration_warnings() -> PackedStringArray:
	if asset == null:
		return PackedStringArray(["Assign an imported Bézier terrain resource."])
	if not asset.is_valid():
		return PackedStringArray(["The terrain resource is empty or has an unsupported storage version."])
	if not asset.has_placement(placement_id):
		return PackedStringArray(["The selected placement is absent from the imported object."])
	return PackedStringArray()


func _connect() -> void:
	if asset != null and not asset.changed.is_connected(_invalidate):
		asset.changed.connect(_invalidate)


func _disconnect() -> void:
	if asset != null and asset.changed.is_connected(_invalidate):
		asset.changed.disconnect(_invalidate)


func _invalidate() -> void:
	update_configuration_warnings()
	terrain_changed.emit()
	_schedule_rebuild()


const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
var _batches: Batches
var _rebuild_pending: bool

@export_range(1,64) var density: int = 32:
	set(value):
		density = clampi(value,1,64)
		_schedule_rebuild()

@export var exact_normals: bool = true:
	set(value):
		exact_normals = value
		_update_diagnostics()

@export var cell_boundaries: bool = false:
	set(value):
		cell_boundaries = value
		_update_diagnostics()

@export var reference_triangles: bool = false:
	set(value):
		reference_triangles = value
		_schedule_rebuild()


func _schedule_rebuild() -> void:
	if is_inside_tree() and not Engine.is_editor_hint() and not _rebuild_pending:
		_rebuild_pending = true
		_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_pending = false
	if not is_inside_tree():
		return
	if is_instance_valid(_batches):
		_batches.free()
		_batches = null
	if not is_configured():
		return
	var dimensions := asset.grid_dimensions()
	if dimensions.x * dimensions.y * density * density > Batches.MAX_CELLS:
		push_warning("Terrain fixed-density cell budget exceeded. Reduce density.")
		return
	var bounds := asset.bounds_in_source_units()
	var data := asset.metadata()
	var color := Color(0.35,0.48,0.24)
	var roughness: float = 0.95
	var metallic: float = 0.0
	for record: Dictionary in data.materials:
		if record.id == data.materialId:
			var c: Array = record.baseColor
			color = Color(c[0],c[1],c[2],c[3])
			roughness = record.roughness
			metallic = record.metallic
			break
	if material_override is StandardMaterial3D:
		var standard := material_override as StandardMaterial3D
		color = standard.albedo_color
		roughness = standard.roughness
		metallic = standard.metallic
	var batch := Batches.new()
	if not batch.configure(asset.create_evaluator(),Vector2(bounds[0],bounds[2]),asset.patch_size_in_source_units(),
			dimensions,density,color,roughness,metallic,reference_triangles):
		batch.free()
		return
	batch.transform = asset.geometry_to_local(placement_id)
	add_child(batch)
	_batches = batch
	_update_diagnostics()


func _update_diagnostics() -> void:
	if is_instance_valid(_batches):
		_batches.diagnostics(exact_normals,cell_boundaries)


func rendering_counts() -> Dictionary:
	return _batches.counts() if is_instance_valid(_batches) else {}
