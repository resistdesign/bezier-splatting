extends Node
## Same native scene, camera paths and full-quality controls in the workbench and game.
const Preview = preload("res://addons/bezier_splatting/preview/terrain.gd")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
var failures: Array[String] = []

func run(scene: Preview, folder: String, selection: String = "") -> void:
	var view := scene.get_viewport()
	var path := folder.path_join("report.json")
	var interpolated := OS.get_cmdline_user_args().has("--performance-interpolated-normals")
	var trace := OS.get_cmdline_user_args().has("--performance-trace")
	var capture := not OS.get_cmdline_user_args().has("--performance-no-captures")
	var sustained := OS.get_cmdline_user_args().has("--performance-sustained")
	var direct_diagnostic := OS.get_cmdline_user_args().has("--performance-diagnostic-direct-water")
	var shadow_diagnostic := OS.get_cmdline_user_args().has("--performance-diagnostic-no-shadows")
	var gpu_water := OS.get_cmdline_user_args().has("--performance-gpu-water")
	var algorithm_port := OS.get_cmdline_user_args().has("--performance-v9-port")
	var ordered_port := OS.get_cmdline_user_args().has("--performance-v9-order")
	var selected_path := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--performance-path="):
			selected_path = argument.trim_prefix("--performance-path=")
	var workloads: Array = JSON.parse_string(FileAccess.get_file_as_string("res://performance/workloads.json"))
	var lake := selection == "reported-lake"
	if lake:
		workloads = [JSON.parse_string(FileAccess.get_file_as_string("res://performance/reported-lake.json"))]
	var controls := lake and OS.get_cmdline_user_args().has("--performance-lake-controls")
	var long_capture := lake and OS.get_cmdline_user_args().has("--performance-lake-long")
	if view is SubViewport:
		await _size_workbench(view)
	var report := {"adapter":RenderingServer.get_video_adapter_name(),"driver":RenderingServer.get_video_adapter_api_version(),
		"backend":RenderingServer.get_current_rendering_method(),"engine":Engine.get_version_info().string,
		"os":OS.get_version(),"max_fps":Engine.max_fps,"vsync":DisplayServer.window_get_vsync_mode(),
		"refresh_hz":DisplayServer.screen_get_refresh_rate(),"interpolated_normals":interpolated,
		"captures_enabled":capture,"sustained":sustained,"diagnostic_direct_water":direct_diagnostic,
		"gpu_water":gpu_water,"algorithm_port":algorithm_port,"ordered_port":ordered_port,
		"diagnostic_no_shadows":shadow_diagnostic,"workloads":{}}
	RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(),true)
	await _frames(20)
	report["window_mode"] = get_window().mode
	report["window_pixels"] = [get_window().size.x,get_window().size.y]
	for settings: Dictionary in workloads:
		if not selection.is_empty() and settings.name!=selection:
			continue
		var document := scene.authored_document.duplicate(true)
		var job := Job.new(Job.VERSION,settings.terrain,document.scene.objects[0].geometry.materialId)
		assert(job.advance(200)==Job.Status.COMPLETE)
		document.scene.objects[0].geometry = job.geometry()
		assert(scene.install_composition(document,"")==OK,scene.composition_error)
		var radius: float = settings.terrain.size*0.5
		var pose: Dictionary = settings.camera
		_camera(scene,pose,radius,0.0)
		Reference.configure(scene.terrain,scene.water,scene.projector,scene.camera,scene.world.environment,pose.distance,settings.waveSeconds)
		if interpolated:
			scene.terrain.exact_normals = false
		if algorithm_port:
			scene.terrain.reference_port = true
			scene.terrain.exact_normals = false
			scene.water.reference_port = true
		scene.terrain.reference_order_gpu = ordered_port
		if direct_diagnostic:
			scene.water.optical_mode = BezierWater3D.OpticalMode.DIRECT
		if gpu_water:
			scene.water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
		if shadow_diagnostic:
			scene.projector.sun.shadow_enabled = false
			scene.terrain.preserve_shadow_casters = false
		scene.water.animated = false
		scene.water.wave_time = settings.waveSeconds
		(scene.get_node("Prop") as Node3D).hide()
		await _frames(10)
		if ordered_port and scene.terrain.rendering_counts().get("ordered_gpu", {}).get("status") != "active":
			failures.append("ordered terrain unavailable in " + str(settings.name) + ": " +
				str(scene.terrain.rendering_counts().get("ordered_gpu", {})))
		if algorithm_port and scene.terrain.rendering_counts().get("planner") != "world-explorer-v9":
			failures.append("v9 port unavailable in " + str(settings.name) + ": " +
				str(scene.terrain.rendering_counts().get("reference_port_status", "unconfigured")))
		if gpu_water and scene.water.rendering_counts().get("gpu_resolve", {}).get("status") != "active":
			failures.append("GPU water unavailable in " + str(settings.name) + ": " +
				str(scene.water.optical_capabilities()) + " " + str(scene.water.rendering_counts().get("gpu_resolve", {})))
		if algorithm_port and scene.projector.projection_stats().get("reference_port_status") != "active":
			failures.append("v9 projected light unavailable in " + str(settings.name) + ": "
				+ str(scene.projector.projection_stats()))
		var result := {"framebuffer":[view.size.x,view.size.y] if view is SubViewport else [view.get_visible_rect().size.x,view.get_visible_rect().size.y],
			"settings":settings,"phases":{},"replay":{}}
		var phases: Array = ["stationary","orbit","close-orbit","close-stationary","pan-zoom"] if settings.name=="owner" or lake else ["stationary","orbit"]
		if controls:
			result["controls"] = await _lake_controls(scene, folder, settings)
			report.workloads[settings.name] = result
			break
		for phase: String in phases:
			if not selected_path.is_empty() and phase != selected_path:
				continue
			var records: Array[Dictionary] = []
			var chosen: Dictionary = settings.close if phase.begins_with("close") else settings.camera
			var count := 90 if sustained else (12 if settings.name=="large-world" else 30)
			for repeat_index in (3 if sustained or long_capture else 2):
				_camera(scene,chosen,radius,0.0)
				scene.water.wave_time = settings.waveSeconds
				await _frames(90 if long_capture else 6)
				var previous := Time.get_ticks_usec()
				var repeat_start := previous
				var i := 0
				while previous - repeat_start < 60_000_000 if long_capture else i < count:
					var start := Time.get_ticks_usec()
					var mark := trace and i == 0
					if mark:
						print("BENCH %s %s repeat %d begin %d" % [settings.name,phase,repeat_index,start])
						print("BENCH wall_time %.6f" % Time.get_unix_time_from_system())
					var moving: bool = phase in ["orbit","close-orbit","pan-zoom"]
					var offset := float(i+1)*0.015 if moving else 0.0
					var current := chosen.duplicate(true)
					if phase=="pan-zoom":
						current.pivot[0] += sin(i*0.12)*2.0
						current.distance *= 1.0+0.15*sin(i*0.12)
					_camera(scene,current,radius,offset)
					# Explicit wave phases are identical for reproducible moving and stationary runs.
					scene.water.wave_time = settings.waveSeconds+float(i)*0.0166666666667
					await get_tree().process_frame
					var process_start := Time.get_ticks_usec()
					await RenderingServer.frame_post_draw
					var now := Time.get_ticks_usec()
					if mark:
						print("BENCH process_frame %d post_draw %d" % [process_start,now])
					var sample := BezierQualityProfile.diagnostics(scene.terrain,scene.water,scene.projector)
					if sample.terrain.has("replay"):
						if repeat_index == 0 and i == count - 1:
							result.replay[phase] = {"terrain": _replay_pairs(sample.terrain.replay)}
							if sample.water.has("replay"):
								result.replay[phase]["water"] = _replay_pairs(sample.water.replay)
							if sample.reflection.get("terrain", {}).has("replay"):
								result.replay[phase]["reflection"] = _replay_pairs(sample.reflection.terrain.replay)
							if ordered_port:
								result.replay[phase]["terrain"] = _replay_pairs(sample.terrain.get("ordered_gpu", {}).get("order", []))
								if sample.reflection.get("terrain", {}).has("replay"):
									result.replay[phase]["reflection"] = _replay_pairs(sample.reflection.terrain.get("ordered_gpu", {}).get("order", []))
						sample.terrain.erase("replay")
						sample.water.erase("replay")
						if sample.reflection.has("terrain"):
							sample.reflection.terrain.erase("replay")
							sample.reflection.terrain.get("ordered_gpu", {}).erase("order")
						sample.terrain.get("ordered_gpu", {}).erase("order")
					sample["host_ms"] = (now-previous)/1000.0
					sample["to_process_ms"] = (process_start-start)/1000.0
					sample["process_through_draw_ms"] = (now-process_start)/1000.0
					sample["viewport_cpu_ms"] = RenderingServer.viewport_get_measured_render_time_cpu(view.get_viewport_rid())
					sample["viewport_gpu_ms"] = RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid())
					sample["visible_draws"] = view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
					sample["shadow_draws"] = view.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
					sample["video_bytes"] = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
					sample["repeat"] = repeat_index
					if long_capture:
						sample["elapsed_usec"] = now - repeat_start
						sample = _compact_sample(sample)
					records.append(sample)
					previous = now
					i += 1
				if trace:
					print("BENCH %s %s repeat %d end %d wall_time %.6f" % [settings.name,phase,repeat_index,
						Time.get_ticks_usec(),Time.get_unix_time_from_system()])
				if repeat_index==0 and capture:
					view.get_texture().get_image().save_png(folder.path_join(settings.name+"-"+phase+".png"))
			result.phases[phase] = records
			report.workloads[settings.name] = result
			_write(path,report)
	report["failures"] = failures
	_write(path,report)
	get_tree().quit()

