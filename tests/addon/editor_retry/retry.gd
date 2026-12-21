@tool
extends EditorPlugin


func _enter_tree() -> void:
	_retry.call_deferred()


func _retry() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	await get_tree().process_frame
	while filesystem.is_scanning():
		await get_tree().process_frame
	var source: String = "res://fixtures/courtyard.bterrain"
	filesystem.reimport_files(PackedStringArray([source]))
	if not ResourceLoader.exists(source):
		push_error("Explicit retry did not restore the terrain import")
		get_tree().quit(1)
		return
	print("PASS explicit editor reimport")
	get_tree().quit()
