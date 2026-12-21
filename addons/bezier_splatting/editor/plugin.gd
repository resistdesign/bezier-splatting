@tool
extends EditorPlugin

const Adapter = preload("res://addons/bezier_splatting/editor/terrain_import_plugin.gd")
var _adapter: Adapter


func _enter_tree() -> void:
	_adapter = Adapter.new()
	add_import_plugin(_adapter)


func _exit_tree() -> void:
	remove_import_plugin(_adapter)
	_adapter = null
