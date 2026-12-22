extends Node3D

var failures: Array[String] = []
var report: Dictionary
var graphical: bool
var output: String
var view: SubViewport
var terrain: BezierTerrain3D
var water: BezierWater3D
var light: BezierProjectedLight3D
var camera: Camera3D
var sun: DirectionalLight3D

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	graphical = DisplayServer.get_name() != "headless"
	report = {"backend":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"graphical":graphical,
		"packaged":OS.get_cmdline_user_args().has("packaged"),"profiles":{}}
	if report.packaged:
		_check(not OS.has_feature("editor") and not DirAccess.dir_exists_absolute("res://addons/estragon"), "independent game")
	for cycle in 3:
		_fixture()
		var snapshot := terrain.asset
		var revision := terrain.terrain_revision
		var sampled := terrain.sample_geometry(0,0).position
		var profile := BezierQualityProfile.preset(BezierQualityProfile.Tier.DESKTOP)
		_check(profile.apply(terrain,water,light)==OK,"desktop profile applies")
		await _frames()
		_check(water.reflection_texture()!=null and light.irradiance_texture()!=null,"active targets")
		var mirror: WeakRef = weakref(water.get_node("PlanarReflection"))
		var irradiance: WeakRef = weakref(light.get_node("ProjectedIrradiance"))
		view.size = Vector2i(720,480)
		await _frames()
		_check(water.reflection_stats().resolution==[360,240],"resized target")
		water.hide()
		await _frames()
		_check(water.reflection_texture()==null and light.irradiance_texture()==null and water.rendering_counts().splats==0, "hidden water has no passes")
		_check(mirror.get_ref()==null and irradiance.get_ref()==null,"hidden targets released")
		light.inspect_ground = true
		await _frames()
		_check(light.irradiance_texture()!=null and water.reflection_texture()==null,"explicit inspection retains sunlight only")
		light.inspect_ground = false
		water.show()
		await _frames()
		var original_level := water.level
		water.level = -2.0
		await _frames()
		_check(water.entirely_dry() and water.reflection_texture()==null and light.irradiance_texture()==null,"dry body has no targets")
		water.level = original_level
		await _frames()
		profile.concentration = false
		profile.depletion = false
		profile.reflection = false
		_check(profile.apply(terrain,water,light)==OK,"tint-only profile")
		await _frames()
		_check(light.projection_stats().status=="tint only" and light.irradiance_texture()==null and water.reflection_texture()==null,"tint-only receiver needs no projection or mirror")
		profile.sunlight_tint = false
		profile.optical_mode = BezierWater3D.OpticalMode.OPAQUE
		_check(profile.apply(terrain,water,light)==OK,"opaque profile")
		await _frames()
		_check(light.projection_stats().status=="receiver effects disabled" and water.rendering_counts().depth_submissions==0 and water.rendering_counts().optical_submissions==0,"disabled effects submit no hidden passes")
		profile.water_error = NAN
		_check(profile.apply(terrain,water,light)==ERR_INVALID_PARAMETER and is_finite(water.pixel_error),"invalid profile rejected atomically")
		_check(terrain.asset==snapshot and terrain.terrain_revision==revision and terrain.sample_geometry(0,0).position==sampled,"authoring and queries unchanged")
		profile = BezierQualityProfile.preset(BezierQualityProfile.Tier.DESKTOP)
		profile.reflection_cache = false
		profile.reflection_interval = 4
		profile.apply(terrain,water,light)
		await _frames()
		var updates: int = water.reflection_stats().updates
		await _frames(12)
		_check(water.reflection_stats().updates-updates<=4 and water.reflection_stats().updates>updates,"forced refresh cadence")
		water.reflection_cache = true
		updates = water.reflection_stats().updates
		var pose := camera.transform
		for step in 12:
			camera.position.x += 0.05
			camera.look_at(Vector3.ZERO)
			await _frames(1)
		_check(water.reflection_stats().updates-updates<=4 and water.reflection_stats().updates>updates,"moving reflection respects cadence")
		view.size = Vector2i(640,400)
		await _frames(2)
		_check(water.reflection_stats().resolution==[320,200],"resize immediately invalidates cadence hold")
		camera.transform = pose
		light.invalidate_render_targets()
		water.invalidate_render_targets()
		await _frames()
		_check(water.reflection_texture()!=null and light.irradiance_texture()!=null,"explicit GPU target regeneration")
		mirror = weakref(water.get_node("PlanarReflection"))
		irradiance = weakref(light.get_node("ProjectedIrradiance"))
		water.notification(NOTIFICATION_APPLICATION_RESUMED)
		light.notification(NOTIFICATION_APPLICATION_RESUMED)
		await _frames()
		_check(mirror.get_ref()==null and irradiance.get_ref()==null and water.reflection_texture()!=null and light.irradiance_texture()!=null,"resume notification regenerates targets")
		_check(terrain.clear_terrain()==OK,"clear terrain before reload")
		await _frames()
		_check(light.irradiance_texture()==null,"cleared terrain releases old irradiance")
		_check(terrain.install_terrain(snapshot)==OK,"reload original terrain")
		await _frames()
		_check(light.irradiance_texture()!=null and terrain.sample_geometry(0,0).position==sampled,"reload restores original geometry and fresh irradiance")
		if cycle == 0:
			if report.backend=="mobile":
				view.msaa_3d = Viewport.MSAA_4X
				await _frames()
				_check(not water.optical_capabilities().opaque_depth_available and water.reflection_texture()==null,"Mobile MSAA falls back to opaque")
				view.msaa_3d = Viewport.MSAA_DISABLED
				await _frames()
			if graphical:
				for tier in [BezierQualityProfile.Tier.DESKTOP,BezierQualityProfile.Tier.INTEGRATED,BezierQualityProfile.Tier.MOBILE]:
					profile = BezierQualityProfile.preset(tier)
					profile.apply(terrain,water,light)
					view.size = Vector2i(600,450)
					camera.position = Vector3(0,12,6)
					camera.look_at(Vector3.ZERO)
					await _frames(12)
					var name: String = BezierQualityProfile.Tier.keys()[tier].to_lower()
					_check(view.get_texture().get_image().save_png(output.path_join(name+".png"))==OK,"capture "+name)
					report.profiles[name] = {"fixed":await _benchmark(false),
						"fixed_live":await _benchmark(false,true),"moving":await _benchmark(true,true)}
				await _compare_geometry()
		mirror = weakref(water.get_node_or_null("PlanarReflection")) if water.reflection_texture()!=null else null
		irradiance = weakref(light.get_node("ProjectedIrradiance"))
		view.free()
		await _frames()
		_check((mirror==null or mirror.get_ref()==null) and irradiance.get_ref()==null,"viewport teardown retires owned targets")
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _compare_geometry() -> void:
	var profile := BezierQualityProfile.preset(BezierQualityProfile.Tier.DESKTOP)
	profile.reflection = false
	profile.apply(terrain,water,light)
	terrain.adaptive_lod = false
	terrain.density = 16
	water.adaptive = false
	water.maximum_density = 16
	await _frames(12)
	var splat_image := view.get_texture().get_image()
	var splat_stats := await _benchmark(false)
	terrain.reference_triangles = true
	water.reference_triangles = true
	await _frames(12)
	var triangle_image := view.get_texture().get_image()
	var triangle_stats := await _benchmark(false)
	var total := 0.0
	var changed := 0
	for y in splat_image.get_height():
		for x in splat_image.get_width():
			var a := splat_image.get_pixel(x,y)
			var b := triangle_image.get_pixel(x,y)
			var error := (absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b))/3.0
			total += error
			changed += int(error>0.05)
	report.geometry_comparison = {"splats":splat_stats,"triangles":triangle_stats,
		"mean_rgb_error":total/(splat_image.get_width()*splat_image.get_height()),"pixels_above_0_05":changed}
	splat_image.save_png(output.path_join("comparison-splats.png"))
	triangle_image.save_png(output.path_join("comparison-triangles.png"))

