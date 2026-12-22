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
	if (terrain == null or terrain.terrain.rendering_counts().get("patches", 0) != 36
			or toggle == null or not preview.visible):
		push_error("Workbench did not mount the GGX toolbar and the shared native preview")
		quit(1)
		return
	var water := terrain.get_node("Water") as BezierWater3D
	var projector := terrain.get_node_or_null("ProjectedLight") as BezierProjectedLight3D
	var args := OS.get_cmdline_user_args()
	var pass_ready: bool = projector != null and projector.projection_stats().get("ground_bound", false) \
		and (args.has("--inspect-light") or (water != null and (not water.reflection_enabled or water.reflection_stats().get("updates", 0) > 0)))
	if (water == null or (not args.has("--inspect-light") and water.rendering_counts().get("splats", 0) <= 0)
			or not pass_ready):
		push_error("Workbench did not mount the requested native water/light pass")
		quit(1)
		return
	var sun := terrain.get_node("Sun") as DirectionalLight3D
	var prop := terrain.get_node("Prop") as MeshInstance3D
	if not sun.shadow_enabled or sun.shadow_caster_mask != 3 or prop.layers != 2:
		push_error("Workbench preview did not mount the shared native light, shadow and prop layers")
		quit(1)
		return
	var patch := terrain.terrain.get_child(0).get_child(0) as GeometryInstance3D
	var material := patch.material_override as ShaderMaterial
	if material.get_shader_parameter("layered_surface") != true:
		push_error("Workbench preview did not bind native terrain material layers")
		quit(1)
		return
	var capture := args.find("--capture")
	if capture >= 0:
		if capture + 1 >= args.size() or DisplayServer.get_name() == "headless":
			push_error("Preview capture needs a graphical run and an output PNG path")
			quit(1)
			return
		for i in 8:
			await RenderingServer.frame_post_draw
		var view := preview.get_node("Viewport") as SubViewport
		if view.get_texture().get_image().save_png(args[capture + 1]) != OK:
			push_error("Could not save workbench viewport capture")
			quit(1)
			return
	toggle.emit_signal("pressed")
	await process_frame
	await process_frame
	if preview.visible:
		push_error("Workbench button failed to toggle the preview")
		quit(1)
		return
	if water.reflection_texture() != null or projector.irradiance_texture() != null:
		push_error("Hidden workbench retained water render targets")
		quit(1)
		return
	toggle.emit_signal("pressed")
	await process_frame
	await process_frame
	if not preview.visible or not projector.projection_stats().get("ground_bound",false):
		push_error("Workbench failed to restore its active profile")
		quit(1)
		return
	var authored := terrain.terrain.asset
	var profile := BezierQualityProfile.preset(BezierQualityProfile.Tier.INTEGRATED)
	if terrain.apply_quality_profile(profile) != OK:
		push_error("Workbench profile API failed")
		quit(1)
		return
	await process_frame
	await process_frame
	if projector.projection_stats().get("rays",0) != 1024 or terrain.terrain.asset != authored:
		push_error("Workbench quality switch changed authored data or missed the runtime projector")
		quit(1)
		return
	print("PASS Gogo/GGX workbench, native terrain and preview toggle")
	quit()
