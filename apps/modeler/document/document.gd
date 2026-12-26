extends RefCounted
## The sole owner of the editable portable scene and its command history.
signal changed

const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Edits = preload("res://addons/bezier_splatting/geometry/heightfield_edits.gd")
const MAX_HISTORY := 32
const MAX_HISTORY_BYTES := 32 * 1024 * 1024
var _codec := Codec.new()
var _states: Array[Dictionary] = []
var _sizes: Array[int] = []
var _terrain_steps: Array[Dictionary] = []
var _cursor: int = -1
var _saved_revision := -1
var _saved_hash: String = ""
var _next_revision: int = 0
var _state_token := 0
var _draft: Dictionary = {}
var path: String = ""
var source_path: String = ""
var diagnostic: String = ""
var _reader: Thread
var _commit_worker: Thread
var _write_worker: Thread
var _commit_token: int
var _incoming_path: String
var last_terrain_commit: Dictionary = {}

func snapshot() -> Dictionary:
	return _states[_cursor].duplicate(true) if _cursor >= 0 else {}

func dirty() -> bool:
	return _cursor >= 0 and revision() != _saved_revision

func can_undo() -> bool:
	return _cursor > 0 and _draft.is_empty() and not is_busy()

func can_redo() -> bool:
	return _cursor >= 0 and _cursor+1 < _states.size() and _draft.is_empty() and not is_busy()

func revision() -> int:
	return int(_states[_cursor].scene.revision) if _cursor >= 0 else -1

func state_token() -> int:
	return _state_token

func _placed_object(placement_id: String) -> Dictionary:
	if _cursor < 0:
		return {}
	var scene: Dictionary = _states[_cursor].scene
	var placement := BezierSceneComposition.find(scene.instances, placement_id)
	if placement_id.is_empty() and scene.instances.size() == 1:
		placement = scene.instances[0]
	return BezierSceneComposition.find(scene.objects, placement.get("objectId", ""))

func heightfield_continuity(placement_id: String) -> String:
	var object := _placed_object(placement_id)
	if object.is_empty() or object.geometry.kind != "heightfield":
		return ""
	return object.geometry.get("continuity", "unconstrained")

func assigned_water_effect() -> Dictionary:
	if _cursor < 0:
		return {}
	var scene: Dictionary = _states[_cursor].scene
	if scene.water.is_empty():
		return {}
	return BezierSceneComposition.find(scene.get("effects", []), scene.water[0].get("effectId", "")).duplicate(true)

func history_metrics() -> Dictionary:
	return {"revisions": _sizes.size(), "encoded_bytes": _sizes.reduce(func(sum: int, size: int) -> int: return sum + size, 0),
		"current_bytes": _sizes[_cursor] if _cursor >= 0 else 0}


func next_revision() -> int:
	return _next_revision

func load_data(data: Dictionary, source: String = "", saved: bool = false) -> Error:
	if is_busy():
		return ERR_BUSY
	var checked := _codec.validate(data)
	if checked.ok() and data.format == "bezier-terrain-v1":
		checked = _codec.from_legacy(data)
	if not checked.ok():
		diagnostic = checked.message
		return ERR_INVALID_DATA
	var document := checked.data.duplicate(true)
	document.format = "bezier-document"
	var encoded := _codec.encode(document)
	if not encoded.ok():
		diagnostic = encoded.message
		return ERR_INVALID_DATA
	if not _dependencies_exist(document, source):
		return ERR_FILE_NOT_FOUND
	# Use one binary64 wire representation for snapshots, including newly created records.
	var canonical := _codec.decode(encoded.text.to_utf8_buffer())
	if not canonical.ok():
		diagnostic = canonical.message
		return ERR_INVALID_DATA
	_states.assign([canonical.data])
	_sizes.assign([encoded.text.to_utf8_buffer().size()])
	_terrain_steps.assign([{}])
	_cursor = 0
	_state_token += 1
	_next_revision = int(document.scene.revision)+1
	_draft.clear()
	path = source if saved else ""
	source_path = source
	_saved_revision = revision()
	_saved_hash = FileAccess.get_sha256(source) if saved and FileAccess.file_exists(source) else ""
	diagnostic = ""
	changed.emit()
	return OK

func open(filename: String) -> Error:
	if is_busy():
		return ERR_BUSY
	return _accept_read(_codec.read_file(filename),filename)

func start_open(filename: String) -> Error:
	if _reader!=null or is_busy():
		return ERR_BUSY
	var worker := Thread.new()
	var status := worker.start(_read.bind(filename))
	if status==OK:
		_reader = worker
		_incoming_path = filename
	return status