func _fixture() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(600,450)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	camera = Camera3D.new()
	camera.position = Vector3(0,12,6)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 15
	camera.far = 60
	view.add_child(camera)
	camera.look_at(Vector3.ZERO)
	camera.current = true
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50,-45,0)
	sun.shadow_enabled = true
	view.add_child(sun)
	terrain = BezierTerrain3D.new()
	view.add_child(terrain)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					heights.append(-1.1+clampf(-6.0+x*3.0+i,0.0,1.25)*1.56)
			patches.append({"origin":[x*3-6,z*3-6],"heights":heights})
	var result := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":12,"patchSize":3,
		"origin":[-6,-6],"waterLevel":0,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch",
		"patches":patches})
	_check(result.ok() and terrain.install_terrain(result.asset)==OK,"terrain fixture imports")
	terrain.terrain_material = BezierTerrainMaterial.grass_and_sand()
	water = BezierWater3D.new()
	water.extent = Rect2(-6,-6,12,12)
	water.grid = Vector2i(6,6)
	water.level = 0.0
	water.animated = false
	water.wave_time = 1.25
	water.terrain = terrain
	water.reflection_lights.assign([sun])
	view.add_child(water)
	light = BezierProjectedLight3D.new()
	light.water = water
	light.sun = sun
	view.add_child(light)

