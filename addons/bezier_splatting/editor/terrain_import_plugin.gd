@tool
extends EditorImportPlugin

const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const MAIN_THREAD_BYTE_BUDGET: int = 512 * 1024


func _get_importer_name() -> String:
	return "bezier_splatting.terrain"


func _get_visible_name() -> String:
	return "Bézier Terrain"


func _get_recognized_extensions() -> PackedStringArray:
	return PackedStringArray(["bterrain"])


func _get_save_extension() -> String:
	return "res"


func _get_resource_type() -> String:
	return "Resource"


func _get_format_version() -> int:
	return 1


func _get_preset_count() -> int:
	return 1


func _get_preset_name(_preset_index: int) -> String:
	return "Terrain"


func _get_import_options(_path: String, _preset_index: int) -> Array[Dictionary]:
	return [{"name": "terrain_object_id", "default_value": ""}]


func _can_import_threaded() -> bool:
	return true


func _import(source_file: String, save_path: String, options: Dictionary,
		_platform_variants: Array[String], _gen_files: Array[String]) -> Error:
	# Godot can call single-file imports synchronously even for a threaded importer.
	if Thread.is_main_thread() and FileAccess.get_size(source_file) > MAIN_THREAD_BYTE_BUDGET:
		push_error(source_file + ": large terrain requires the asynchronous terrain import API.")
		return ERR_BUSY
	var result := Import.read_file(source_file, options.get("terrain_object_id", ""))
	if not result.ok():
		push_error("%s: %s" % [source_file, result.diagnostic()])
		match result.code:
			"io": return ERR_CANT_OPEN
			"unsupported_version", "unsupported_geometry": return ERR_FILE_UNRECOGNIZED
			_: return ERR_INVALID_DATA
	var temporary := save_path + ".pending.res"
	var status := ResourceSaver.save(result.asset, temporary, ResourceSaver.FLAG_COMPRESS)
	if status == OK:
		status = DirAccess.rename_absolute(temporary, save_path + ".res")
	if status != OK:
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)
		push_error("%s: cannot save imported terrain (%s)" % [source_file, error_string(status)])
	return status
