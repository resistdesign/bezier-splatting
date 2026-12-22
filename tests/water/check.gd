extends Node3D

const Wave = preload("res://addons/bezier_splatting/runtime/water_wave.gd")
var failures: Array[String] = []
var report: Dictionary = {}
var output: String
var graphical: bool
var camera: Camera3D
var water: BezierWater3D
var terrain: BezierTerrain3D

func _ready() -> void:
	_run.call_deferred()

func _check(condition: bool, description: String) -> void:
	if not condition:
		failures.append(description)
		push_error(description)

func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	graphical = DisplayServer.get_name() != "headless"
	report = {"engine":Engine.get_version_info().string, "renderer":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(), "graphical":graphical}
	var jet := Wave.sample(Vector2(0.3, -0.7), 1.25, 1.0, 0.15)
	_check(absf(jet.height-0.14627240826)<1e-7 and jet.slope.distance_to(Vector2(0.114466566,0.091618607))<1e-6
		and absf(jet.velocity-0.02723384884)<1e-7, "fixed v9 wave jet")
	var epsilon := 0.0001
	var fixed_zero := Wave.sample(Vector2.ZERO, 0.0, 1.0, 0.15)
	_check(absf(fixed_zero.height-0.1318321893)<1e-7 and absf(fixed_zero.normal.length()-1.0)<1e-6, "second frozen sample and unit normal")
	var plus := Wave.sample(Vector2(0.3,-0.7), 1.25+epsilon, 1.0, 0.15)
	var minus := Wave.sample(Vector2(0.3,-0.7), 1.25-epsilon, 1.0, 0.15)
	_check(absf((plus.height-minus.height)/(2*epsilon)-jet.velocity)<1e-6, "time derivative")
	report.jet = {"height":jet.height,"slope":[jet.slope.x,jet.slope.y],"velocity":jet.velocity}
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color.BLACK
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 1.0
	add_child(environment)
	camera = Camera3D.new()
	camera.position = Vector3(0, 0.6, 10)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 9.0
	add_child(camera)
	camera.look_at(Vector3(0,0.15,0))
	water = BezierWater3D.new()
	water.extent = Rect2(-4,-4,8,8)
	water.grid = Vector2i(8,8)
	water.animated = false
	water.geometry_only = true
	water.color = Color(0,0,1)
	water.minimum_density = 16
	water.maximum_density = 20
	water.adaptive = false
	water.wave_time = 1.25
	add_child(water)
	await _frames()
	_check(water.sample_height(Vector2(0.3,-0.7)) == jet.height and water.sample(Vector2(5,0)) == null, "bounded query")
	var waved := await _capture("wave")
	if graphical:
		report.splat_static = await _measure(false)
		water.reference_triangles = true
		await _frames()
		var reference := await _capture("reference")
		report.reference_difference = _difference(waved, reference)
		_check(report.reference_difference <= 5, "matched reference silhouette")
		report.reference_static = await _measure(false)
		water.reference_triangles = false
		await _frames()
	water.flat = true
	await _frames()
	var flat := await _capture("flat")
	water.flat = false
	water.wave_time = 2.75
	await _frames()
	var later := await _capture("later")
	if graphical:
		report.silhouette_pixels = [_difference(waved,flat),_difference(waved,later)]
		_check(report.silhouette_pixels[0]>100 and report.silhouette_pixels[1]>100, "native geometry changes with waves/time")
	var timing := water.wave_time
	water.animated = true
	await _frames()
	_check(water.wave_time > timing, "active wave clock advances")
	water.animated = false
	water.wave_time = timing
	camera.position = Vector3(0,-0.3,10)
	camera.look_at(Vector3(0,0.15,0))
	await _frames()
	var underwater := await _capture("below-water")
	if graphical:
		_check(_difference(underwater, later)>100 and _blue_pixels(underwater)>100, "native displaced surface visible from below")
	terrain = BezierTerrain3D.new()
	terrain.cast_shadows = false
	add_child(terrain)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					heights.append((x*2.0+i*2.0/3.0-4.0)*0.12+0.15)
			patches.append({"origin":[x*2-4,z*2-4],"heights":heights})
	var result := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":8,"patchSize":2,
		"origin":[-4,-4],"waterLevel":0.15,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch","patches":patches})
	_check(result.ok(), "shore fixture import")
	if not result.ok():
		get_tree().quit(1)
		return
	terrain.install_terrain(result.asset)
	var ground := StandardMaterial3D.new()
	ground.albedo_color = Color(0,1,0)
	terrain.material_override = ground
	water.terrain = terrain
	camera.position = Vector3(0,12,0)
	camera.look_at(Vector3.ZERO, Vector3.FORWARD)
	camera.size = 9
	var above := _prop(Vector3(-2,0.8,0))
	var below := _prop(Vector3(-2,-0.2,2))
	await _frames()
	var counts := water.rendering_counts()
	report.shore = counts
	_check(counts.dry_patches == 16 and counts.splats>0, "conservative chart culling retains maximum wave shoreline")
	_check(counts.batch_submissions == 1 and counts.submitted_patches > 1, "equal-density charts share a water batch")
	var culled := await _capture("shore-culled")
	water.dry_culling = false
	await _frames()
	var unculled := await _capture("shore-unculled")
	if graphical:
		report.shore_difference = _difference(culled,unculled)
		_check(report.shore_difference == 0, "dry culling preserves every native pixel")
		_check(_pixel(culled, Vector3(3,0.51,0)).g > _pixel(culled, Vector3(3,0.51,0)).b, "dry ground has no water pixels")
		_check(_pixel(culled, Vector3(-3,0.15,0)).b > 0.8, "wet ground has water pixels")
		_check(_pixel(culled, above.position).r > 0.8 and _pixel(culled, below.position).b > 0.8, "native prop depth ordering")
	water.minimum_density = 4
	water.maximum_density = 32
	water.adaptive = true
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.position = Vector3(-3,2,5)
	camera.look_at(Vector3.ZERO)
	await _frames()
	report.adaptive = water.rendering_counts()
	if graphical:
		water.adaptive = false
		water.maximum_density = 20
		await _frames()
		report.splat_moving = await _measure(true)
		water.reference_triangles = true
		await _frames()
		report.reference_moving = await _measure(true)
		water.reference_triangles = false
		water.adaptive = true
		water.maximum_density = 32
		await _frames()
	camera.look_at(Vector3(-3,2,15))
	await _frames()
	report.away = water.rendering_counts()
	_check(report.away.frustum_culled_patches > 0 and report.away.splats < report.adaptive.splats, "frustum culling")
	var overlap := BezierWater3D.new()
	add_child(overlap)
	await _frames()
	_check(overlap.rendering_counts().status != "ready", "reject overlapping water bodies")
	overlap.position.x = 20
	overlap.body_id = "second"
	await _frames()
	_check(overlap.rendering_counts().status == "ready", "independent nonoverlapping body")
	overlap.grid = Vector2i(4097, 1)
	await _frames()
	_check(overlap.rendering_counts().status != "ready" and overlap.sample(Vector2.ZERO) == null, "invalid oversized grid rejected")
	overlap.free()
	terrain.install_terrain(result.asset, "terrain-placement")
	_check(water.install_from_terrain(terrain, "lake") == OK and water.amplitude == 0 and water.material_id == "water-color", "portable legacy water record")
	terrain.position.x = 1.25
	await _frames()
	_check(water.global_transform == terrain.geometry_to_world(), "portable water follows terrain placement")
	terrain.position.x = 0.0
	await _frames()
	var changes: Dictionary[String, PackedFloat64Array] = {}
	for index in terrain.asset.patch_count():
		var controls := PackedFloat64Array()
		controls.resize(16)
		controls.fill(0.20)
		changes[terrain.asset.patch_id(index)] = controls
	_check(terrain.apply_patch_edits(changes) == OK, "raise terrain above mean but below wave maximum")
	water.dry_culling = true
	water.view_culling = false
	water.amplitude = 1.0
	await _frames()
	_check(water.rendering_counts().dry_patches == 0, "crest bound retains terrain above mean water")
	water.flat = true
	await _frames()
	_check(water.rendering_counts().dry_patches == 64, "flat water culls entire raised terrain")
	water.free()
	await _frames()
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _prop(position: Vector3) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.6,0.2,0.6)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color.RED
	mesh.material = material
	instance.mesh = mesh
	instance.position = position
	add_child(instance)
	return instance