func _benchmark(moving: bool, animate: bool = false) -> Dictionary:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid,true)
	var intervals: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var mirror_cpu: Array[float] = []
	var mirror_gpu: Array[float] = []
	var light_cpu: Array[float] = []
	var light_gpu: Array[float] = []
	var pose := camera.transform
	await _frames(12)
	var previous_mirror: int = water.reflection_stats().get("updates",0)
	var previous_light: int = light.projection_stats().get("updates",0)
	var start := Time.get_ticks_usec()
	var previous := start
	for i in 32:
		if moving:
			camera.position.x = sin(float(i)*0.2)*2.0
			camera.look_at(Vector3.ZERO)
		if animate:
			water.wave_time = 1.25+float(i)*0.02
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now-previous)/1000.0)
		previous = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		var elapsed := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		if elapsed>0.0:
			gpu.append(elapsed)
		var mirror_stats := water.reflection_stats()
		var light_stats := light.projection_stats()
		if mirror_stats.get("updates",0)>previous_mirror:
			previous_mirror = mirror_stats.updates
			mirror_cpu.append(mirror_stats.viewport_cpu_ms)
			if mirror_stats.viewport_gpu_ms>0.0:
				mirror_gpu.append(mirror_stats.viewport_gpu_ms)
		if light_stats.get("updates",0)>previous_light:
			previous_light = light_stats.updates
			light_cpu.append(light_stats.viewport_cpu_ms)
			if light_stats.viewport_gpu_ms>0.0:
				light_gpu.append(light_stats.viewport_gpu_ms)
	var result := BezierQualityProfile.diagnostics(terrain,water,light)
	result.merge({"fps":32000000.0/(previous-start),"frame_ms":_percentiles(intervals),
		"cpu_ms":_percentiles(cpu),"gpu_ms":_percentiles(gpu),
		"mirror_refresh_samples":mirror_cpu.size(),"mirror_cpu_ms":_percentiles(mirror_cpu),"mirror_gpu_ms":_percentiles(mirror_gpu),
		"light_refresh_samples":light_cpu.size(),"light_cpu_ms":_percentiles(light_cpu),"light_gpu_ms":_percentiles(light_gpu),
		"draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"primitives":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)})
	camera.transform = pose
	water.wave_time = 1.25
	return result

func _percentiles(values: Array[float]) -> Variant:
	if values.is_empty():
		return null
	values.sort()
	return {"p50":values[values.size()>>1],"p95":values[ceili(values.size()*0.95)-1]}

func _frames(count: int = 6) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error(label)