func poll_open() -> Error:
	if _reader==null or _reader.is_alive():
		return ERR_BUSY
	var result: Codec.Result = _reader.wait_to_finish()
	_reader = null
	return _accept_read(result,_incoming_path)

static func _read(filename: String) -> Codec.Result:
	return Codec.new().read_file(filename)

func _notification(what: int) -> void:
	if what==NOTIFICATION_PREDELETE:
		if _reader!=null:
			_reader.wait_to_finish()
		if _commit_worker != null:
			_commit_worker.wait_to_finish()
		if _write_worker != null:
			_write_worker.wait_to_finish()

func _accept_read(result: Codec.Result, filename: String) -> Error:
	if not result.ok():
		diagnostic = result.message
		return ERR_INVALID_DATA
	return load_data(result.data,filename,result.data.format=="bezier-document")

func begin() -> Error:
	if _cursor < 0 or not _draft.is_empty() or is_busy():
		return ERR_BUSY
	_draft = _states[_cursor].duplicate()
	_draft["scene"] = _draft.scene.duplicate()
	return OK

## Replace a record by stable ID (or append a newly allocated ID).
## All references are validated together at commit, allowing grouped strokes and edits.
func put(collection: String, record: Dictionary) -> Error:
	if _draft.is_empty() or not collection in ["objects","materials","dependencies","instances","water","layers","lights","effects"]:
		return ERR_INVALID_PARAMETER
	if not record.get("id") is String:
		return ERR_INVALID_PARAMETER
	var rows: Array = _draft.scene.get(collection, []).duplicate()
	for index in rows.size():
		if rows[index].id == record.id:
			rows[index] = record.duplicate(true)
			_draft.scene[collection] = rows
			return OK
	rows.append(record.duplicate(true))
	_draft.scene[collection] = rows
	return OK

func remove(collection: String, id: String) -> Error:
	if _draft.is_empty() or not _draft.scene.get(collection) is Array:
		return ERR_INVALID_PARAMETER
	var rows: Array = _draft.scene[collection].duplicate()
	for index in rows.size():
		if rows[index].id == id:
			rows.remove_at(index)
			_draft.scene[collection] = rows
			return OK
	return ERR_DOES_NOT_EXIST

func set_environment(value: Dictionary) -> Error:
	if _draft.is_empty():
		return ERR_BUSY
	_draft.scene["environment"] = value.duplicate(true)
	return OK

func cancel() -> void:
	_draft.clear()

func commit() -> Error:
	if _draft.is_empty():
		return ERR_BUSY
	var prepared := _prepare_commit(_draft, _states[_cursor], _next_revision)
	_draft = {}
	return _accept_commit(prepared)

func start_commit() -> Error:
	if _draft.is_empty() or commit_pending():
		return ERR_BUSY
	# The worker owns the draft and reads the immutable accepted state for exact no-op comparison.
	# It holds no references to the document owner, scene tree or renderer.
	var worker := Thread.new()
	var status := worker.start(_prepare_commit.bind(_draft, _states[_cursor], _next_revision))
	if status != OK:
		return status
	_draft = {}
	_commit_worker = worker
	_commit_token = _state_token
	return OK

func commit_pending() -> bool:
	return _commit_worker != null

func is_busy() -> bool:
	return commit_pending() or write_pending()

func discard_pending_commit() -> void:
	_commit_token = -1

func poll_commit() -> Error:
	if not commit_pending() or _commit_worker.is_alive():
		return ERR_BUSY
	var prepared: Dictionary = _commit_worker.wait_to_finish()
	_commit_worker = null
	if _commit_token != _state_token:
		return ERR_SKIP
	return _accept_commit(prepared)

static func _prepare_commit(draft: Dictionary, current: Dictionary, revision_id: int) -> Dictionary:
	var codec := Codec.new()
	var checked := codec.encode(draft)
	if not checked.ok():
		return {"error": checked.message}
	if checked.text == codec.canonical_fragment(current) + "\n":
		return {}
	draft.scene.revision = revision_id
	var encoded := codec.encode(draft)
	if not encoded.ok():
		return {"error": encoded.message}
	var wire := encoded.text.to_utf8_buffer()
	var canonical := codec.decode(wire)
	if not canonical.ok():
		return {"error": canonical.message}
	return {"state": canonical.data, "size": wire.size()}

