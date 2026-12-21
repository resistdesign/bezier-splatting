extends BezierTerrain3D


func _ready() -> void:
	if "--addon-package-smoke" not in OS.get_cmdline_user_args():
		return
	var legacy := get_node_or_null("Legacy") as BezierTerrain3D
	if (not is_configured() or asset.patch_heights(0)[5] != 0.12500000000000003
			or legacy == null or not legacy.is_configured() or legacy.asset.patch_heights(0)[0] != 1.0000000000000002
			or not FileAccess.file_exists("res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json")
			or (not OS.has_feature("editor") and ResourceLoader.exists("res://addons/bezier_splatting/editor/plugin.gd"))
			or DirAccess.dir_exists_absolute("res://addons/estragon")):
		push_error("Packaged terrain resource or runtime boundary failed verification")
		get_tree().quit(1)
		return
	print("PASS exported scene restored exact terrain resource controls and game-only dependencies")
	get_tree().quit()
