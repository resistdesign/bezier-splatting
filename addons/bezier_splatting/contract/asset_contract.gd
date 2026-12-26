extends RefCounted
## Shared import, validation and serialization entry points for editor and game.

const Reader = preload("res://addons/bezier_splatting/contract/json_reader.gd")
const Shape = preload("res://addons/bezier_splatting/contract/asset_shape.gd")
const Semantics = preload("res://addons/bezier_splatting/contract/asset_semantics.gd")

class Result:
	var code: String
	var path: String
	var message: String
	var data: Dictionary = {}
	var text: String

	func ok() -> bool:
		return code.is_empty()


var _reader := Reader.new()
var _shape := Shape.new()
var _semantics := Semantics.new()


func read_file(filename: String) -> Result:
	var file := FileAccess.open(filename, FileAccess.READ)
	if file == null:
		return _fail("io", "", "Cannot open asset for reading: " + error_string(FileAccess.get_open_error()))
	var length: int = file.get_length()
	if length > Reader.MAX_BYTES:
		file.close()
		return _fail("size", "", "Asset exceeds the 16 MiB JSON limit.")
	var bytes: PackedByteArray = file.get_buffer(length + 1)
	file.close()
	if bytes.size() != length:
		return _fail("io", "", "Asset length changed during read. Retry after the writer finishes.")
	return decode(bytes)


func decode(bytes: PackedByteArray) -> Result:
	if bytes.size() > Reader.MAX_BYTES:
		return _fail("size", "", "Asset exceeds the 16 MiB JSON limit.")
	var value: Variant = _reader.read(bytes)
	if not _reader.error.is_empty():
		return _fail("json", "", _reader.error)
	return validate(value)


func validate(value: Variant) -> Result:
	if not value is Dictionary or not value.get("format") is String:
		return _fail("shape", "/format", "Expected a JSON object with a format tag.")
	var format: String = value["format"]
	if not format in ["bezier-terrain-v1", "bezier-document", "bezier-runtime"]:
		return _fail("unsupported_version", "/format", "Unsupported asset format: " + format)
	if format != "bezier-terrain-v1" and value.get("version") != 1:
		return _fail("unsupported_version", "/version", "Expected version 1 of " + format + ".")
	if not _shape.check(value):
		return _fail("shape", _shape.path, _shape.message)
	if not _semantics.check(value):
		return _fail("contract", _semantics.path, _semantics.message)
	var result := Result.new()
	result.data = value
	return result


func encode(value: Dictionary) -> Result:
	var result := validate(value)
	if result.ok():
		var text := canonical_fragment(result.data) + "\n"
		if text.to_utf8_buffer().size() > Reader.MAX_BYTES:
			return _fail("size", "", "Serialized asset exceeds the 16 MiB JSON limit.")
		result.text = text
	return result

## Serialize a value from a validated record with the same bytes used by encode().
func canonical_fragment(value: Variant) -> String:
	return JSON.stringify(_json_numbers(value), "", true, true)

## Apply the exact wire conversion to a replaced height row without decoding unrelated data.
func canonical_heights(values: PackedFloat64Array) -> Array:
	var decoded: Variant = _reader.read(canonical_fragment(Array(values)).to_utf8_buffer())
	return decoded if decoded is Array and _reader.error.is_empty() else []


func to_runtime(document: Dictionary) -> Result:
	var verified := validate(document)
	if not verified.ok():
		return verified
	if document["format"] != "bezier-document":
		return _fail("shape", "/format", "Expected an editable bezier-document.")
	# All portable authored fields are shared. Drop editor state and stale cache references.
	var scene: Dictionary = document["scene"].duplicate(true)
	if scene.has("derived"):
		var current: Array = []
		var stale_ids: Dictionary = {}
		for artifact: Dictionary in scene["derived"]:
			if artifact["sourceRevision"] == scene["revision"]:
				current.append(artifact)
			else:
				stale_ids[artifact["dependencyId"]] = true
		for artifact: Dictionary in current:
			stale_ids.erase(artifact["dependencyId"])
		scene["dependencies"] = scene["dependencies"].filter(
			func(dependency: Dictionary) -> bool: return not stale_ids.has(dependency["id"])
		)
		if current.is_empty():
			scene.erase("derived")
		else:
			scene["derived"] = current
	return validate({"format": "bezier-runtime", "version": 1, "scene": scene})


func from_legacy(legacy: Dictionary) -> Result:
	var verified := validate(legacy)
	if not verified.ok():
		return verified
	if legacy["format"] != "bezier-terrain-v1":
		return _fail("shape", "/format", "Expected an archived bezier-terrain-v1 terrain.")
	var grid: int = roundi(legacy["worldSize"] / legacy["patchSize"])
	var patches: Array[Dictionary] = []
	var i: int = 0
	for original: Dictionary in legacy["patches"]:
		@warning_ignore("integer_division")
		patches.append({"id": "patch-%d-%d" % [i / grid, i % grid], "heights": original["heights"].duplicate()})
		i += 1
	var terrain: Dictionary = {
		"kind": "heightfield", "origin": legacy["origin"].duplicate(), "patchSize": legacy["patchSize"],
		"columns": grid, "rows": grid, "materialId": "terrain-color", "patches": patches,
	}
	if legacy.has("settings"):
		var parameters: Dictionary = legacy["settings"].duplicate()
		parameters.erase("grid")
		parameters.erase("size")
		terrain["generator"] = {"id": "browser-lab", "version": "legacy-v1-unversioned", "parameters": parameters}
	var scene: Dictionary = {
		"id": "legacy-scene", "revision": 0, "coordinateSystem": "rh-y-up-xz", "metersPerUnit": 1,
		"layers": [{"id": "landscape", "name": "Landscape", "enabled": true}],
		"dependencies": [],
		"materials": [
			{"id": "terrain-color", "name": "Terrain", "baseColor": [0.35, 0.42, 0.28, 1], "roughness": 1, "metallic": 0},
			{"id": "water-color", "name": "Water", "baseColor": [0.18, 0.37, 0.48, 0.8], "roughness": 0.3, "metallic": 0},
		],
		"objects": [{"id": "terrain", "name": "Imported terrain", "geometry": terrain}],
		"instances": [{
			"id": "terrain-placement", "objectId": "terrain", "layerId": "landscape",
			"transform": {"basis": [1, 0, 0, 0, 1, 0, 0, 0, 1], "translation": [0, 0, 0]},
		}],
		"water": [{
			"id": "lake", "terrainInstanceId": "terrain-placement", "layerId": "landscape",
			"materialId": "water-color", "level": legacy["waterLevel"], "waveAmplitude": 0,
		}],
	}
	return validate({"format": "bezier-document", "version": 1, "scene": scene})


func _fail(code: String, path: String, message: String) -> Result:
	var failed := Result.new()
	failed.code = code
	failed.path = path
	failed.message = message
	return failed


func _json_numbers(value: Variant) -> Variant:
	# Godot emits separate spellings for ints and floats. On wire both are binary64.
	match typeof(value):
		TYPE_INT: return float(value)
		TYPE_DICTIONARY:
			var object: Dictionary = {}
			for key: String in value:
				object[key] = _json_numbers(value[key])
			return object
		TYPE_ARRAY:
			var array: Array = []
			array.resize(value.size())
			for i in array.size():
				array[i] = _json_numbers(value[i])
			return array
	return value
