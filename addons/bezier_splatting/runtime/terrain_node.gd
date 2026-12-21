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
