extends SceneTree
## Exercise the runtime's actual codec without the editor or rendering extensions.

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() != 2:
		push_error("Expected acceptance manifest and output directory.")
		quit(2)
		return
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not manifest is Dictionary:
		push_error("Invalid test manifest.")
		quit(2)
		return
	var codec := Contract.new()
	var failures: Array[String] = []
	var passes: Array[Dictionary] = []
	for item: Dictionary in manifest["cases"]:
		var began: int = Time.get_ticks_msec()
		var result := codec.read_file(item["input"])
		var name: String = item["name"]
		if item.has("code"):
			if result.ok() or result.code != item["code"] or not result.path.begins_with(item["path"]) or not result.message.contains(item["message"]) or not result.data.is_empty():
				failures.append("%s: expected %s %s (%s), got %s %s (%s)" % [
					name, item["code"], item["path"], item["message"], result.code, result.path, result.message,
				])
			else:
				passes.append({"name": name, "code": result.code, "path": result.path, "message": result.message})
			continue
		if not result.ok():
			failures.append("%s: %s %s" % [name, result.path, result.message])
			continue
		var encoded := codec.encode(result.data)
		if not encoded.ok():
			failures.append("%s serialization: %s" % [name, encoded.message])
			continue
		var blob: PackedByteArray = encoded.text.to_utf8_buffer()
		var decoded_again := codec.decode(blob)
		if not decoded_again.ok() or not _identical(result.data, decoded_again.data):
			failures.append(name + ": canonical JSON changed parsed values.")
			continue
		var encoded_again := codec.encode(decoded_again.data)
		if not encoded_again.ok() or encoded.text != encoded_again.text:
			failures.append(name + ": serialization was not byte-stable.")
			continue
		if not _write(args[1], name + ".json", encoded.text):
			failures.append(name + ": cannot write round-trip output.")
			continue
		match result.data["format"]:
			"bezier-terrain-v1":
				var converted := codec.from_legacy(result.data)
				if not converted.ok() or not _check_legacy(result.data, converted.data):
					failures.append(name + ": legacy migration failed the domain/coefficients check " + converted.message)
					continue
				# Derived collision rows are intentionally kept only in the legacy payload.
				if not _identical(result.data, decoded_again.data):
					failures.append(name + ": migration mutated the source payload.")
					continue
			"bezier-document":
				if item.get("export", false):
					var exported := codec.to_runtime(result.data)
					if not exported.ok():
						failures.append(name + ": " + exported.message)
						continue
					var text := codec.encode(exported.data)
					if not text.ok() or not _write(args[1], name + ".runtime.json", text.text):
						failures.append(name + ": cannot write runtime projection.")
						continue
		passes.append({"name": name, "bytes": blob.size(), "ms": Time.get_ticks_msec() - began})
	if not _write(args[1], "native-results.json", JSON.stringify({"passes": passes, "failures": failures}, "\t", true, true) + "\n"):
		failures.append("Cannot write native report.")
	for failure: String in failures:
		push_error(failure)
	print("Native asset contract: %d passed, %d failed." % [passes.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)


func _check_legacy(legacy: Dictionary, document: Dictionary) -> bool:
	if not document.has("scene"):
		return false
	var scene: Dictionary = document["scene"]
	var heightfield: Dictionary = scene["objects"][0]["geometry"]
	if not _identical(heightfield["origin"], legacy["origin"]) or heightfield["patchSize"] != legacy["patchSize"]:
		return false
	# Division and multiplication can round differently for non-binary step sizes.
	if heightfield["columns"] != heightfield["rows"] or absf(float(heightfield["columns"]) * heightfield["patchSize"] - legacy["worldSize"]) > 1e-10:
		return false
	var patches: Array = legacy["patches"]
	if heightfield["patches"].size() != patches.size() or scene["water"][0]["level"] != legacy["waterLevel"] or scene.has("derived"):
		return false
	for i in patches.size():
		if not _identical(heightfield["patches"][i]["heights"], patches[i]["heights"]):
			return false
	return true


func _identical(a: Variant, b: Variant) -> bool:
	# Compare numbers directly rather than through approximate equality helpers.
	if typeof(a) != typeof(b):
		return false
	if a is Dictionary:
		if a.size() != b.size():
			return false
		for key: String in a:
			if not b.has(key) or not _identical(a[key], b[key]):
				return false
		return true
	if a is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not _identical(a[i], b[i]):
				return false
		return true
	return a == b


func _write(directory: String, name: String, text: String) -> bool:
	var file := FileAccess.open(directory.path_join(name), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true
