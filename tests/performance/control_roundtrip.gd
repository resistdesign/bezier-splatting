extends SceneTree
## Open the modeler's exported edit from an ordinary addon-only Godot project.
const Scene = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Terrain = preload("res://addons/bezier_splatting/preview/terrain.gd")

func _initialize() -> void:
	_verify.call_deferred()

func _verify() -> void:
	var arguments := OS.get_cmdline_user_args()
	var index := arguments.find("--scene")
	if index < 0 or index + 2 >= arguments.size():
		push_error("Expected --scene edited.runtime.json modeler-report.json")
		quit(1)
		return
	var expected: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(arguments[index + 2])).roundtrip
	var scene := Scene.instantiate() as Terrain
	root.add_child(scene)
	for i in 10:
		await process_frame
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
	var sample := scene.terrain.sample_geometry(expected.x, expected.z)
	var normal := Vector3(expected.normal[0], expected.normal[1], expected.normal[2])
	if sample == null or sample.patch_id != expected.patch or absf(sample.position.y - expected.height) > 1e-5 \
			or sample.normal.distance_to(normal) > 1e-5 or DirAccess.dir_exists_absolute("res://addons/estragon") \
			or scene.get_tree().root.find_child("ControlNet", true, false) != null:
		push_error("Exported edit does not match the modeler or exposes an authoring dependency.")
		quit(1)
		return
	if DisplayServer.get_name() != "headless":
		var image := root.get_texture().get_image()
		if image.save_png(arguments[index + 1].get_base_dir().path_join("08-ordinary-game.png")) != OK:
			quit(1)
			return
	print("PASS addon-only terrain edit round trip: ", sample.patch_id, " ", sample.position, " ", sample.normal)
	quit()
