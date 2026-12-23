extends SceneTree


func _initialize() -> void:
	var shadow_methods: Array[String] = []
	for entry: Dictionary in ClassDB.class_get_method_list("RenderingServer"):
		var method: String = entry.name
		if method.contains("shadow") or method.contains("compositor"):
			shadow_methods.append(method)
	shadow_methods.sort()
	var stages: Array[String] = []
	for callback: String in ClassDB.class_get_integer_constant_list("CompositorEffect"):
		if callback.begins_with("EFFECT_CALLBACK_TYPE_"):
			stages.append(callback)
	var scene_buffers: Array[String] = []
	for entry: Dictionary in ClassDB.class_get_method_list("RenderSceneBuffersRD", true):
		scene_buffers.append(entry.name)
	scene_buffers.sort()
	print(JSON.stringify({"server": shadow_methods, "callbacks": stages, "scene_buffers": scene_buffers}))
	quit()