func _frames() -> void:
	for i in 5:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(name: String) -> Image:
	if not graphical:
		return null
	var image := get_viewport().get_texture().get_image()
	_check(image.save_png(output.path_join(name+".png")) == OK, "capture "+name)
	return image

func _difference(a: Image, b: Image) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x,y) != b.get_pixel(x,y):
				count += 1
	return count

func _pixel(image: Image, point: Vector3) -> Color:
	var screen := Vector2i(camera.unproject_position(point))
	return image.get_pixel(screen.x,screen.y)

func _measure(moving: bool) -> Dictionary:
	var start_position := camera.position
	var start_transform := camera.transform
	var intervals: Array[float] = []
	var cpu: Array[float] = []
	await RenderingServer.frame_post_draw
	var previous := Time.get_ticks_usec()
	for i in 50:
		if moving:
			camera.position = start_position + Vector3(0.8*sin(i*0.12),0,0)
			camera.look_at(Vector3.ZERO)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		if i >= 10:
			intervals.append((now-previous)/1000.0)
			cpu.append(float(water.rendering_counts().get("cpu_update_usec", 0))/1000.0)
		previous = now
	camera.transform = start_transform
	intervals.sort()
	cpu.sort()
	var total: float = 0.0
	for interval in intervals:
		total += interval
	return {"frames":intervals.size(), "frame_ms_p50":intervals[20], "frame_ms_p95":intervals[38],
		"delivered_fps":1000.0*intervals.size()/total,
		"water_cpu_update_ms_p50":cpu[20], "water_cpu_update_ms_p95":cpu[38],
		"render_draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"water_counts":water.rendering_counts()}

func _blue_pixels(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x,y).b > 0.8:
				count += 1
	return count
