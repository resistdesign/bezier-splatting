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
	if view is SubViewport:
		get_window().mode = Window.MODE_MAXIMIZED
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
		var phases: Array = ["stationary","orbit","close-orbit","close-stationary","pan-zoom"] if settings.name=="owner" else ["stationary","orbit"]
		for phase: String in phases:
			if not selected_path.is_empty() and phase != selected_path:
				continue
			var records: Array[Dictionary] = []
			var chosen: Dictionary = settings.close if phase.begins_with("close") else settings.camera
			var count := 90 if sustained else (12 if settings.name=="large-world" else 30)
			for repeat_index in (3 if sustained else 2):
				_camera(scene,chosen,radius,0.0)
				scene.water.wave_time = settings.waveSeconds
				await _frames(6)
				var previous := Time.get_ticks_usec()
				for i in count:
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
					records.append(sample)
					previous = now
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