func _accept_commit(prepared: Dictionary) -> Error:
	diagnostic = prepared.get("error", "")
	if not diagnostic.is_empty():
		return ERR_INVALID_DATA
	if prepared.is_empty():
		return OK
	if not _dependencies_exist(prepared.state, source_path):
		return ERR_FILE_NOT_FOUND
	_publish(prepared.state, prepared.size, {})
	return OK

## Coefficient-only transaction over an immutable validated revision. All other records are shared.
func commit_terrain(placement_id: String, expected_revision: int,
		changes: Dictionary[String, PackedFloat64Array]) -> Error:
	last_terrain_commit = {}
	diagnostic = ""
	if _cursor < 0 or not _draft.is_empty() or is_busy() or revision() != expected_revision:
		return ERR_BUSY
	var started := Time.get_ticks_usec()
	var base := _states[_cursor]
	var object := _placed_object(placement_id)
	if object.is_empty() or object.geometry.kind != "heightfield":
		return _terrain_error("No scalar heightfield for the selected placement.")
	var geometry: Dictionary = object.geometry
	var patches: Array = geometry.patches
	if changes.is_empty():
		return OK
	if changes.size() > patches.size():
		return _terrain_error("Too many edited patch IDs.")
	var rows := patches.duplicate()
	var touched: Array[int] = []
	var undo_rows: Dictionary[String, PackedFloat64Array] = {}
	var redo_rows: Dictionary[String, PackedFloat64Array] = {}
	var found := 0
	var size_delta := 0
	for i in patches.size():
		var row: Dictionary = patches[i]
		var id: String = row.id
		if not changes.has(id):
			continue
		found += 1
		var heights := changes[id]
		if heights.size() != 16:
			return _terrain_error("Each edited patch needs sixteen coefficients.")
		for height: float in heights:
			if not is_finite(height) or absf(height) > Edits.MAX_HEIGHT:
				return _terrain_error("Edited coefficients must be finite and inside the supported range.")
		var canonical := _codec.canonical_heights(heights)
		if canonical.size() != 16:
			return _terrain_error("A coefficient cannot be represented in the portable format.")
		var old_text := _codec.canonical_fragment(row.heights)
		var new_text := _codec.canonical_fragment(canonical)
		if new_text == old_text:
			continue
		size_delta += new_text.length() - old_text.length()
		rows[i] = {"id": id, "heights": canonical}
		touched.append(i)
		undo_rows[id] = PackedFloat64Array(row.heights)
		redo_rows[id] = PackedFloat64Array(canonical)
	if found != changes.size():
		return _terrain_error("An edited patch ID is absent from the current revision.")
	if touched.is_empty():
		return OK
	last_terrain_commit.coefficients_usec = Time.get_ticks_usec() - started
	var stage := Time.get_ticks_usec()
	var grid := Vector2i(geometry.columns, geometry.rows)
	if not Edits.validate_neighborhood(grid, geometry.patchSize, geometry.get("continuity", "unconstrained"),
			touched, func(i: int) -> PackedFloat64Array: return PackedFloat64Array(rows[i].heights)):
		return _terrain_error("Shared terrain edge constraints are violated.")
	var edited_geometry := geometry.duplicate()
	edited_geometry["patches"] = rows
	if not Codec.Semantics.new().validate_heightfield_placements(edited_geometry, object.id, base.scene.instances):
		return _terrain_error("Transformed control hull must fit within ±1,000,000 scene units.")
	last_terrain_commit.geometry_usec = Time.get_ticks_usec() - stage
	stage = Time.get_ticks_usec()
	if not _dependencies_exist(base, source_path):
		return ERR_FILE_NOT_FOUND
	if _next_revision > 9007199254740991:
		return _terrain_error("The scene revision limit has been reached.")
	# Only coefficient arrays, the optional generator field and the revision can change wire size.
	if edited_geometry.has("generator"):
		size_delta -= ('"generator":'.length() + 1
			+ _codec.canonical_fragment(edited_geometry.generator).to_utf8_buffer().size())
		edited_geometry.erase("generator")
	size_delta += _codec.canonical_fragment(_next_revision).length() - _codec.canonical_fragment(revision()).length()
	var bytes := _sizes[_cursor] + size_delta
	if bytes > Codec.Reader.MAX_BYTES:
		return _terrain_error("Serialized asset exceeds the 16 MiB JSON limit.")
	var edited_object := object.duplicate()
	edited_object["geometry"] = edited_geometry
	var objects: Array = base.scene.objects.duplicate()
	for i in objects.size():
		if objects[i].id == object.id:
			objects[i] = edited_object
			break
	var scene: Dictionary = base.scene.duplicate()
	scene["objects"] = objects
	scene["revision"] = float(_next_revision)
	var edited := base.duplicate()
	edited["scene"] = scene
	last_terrain_commit.bookkeeping_usec = Time.get_ticks_usec() - stage
	stage = Time.get_ticks_usec()
	_publish(edited, bytes, {"object": object.id, "undo": undo_rows, "redo": redo_rows})
	last_terrain_commit.publish_usec = Time.get_ticks_usec() - stage
	last_terrain_commit.total_usec = Time.get_ticks_usec() - started
	return OK

