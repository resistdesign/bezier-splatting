extends SceneTree

const Terrain = preload("res://addons/bezier_splatting/preview/terrain.gd")


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	var packed := load("res://workbench/workbench.tscn") as PackedScene
	if packed == null:
		quit(1)
		return
	var workbench := packed.instantiate()
	root.add_child(workbench)
	await process_frame
	await process_frame
	var terrain := workbench.get_node("Preview/Viewport/Terrain") as Terrain
	var toggle := workbench.find_child("PreviewToggle", true, false)
	var preview := workbench.get_node("Preview") as SubViewportContainer
	if terrain == null or terrain.patch_count != 36 or toggle == null or not preview.visible:
		push_error("Workbench did not mount the GGX toolbar and the shared native preview")
		quit(1)
		return
	toggle.emit_signal("pressed")
	if preview.visible:
		push_error("Workbench button failed to toggle the preview")
		quit(1)
		return
	print("PASS Gogo/GGX workbench, native terrain and preview toggle")
	quit()
