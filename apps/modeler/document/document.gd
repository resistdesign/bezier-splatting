extends RefCounted
## The sole owner of the editable portable scene and its command history.
signal changed

const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const MAX_HISTORY := 32
const MAX_HISTORY_BYTES := 32 * 1024 * 1024
var _codec := Codec.new()
var _states: Array[Dictionary] = []
var _sizes: Array[int] = []
var _cursor: int = -1
var _saved: String = ""
var _saved_hash: String = ""
var _next_revision: int = 0
var _draft: Dictionary = {}
var path: String = ""
var source_path: String = ""
var diagnostic: String = ""
var _reader: Thread
var _incoming_path: String

func snapshot() -> Dictionary:
	return _states[_cursor].duplicate(true) if _cursor >= 0 else {}

func dirty() -> bool:
	return _cursor >= 0 and _codec.encode(_states[_cursor]).text != _saved

func can_undo() -> bool:
	return _cursor > 0 and _draft.is_empty()

func can_redo() -> bool:
	return _cursor >= 0 and _cursor+1 < _states.size() and _draft.is_empty()

func revision() -> int:
	return int(_states[_cursor].scene.revision) if _cursor >= 0 else -1

func placed_object(placement_id: String) -> Dictionary:
	if _cursor < 0:
		return {}
	var scene: Dictionary = _states[_cursor].scene
	var placement := BezierSceneComposition.find(scene.instances, placement_id)
	if placement_id.is_empty() and scene.instances.size() == 1:
		placement = scene.instances[0]
	return BezierSceneComposition.find(scene.objects, placement.get("objectId", "")).duplicate(true)


func next_revision() -> int:
	return _next_revision

func load_data(data: Dictionary, source: String = "", saved: bool = false) -> Error:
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
	_cursor = 0
	_next_revision = int(document.scene.revision)+1
	_draft.clear()
	path = source if saved else ""
	source_path = source
	_saved = encoded.text
	_saved_hash = FileAccess.get_sha256(source) if saved and FileAccess.file_exists(source) else ""
	diagnostic = ""
	changed.emit()
	return OK

func open(filename: String) -> Error:
	return _accept_read(_codec.read_file(filename),filename)

func start_open(filename: String) -> Error:
	if _reader!=null:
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
	if what==NOTIFICATION_PREDELETE and _reader!=null:
		_reader.wait_to_finish()

func _accept_read(result: Codec.Result, filename: String) -> Error:
	if not result.ok():
		diagnostic = result.message
		return ERR_INVALID_DATA
	return load_data(result.data,filename,result.data.format=="bezier-document")

func begin() -> Error:
	if _cursor < 0 or not _draft.is_empty():
		return ERR_BUSY
	_draft = snapshot()
	return OK

## Replace a record by stable ID (or append a newly allocated ID).
## All references are validated together at commit, allowing grouped strokes and edits.
func put(collection: String, record: Dictionary) -> Error:
	if _draft.is_empty() or not collection in ["objects","materials","dependencies","instances","water","layers","lights","effects"]:
		return ERR_INVALID_PARAMETER
	if not record.get("id") is String:
		return ERR_INVALID_PARAMETER
	var rows: Array = _draft.scene.get(collection, [])
	for index in rows.size():
		if rows[index].id == record.id:
			rows[index] = record.duplicate(true)
			return OK
	rows.append(record.duplicate(true))
	_draft.scene[collection] = rows
	return OK

func remove(collection: String, id: String) -> Error:
	if _draft.is_empty() or not _draft.scene.get(collection) is Array:
		return ERR_INVALID_PARAMETER
	var rows: Array = _draft.scene[collection]
	for index in rows.size():
		if rows[index].id == id:
			rows.remove_at(index)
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
	if _codec.encode(_draft).text == _codec.encode(_states[_cursor]).text:
		cancel()
		return OK
	_draft.scene.revision = _next_revision
	var result := _codec.encode(_draft)
	if not result.ok():
		diagnostic = result.message
		cancel()
		return ERR_INVALID_DATA
	if not _dependencies_exist(_draft,source_path):
		cancel()
		return ERR_FILE_NOT_FOUND
	var canonical := _codec.decode(result.text.to_utf8_buffer())
	if not canonical.ok():
		diagnostic = canonical.message
		cancel()
		return ERR_INVALID_DATA
	_states.resize(_cursor+1)
	_sizes.resize(_cursor+1)
	_states.append(canonical.data)
	_sizes.append(result.text.to_utf8_buffer().size())
	_draft = {}
	_next_revision += 1
	var bytes: int = 0
	for size: int in _sizes:
		bytes += size
	while _states.size() > MAX_HISTORY or (bytes > MAX_HISTORY_BYTES and _states.size()>1):
		_states.pop_front()
		bytes -= _sizes.pop_front()
	_cursor = _states.size()-1
	diagnostic = ""
	changed.emit()
	return OK

func undo() -> void:
	if can_undo():
		_cursor -= 1
		changed.emit()

func redo() -> void:
	if can_redo():
		_cursor += 1
		changed.emit()

func save(filename: String, overwrite: bool = false) -> Error:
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
		_saved = result.text
		_saved_hash = FileAccess.get_sha256(filename)
		changed.emit()
	return status

func export_runtime(filename: String, overwrite: bool = false) -> Error:
	if not path.is_empty() and ProjectSettings.globalize_path(filename).simplify_path()==ProjectSettings.globalize_path(path).simplify_path():
		return ERR_INVALID_PARAMETER
	var result := _codec.to_runtime(snapshot())
	if not result.ok():
		return ERR_INVALID_DATA
	return _write(filename,_codec.encode(result.data).text,overwrite)

func autosave(filename: String) -> Error:
	return _write(filename,_codec.encode(snapshot()).text,true)

func recover(filename: String) -> Error:
	var result := _codec.read_file(filename)
	if not result.ok():
		diagnostic = result.message
		return ERR_INVALID_DATA
	var status := load_data(result.data,filename,false)
	if status==OK:
		_saved = ""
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