func _terrain_error(reason: String) -> Error:
	diagnostic = reason
	return ERR_INVALID_DATA

## Inspect a private copy of a neighboring coefficient transition for native undo/redo.
func terrain_history_step(redoing: bool, placement_id: String) -> Dictionary[String, PackedFloat64Array]:
	var index := _cursor + int(redoing)
	if index < 0 or index >= _terrain_steps.size():
		return {}
	var step := _terrain_steps[index]
	if step.is_empty() or step.object != _placed_object(placement_id).get("id"):
		return {}
	var source: Dictionary[String, PackedFloat64Array] = step.redo if redoing else step.undo
	var result: Dictionary[String, PackedFloat64Array] = {}
	for id in source:
		result[id] = source[id].duplicate()
	return result

func _publish(canonical: Dictionary, size_bytes: int, terrain_step: Dictionary) -> void:
	_states.resize(_cursor+1)
	_sizes.resize(_cursor+1)
	_terrain_steps.resize(_cursor+1)
	_states.append(canonical)
	_sizes.append(size_bytes)
	_terrain_steps.append(terrain_step)
	_draft = {}
	_next_revision += 1
	var bytes: int = 0
	for size: int in _sizes:
		bytes += size
	while _states.size() > MAX_HISTORY or (bytes > MAX_HISTORY_BYTES and _states.size()>1):
		_states.pop_front()
		bytes -= _sizes.pop_front()
		_terrain_steps.pop_front()
	_terrain_steps[0] = {}
	_cursor = _states.size()-1
	_state_token += 1
	diagnostic = ""
	changed.emit()

func undo() -> void:
	if can_undo():
		_cursor -= 1
		_state_token += 1
		changed.emit()

func redo() -> void:
	if can_redo():
		_cursor += 1
		_state_token += 1
		changed.emit()

func save(filename: String, overwrite: bool = false) -> Error:
	if is_busy():
		return ERR_BUSY
	var result := _codec.encode(snapshot())
	if not result.ok():
		return ERR_INVALID_DATA
	if filename==path and not overwrite and FileAccess.get_sha256(filename)!=_saved_hash:
		diagnostic = "File changed on disk. Use Save As to confirm replacement."
		return ERR_BUSY
	var status := _write(filename,result.text,overwrite or filename==path,_saved_hash if filename==path and not overwrite else "")
	if status == OK:
		path = filename
		source_path = filename
		_saved_revision = revision()
		_saved_hash = FileAccess.get_sha256(filename)
		changed.emit()
	return status

func export_runtime(filename: String, overwrite: bool = false) -> Error:
	if is_busy():
		return ERR_BUSY
	if not path.is_empty() and ProjectSettings.globalize_path(filename).simplify_path()==ProjectSettings.globalize_path(path).simplify_path():
		return ERR_INVALID_PARAMETER
	var result := _codec.to_runtime(snapshot())
	if not result.ok():
		return ERR_INVALID_DATA
	return _write(filename,_codec.encode(result.data).text,overwrite)

func autosave(filename: String) -> Error:
	if is_busy():
		return ERR_BUSY
	return _write(filename,_codec.encode(snapshot()).text,true)

func start_write(action: String, filename: String, overwrite: bool = false) -> Error:
	if _cursor < 0 or is_busy() or not _draft.is_empty():
		return ERR_BUSY
	if action not in ["save", "export", "autosave"]:
		return ERR_INVALID_PARAMETER
	var worker := Thread.new()
	var status := worker.start(_write_snapshot.bind(_states[_cursor], path, source_path, _saved_hash,
		action, filename, overwrite))
	if status == OK:
		_write_worker = worker
	return status

func write_pending() -> bool:
	return _write_worker != null

func poll_write() -> Error:
	if not write_pending() or _write_worker.is_alive():
		return ERR_BUSY
	var result: Dictionary = _write_worker.wait_to_finish()
	_write_worker = null
	diagnostic = result.diagnostic
	if result.status == OK and result.action == "save":
		path = result.path
		source_path = result.path
		_saved_revision = revision()
		_saved_hash = result.hash
		changed.emit()
	return result.status