func _size_workbench(view: SubViewport) -> void:
	var window := get_window()
	window.mode = Window.MODE_MAXIMIZED
	var wanted := Vector2i.ZERO
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--performance-framebuffer="):
			var size := argument.trim_prefix("--performance-framebuffer=").split("x")
			assert(size.size() == 2 and size[0].is_valid_int() and size[1].is_valid_int())
			wanted = Vector2i(int(size[0]), int(size[1]))
			assert(wanted.x >= 640 and wanted.y >= 420)
	if wanted == Vector2i.ZERO:
		return
	await _frames(20)
	window.mode = Window.MODE_WINDOWED
	await _frames(12)
	for attempt in 10:
		if view.size == wanted:
			return
		window.size += wanted - view.size
		await _frames(8)
	assert(view.size == wanted, "Requested %s, measured %s" % [wanted, view.size])

func run_workbench_lake(host: Control, folder: String) -> void:
	await _frames(20)
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://performance/reported-lake.json"))
	var scene := host.get("scene") as Preview
	var view := scene.get_viewport() as SubViewport
	await _size_workbench(view)
	await _frames(20)
	var nav: RefCounted = host.get("nav")
	var terrain_options: Dictionary = fixture.terrain
	host.call("toggle_generator")
	for property: String in ["preset", "seed", "size", "grid", "relief", "scale", "detail"]:
		host.set("generator_" + property, terrain_options[property])
	host.set("generator_water", 0.15)
	host.call("start_generation")
	for frame in 900:
		if not host.get("generator_busy"):
			break
		await get_tree().process_frame
	assert(host.get("generator_ready"), str(host.get("generator_message")))
	var report := {"adapter":RenderingServer.get_video_adapter_name(),"driver":RenderingServer.get_video_adapter_api_version(),
		"backend":RenderingServer.get_current_rendering_method(),"engine":Engine.get_version_info().string,
		"packaged":not OS.has_feature("editor"),"framebuffer":[view.size.x,view.size.y],
		"generator_status":host.get("generator_message"),"frame_world": [str(nav.pivot),nav.distance,nav.yaw,nav.pitch],
		"phase_start_unix":{},"phases":{}}
	RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	var source_revision := scene.terrain.terrain_revision
	for phase: String in ["preview-stationary","preview-orbit","preview-shore","committed-pan-stop"]:
		if phase.begins_with("committed"):
			host.call("commit_generation")
			var deadline := Time.get_ticks_msec() + 90000
			while host.get("document_pending") and Time.get_ticks_msec() < deadline:
				await _frames(1)
			assert(not host.get("generator_ready") and scene.terrain.terrain_revision == source_revision,
				"Committing the same preview must retain the installed terrain")
		var pose: Dictionary = fixture.close if phase == "preview-shore" else fixture.camera
		var p: Array = pose.pivot
		nav.pivot = Vector3(p[0], p[1], p[2])
		nav.distance = pose.distance
		nav.yaw = pose.azimuth
		nav.pitch = pose.elevation
		nav.orbit(Vector2.ZERO)
		await _frames(90)
		var records: Array[Dictionary] = []
		var duration := 60_000_000 if phase == "preview-orbit" else 12_000_000
		var previous := Time.get_ticks_usec()
		var started := previous
		report.phase_start_unix[phase] = Time.get_unix_time_from_system()
		while previous - started < duration:
			var elapsed := float(previous - started) / 1_000_000.0
			if phase == "preview-orbit" or phase == "preview-shore":
				nav.orbit(Vector2(-2.5, 0.0))
			elif phase == "committed-pan-stop" and fmod(elapsed, 4.0) < 2.0:
				nav.pan(Vector2(cos(elapsed * PI) * 2.0, 0.0), view.size.y)
				nav.zoom(sin(elapsed * PI) * 0.008)
			await get_tree().process_frame
			var process_time := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			var sample := BezierQualityProfile.diagnostics(scene.terrain, scene.water, scene.projector)
			sample.merge({"host_ms":(now-previous)/1000.0, "to_process_ms":(process_time-previous)/1000.0,
				"process_through_draw_ms":(now-process_time)/1000.0,"elapsed_usec":now-started,"repeat":0,
				"viewport_cpu_ms":RenderingServer.viewport_get_measured_render_time_cpu(view.get_viewport_rid()),
				"viewport_gpu_ms":RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid()),
				"visible_draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
				"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)})
			records.append(_compact_sample(sample))
			previous = now
		report.phases[phase] = records
		assert(view.get_texture().get_image().save_png(folder.path_join(phase + ".png")) == OK)
		_write(folder.path_join("report.json"), report)
	get_tree().quit()

func _lake_controls(scene: Preview, folder: String, settings: Dictionary) -> Dictionary:
	var captures := {}
	var view := scene.get_viewport()
	var target := view.get_texture()
	var water := scene.water
	var light := scene.projector
	var original_grain := scene.terrain.terrain_material.landscape_grain
	var neutral := Image.create_empty(4, 4, false, Image.FORMAT_L8)
	neutral.fill(Color.GRAY)
	neutral.generate_mipmaps()
	var neutral_grain := ImageTexture.create_from_image(neutral)
	for control: String in ["full", "no-gain", "no-loss", "no-redistribution", "ground", "ground-unfiltered",
			"flat", "no-reflection", "earlier-phase", "shifted-window", "ground-no-shadow", "ground-neutral-grain", "ground-fixed", "ground-triangles"]:
		water.visible = not control.begins_with("ground")
		water.flat = control == "flat"
		water.reflection_enabled = control != "no-reflection"
		water.wave_time = 0.5 if control == "earlier-phase" else settings.waveSeconds
		light.inspect_ground = control.begins_with("ground")
		light.concentration = control != "no-gain" and control != "no-redistribution" and (not control.begins_with("ground") or control == "ground")
		light.depletion = control != "no-loss" and control != "no-redistribution" and (not control.begins_with("ground") or control == "ground")
		light.receiver_tint = not control.begins_with("ground") or control == "ground"
		light.sun.shadow_enabled = control not in ["ground-no-shadow", "ground-triangles"]
		scene.terrain.projected_lod = control != "ground-fixed"
		scene.terrain.density = 8 if control == "ground-triangles" else 32
		scene.terrain.reference_triangles = control == "ground-triangles"
		var stack := scene.terrain.terrain_material
		var grain: Texture2D = neutral_grain if control == "ground-neutral-grain" else original_grain
		if stack.landscape_grain != grain:
			stack.landscape_grain = grain
			scene.terrain.refresh_surface_material()
			# Invalidate the ordered camera packet, then restore the exact pose.
			var near := scene.camera.near
			scene.camera.near = near * 1.01
			await _frames(2)
			scene.camera.near = near
		BezierProjectedLight3D.set_view_focus(scene.camera, Vector3(0, 0.15, 0), settings.camera.distance)
		if control == "shifted-window":
			var focus: Array = settings.camera.pivot
			BezierProjectedLight3D.set_view_focus(scene.camera, Vector3(focus[0] + 12.0, focus[1], focus[2]), settings.camera.distance)
		await _frames(12)
		var image := target.get_image()
		assert(image.save_png(folder.path_join(control + ".png")) == OK)
		captures[control] = {"view":str(scene.camera.get_camera_transform()), "projection":str(scene.camera.get_camera_projection()),
			"phase":water.wave_time, "flat":water.flat, "concentration":light.concentration, "depletion":light.depletion,
			"passes":BezierQualityProfile.diagnostics(scene.terrain,water,light)}
		if control in ["full", "shifted-window", "flat", "earlier-phase"]:
			var map := light.irradiance_texture()
			if map != null:
				var irradiance := await _capture_irradiance(map)
				if irradiance != null and not irradiance.is_empty():
					assert(irradiance.save_png(folder.path_join(control + "-irradiance.png")) == OK)
	var coefficients := PackedFloat64Array()
	for index in scene.terrain.asset.patch_count():
		coefficients.append_array(scene.terrain.asset.patch_heights(index))
	var file := FileAccess.open(folder.path_join("coefficients.f64"), FileAccess.WRITE)
	file.store_buffer(coefficients.to_byte_array())
	return captures

func _capture_irradiance(map: Texture2D) -> Image:
	# Draw through the public spatial texture wrapper. The production RD target
	# does not need readback usage, and its additive pass leaves alpha at zero.
	var viewport := SubViewport.new()
	viewport.disable_3d = true
	viewport.size = Vector2i(map.get_width(), map.get_height())
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(viewport)
	var control := TextureRect.new()
	control.texture = map
	control.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	control.size = Vector2(viewport.size)
	var shader := Shader.new()
	shader.code = "shader_type canvas_item; render_mode unshaded, blend_disabled; void fragment() { COLOR = vec4(vec3(texture(TEXTURE, UV).r), 1.0); }"
	var material := ShaderMaterial.new()
	material.shader = shader
	control.material = material
	viewport.add_child(control)
	await _frames(2)
	var result := viewport.get_texture().get_image()
	remove_child(viewport)
	viewport.queue_free()
	return result

func _compact_sample(sample: Dictionary) -> Dictionary:
	var terrain: Dictionary = sample.terrain
	var water: Dictionary = sample.water
	var mirror: Dictionary = sample.reflection
	var light: Dictionary = sample.projected_light
	return {"host_ms":sample.host_ms,"repeat":sample.repeat,"elapsed_usec":sample.elapsed_usec,
		"viewport_cpu_ms":sample.viewport_cpu_ms,"viewport_gpu_ms":sample.viewport_gpu_ms,
		"visible_draws":sample.visible_draws,"video_bytes":sample.video_bytes,
		"process_through_draw_ms":sample.process_through_draw_ms,"to_process_ms":sample.to_process_ms,
		"terrain":{"planning_usec":terrain.get("planning_usec"),"view_updates":terrain.get("view_updates"),
			"ordered_gpu":terrain.get("ordered_gpu", {})},
		"reflection":{"cpu_update_usec":mirror.get("cpu_update_usec"),"updates":mirror.get("updates"),
			"terrain":{"planning_usec":mirror.get("terrain", {}).get("planning_usec"),
				"ordered_gpu":mirror.get("terrain", {}).get("ordered_gpu", {})}},
		"water":{"planning_usec":water.get("planning_usec"),"cells":water.get("cells"),"gpu_resolve":water.get("gpu_resolve", {})},
		"projected_light":light}

func _camera(scene: Preview, pose: Dictionary, radius: float, offset: float) -> void:
	var p: Array = pose.pivot
	var pivot := Vector3(p[0],p[1],p[2])
	Reference.camera_pose(scene.camera,pivot,pose.azimuth+offset,pose.elevation,pose.distance,radius)

func _replay_pairs(ordered: Array) -> Array:
	var result := []
	for item: Vector2i in ordered:
		result.append([item.x, item.y])
	return result

func _frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func _write(path: String, report: Dictionary) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify(report))
