class_name BezierTerrainImport
extends RefCounted
## A bounded, owner-polled import. The worker only reads and transforms private data.

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Asset = preload("res://addons/bezier_splatting/runtime/terrain_asset.gd")

class Result:
	var asset: Asset
	var code: String
	var path: String
	var message: String

	static func failure(failure_code: String, property_path: String, detail: String) -> Result:
		var result := Result.new()
		result.code = failure_code
		result.path = property_path
		result.message = detail
		return result

	func ok() -> bool:
		return asset != null

	func diagnostic() -> String:
		return "%s %s: %s" % [code, path if not path.is_empty() else "/", message]


var _thread: Thread


func start(path: String, object_id: String = "") -> Error:
	if _thread != null:
		return ERR_BUSY
	var worker := Thread.new()
	var status := worker.start(_read_payload.bind(path, object_id))
	if status == OK:
		_thread = worker
	return status


func poll() -> Result:
	if _thread == null or _thread.is_alive():
		return null
	var payload: Dictionary = _thread.wait_to_finish()
	_thread = null
	return _materialize(payload)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _thread != null:
		# Retain this job until poll returns during normal use. Shutdown reaps the worker.
		_thread.wait_to_finish()


static func read_file(path: String, object_id: String = "") -> Result:
	# Immediate entry point for an already-threaded import or a bounded headless caller.
	return _materialize(_read_payload(path, object_id))


## Validate an in-memory portable or legacy document and detach its authored data.
static func from_data(data: Dictionary, object_id: String = "") -> Result:
	var codec := Contract.new()
	return _materialize(_pack_payload(codec.validate(data), object_id, codec).duplicate(true))


static func _materialize(payload: Dictionary) -> Result:
	if payload.has("code"):
		return Result.failure(payload.code, payload.path, payload.message)
	var result := Result.new()
	result.asset = Asset.new()
	result.asset._storage = payload
	result.asset.resource_name = payload.context.objectName
	return result


static func _read_payload(path: String, object_id: String) -> Dictionary:
	var codec := Contract.new()
	var payload := _pack_payload(codec.read_file(path), object_id, codec)
	if not payload.has("code") and path.begins_with("res://"):
		payload.context["sourceDirectory"] = path.get_base_dir()
	return payload


static func _pack_payload(parsed: Contract.Result, object_id: String, codec: Contract) -> Dictionary:
	if not parsed.ok():
		return _failure(parsed.code, parsed.path, parsed.message)
	var source_format: String = parsed.data.format
	var legacy: Dictionary = {}
	if source_format == "bezier-terrain-v1":
		legacy = _legacy_metadata(parsed.data)
		parsed = codec.from_legacy(parsed.data)
		if not parsed.ok():
			return _failure(parsed.code, parsed.path, parsed.message)
	var scene: Dictionary = parsed.data.scene
	var found: Array[Dictionary] = []
	for object: Dictionary in scene.objects:
		if object.geometry.kind == "heightfield" and (object_id.is_empty() or object_id == object.id):
			found.append(object)
	if found.is_empty():
		return _failure("unsupported_geometry", "/scene/objects", "No matching scalar heightfield. Check the object ID.")
	if found.size() > 1:
		return _failure("selection", "/scene/objects", "Multiple heightfields. Choose a terrain object ID.")
	return _pack(scene, found[0], source_format, legacy)


static func _failure(code: String, path: String, message: String) -> Dictionary:
	return {"code": code, "path": path, "message": message}


static func _legacy_metadata(data: Dictionary) -> Dictionary:
	var legacy: Dictionary = {}
	for key: String in ["format", "coordinateSystem", "coefficientOrder", "worldSize", "renderer", "settings", "waterLevel"]:
		if data.has(key):
			legacy[key] = data[key]
	if data.has("collision"):
		legacy.collision = {
			"origin": data.collision.origin, "spacing": data.collision.spacing,
			"samplesPerAxis": data.collision.heightRows.size(),
		}
	return legacy


static func _pack(scene: Dictionary, object: Dictionary, source_format: String, legacy: Dictionary) -> Dictionary:
	var geometry: Dictionary = object.geometry
	var ids := PackedStringArray()
	var heights := PackedFloat64Array()
	ids.resize(geometry.patches.size())
	heights.resize(geometry.patches.size() * 16)
	var low: float = INF
	var high: float = -INF
	for index in geometry.patches.size():
		var record: Dictionary = geometry.patches[index]
		ids[index] = record.id
		for i in 16:
			var value: float = record.heights[i]
			heights[index * 16 + i] = value
			low = minf(low, value)
			high = maxf(high, value)
	var origin: Array = geometry.origin
	var placements: Dictionary = {}
	var instances: Array[Dictionary] = []
	for instance: Dictionary in scene.instances:
		if instance.objectId == object.id:
			placements[instance.id] = instance.transform
			instances.append(instance)
	var water: Array = scene.water.filter(func(item: Dictionary) -> bool: return placements.has(item.terrainInstanceId))
	var dependencies: Array = scene.dependencies.filter(func(item: Dictionary) -> bool: return item.kind == "texture")
	var context := {
		"sourceFormat": source_format, "sceneId": scene.id, "sourceRevision": scene.revision,
		"objectId": object.id, "objectName": object.name, "coordinateSystem": scene.coordinateSystem,
		"metersPerUnit": scene.metersPerUnit, "materialId": geometry.materialId,
		"materials": scene.materials, "layers": scene.layers, "dependencies": dependencies,
		"instances": instances, "water": water,
	}
	if geometry.has("generator"):
		context.generator = geometry.generator
	if geometry.has("terrainMaterial"):
		context["terrainMaterial"] = geometry.terrainMaterial
	if not legacy.is_empty():
		context.legacy = legacy
	return {
		"version": Asset.STORAGE_VERSION, "kind": geometry.kind, "columns": int(geometry.columns),
		"rows": int(geometry.rows), "patch_size": geometry.patchSize, "origin": origin,
		"ids": ids, "heights": heights, "context": context, "placements": placements,
		"bounds": PackedFloat64Array([origin[0], low, origin[1],
			origin[0] + geometry.columns * geometry.patchSize, high, origin[1] + geometry.rows * geometry.patchSize]),
	}