static func _write_snapshot(state: Dictionary, current_path: String, source: String, saved_hash: String,
		action: String, filename: String, overwrite: bool) -> Dictionary:
	var detached := new()
	detached._states.assign([state])
	detached._cursor = 0
	detached.path = current_path
	detached.source_path = source
	detached._saved_hash = saved_hash
	var status: Error
	match action:
		"save": status = detached.save(filename, overwrite)
		"export": status = detached.export_runtime(filename, overwrite)
		_: status = detached.autosave(filename)
	return {"status": status, "action": action, "path": detached.path,
		"hash": detached._saved_hash, "diagnostic": detached.diagnostic}

func recover(filename: String) -> Error:
	if is_busy():
		return ERR_BUSY
	var result := _codec.read_file(filename)
	if not result.ok():
		diagnostic = result.message
		return ERR_INVALID_DATA
	var status := load_data(result.data,filename,false)
	if status==OK:
		_saved_revision = -1
		changed.emit()
	return status

func _write(filename: String, content: String, overwrite: bool, expected_hash: String = "") -> Error:
	if content.is_empty() or filename.is_empty() or filename.begins_with("res://"):
		return ERR_INVALID_PARAMETER
	if FileAccess.file_exists(filename) and not overwrite:
		return ERR_ALREADY_EXISTS
	var temporary := filename + ".pending"
	var folder := DirAccess.open(filename.get_base_dir())
	if folder==null or folder.is_link(filename.get_file()) or folder.is_link(temporary.get_file()):
		return ERR_INVALID_PARAMETER
	# Never truncate an abandoned pending file. Recovery can inspect it separately.
	if FileAccess.file_exists(temporary):
		return ERR_BUSY
	var dependencies := _copy_dependencies(filename)
	if dependencies!=OK:
		return dependencies
	var file := FileAccess.open(temporary,FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(content)
	file.flush()
	var status := file.get_error()
	file.close()
	if status != OK:
		return status
	var verified := _codec.read_file(temporary)
	if not verified.ok():
		return ERR_FILE_CORRUPT
	if (not overwrite and FileAccess.file_exists(filename)) or (not expected_hash.is_empty() and FileAccess.get_sha256(filename)!=expected_hash):
		diagnostic = "Destination changed during write. Pending document retained for recovery."
		return ERR_BUSY
	return DirAccess.rename_absolute(temporary,filename)

func _copy_dependencies(filename: String) -> Error:
	for dependency: Dictionary in snapshot().scene.dependencies:
		if dependency.kind!="texture":
			continue
		var relative: String = dependency.path
		var source := BezierSceneComposition.dependency_path(source_path.get_base_dir(),relative)
		if source.is_empty():
			diagnostic = "Missing texture: "+relative
			return ERR_FILE_NOT_FOUND
		var destination := filename.get_base_dir().path_join(relative)
		var source_hash := FileAccess.get_sha256(source)
		if source==destination:
			continue
		var current := filename.get_base_dir()
		for segment: String in relative.split("/"):
			var parent := DirAccess.open(current)
			if parent==null or parent.is_link(segment):
				return ERR_INVALID_PARAMETER
			current = current.path_join(segment)
			if current!=destination and not DirAccess.dir_exists_absolute(current):
				var created := DirAccess.make_dir_absolute(current)
				if created!=OK:
					return created
		if FileAccess.file_exists(destination):
			if source_hash.is_empty() or source_hash!=FileAccess.get_sha256(destination):
				diagnostic = "Destination texture differs: "+relative
				return ERR_INVALID_DATA
			continue
		var pending := destination+".pending"
		var parent := DirAccess.open(destination.get_base_dir())
		if source_hash.is_empty() or parent==null or parent.is_link(pending.get_file()) or FileAccess.file_exists(pending):
			return ERR_BUSY
		var copied := DirAccess.copy_absolute(source,pending)
		if copied!=OK or FileAccess.get_sha256(pending)!=source_hash:
			return ERR_FILE_CANT_WRITE
		if FileAccess.file_exists(destination):
			return ERR_ALREADY_EXISTS
		copied = DirAccess.rename_absolute(pending,destination)
		if copied!=OK:
			return copied
	return OK

func _dependencies_exist(data: Dictionary, filename: String) -> bool:
	for dependency: Dictionary in data.scene.dependencies:
		if dependency.kind != "texture":
			continue
		if BezierSceneComposition.dependency_path(filename.get_base_dir(),dependency.path).is_empty():
			diagnostic = "Missing texture: " + dependency.path
			return false
	return true
