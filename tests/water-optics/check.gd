extends Node3D

class Fixture:
	var view: SubViewport
	var camera: Camera3D
	var terrain: BezierTerrain3D
	var water: BezierWater3D
	var foreground: MeshInstance3D
	var submerged: MeshInstance3D
	var depth_probe: MeshInstance3D

var failures: Array[String] = []
var report: Dictionary = {}
var output: String
var graphical: bool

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
		"adapter":RenderingServer.get_video_adapter_name(), "graphical":graphical,
		"packaged":OS.get_cmdline_user_args().has("packaged")}
	if report.packaged:
		_check(not OS.has_feature("editor") and not DirAccess.dir_exists_absolute("res://addons/estragon"), "ordinary exported game")
	var primary := _fixture(Vector2i(640,420), Color.MAGENTA)
	var second := _fixture(Vector2i(320,240), Color.YELLOW)
	await _frames()
	_check(primary.water.rendering_counts().depth_submissions > 0 and
		primary.water.rendering_counts().optical_submissions == primary.water.rendering_counts().depth_submissions,
		"resolved mode submits paired native passes")
	_check(primary.water.optical_capabilities().effective_mode == BezierWater3D.OpticalMode.RESOLVED, "resolved capability")
	var secondary_before := await _capture(second, "second-view")
	var resolved := await _capture(primary, "resolved")
	if graphical and report.renderer == "forward_plus":
		await _gpu_check(primary, resolved)
	primary.water.hide()
	await _frames()
	var opaque := await _capture(primary, "opaque-receivers")
	var secondary_after := await _capture(second, "second-view-after")
	if graphical:
		report.independent_view = _difference(secondary_before, secondary_after)
		_check(report.independent_view.changed == 0, "other viewport opaque snapshot is independent")
		_check(_difference(resolved, opaque).changed > 1000, "visible water optics change receiver pixels")
		var foreground_pixel := primary.camera.unproject_position(primary.foreground.position)
		var submerged_pixel := primary.camera.unproject_position(primary.submerged.position)
		_check(_at(resolved,foreground_pixel).is_equal_approx(_at(opaque,foreground_pixel)), "foreground prop remains unmodified")
		report.foreground_halo_pixels = _halo_pixels(resolved, opaque)
		_check(report.foreground_halo_pixels == 0, "no magenta foreground sampling halo")
		var submerged_color := _at(resolved,submerged_pixel)
		_check(submerged_color.r > submerged_color.g + 0.15 and submerged_color.r > 0.35, "submerged red prop visible through water")
		var dry_pixel := primary.camera.unproject_position(Vector3(3.2,0.5,0))
		_check(_at(resolved,dry_pixel).is_equal_approx(_at(opaque,dry_pixel)), "dry shoreline retains native terrain")
		# Adjacent high/low checker cells sampled at known terrain positions.
		var dark := primary.camera.unproject_position(Vector3(-3.75,-1.35,-3.75))
		var light := primary.camera.unproject_position(Vector3(-3.25,-1.225,-3.75))
		report.terrain_detail = {"opaque_contrast":_at(opaque,dark).get_luminance()-_at(opaque,light).get_luminance(),
			"water_contrast":_at(resolved,dark).get_luminance()-_at(resolved,light).get_luminance()}
		_check(absf(report.terrain_detail.water_contrast)>0.025, "submerged terrain texture retains contrast")
	primary.water.show()
	primary.water.optical_mode = BezierWater3D.OpticalMode.DIRECT
	await _frames()
	_check(primary.water.rendering_counts().depth_submissions == 0 and primary.water.rendering_counts().optical_submissions > 0,
		"direct reference has one optical submission per chart")
	var direct := await _capture(primary, "direct")
	if graphical:
		report.direct_error = _difference(resolved,direct)
		_check(report.direct_error.mean < 0.005, "direct and resolved optical output agreement")
	primary.water.optical_mode = BezierWater3D.OpticalMode.RESOLVED
	primary.foreground.position.x = -1.0
	await _frames()
	var moving := await _capture(primary, "moving-foreground")
	primary.water.hide()
	await _frames()
	var moved_opaque := await _capture(primary, "moving-foreground-opaque")
	if graphical:
		var position := primary.camera.unproject_position(primary.foreground.position)
		_check(_at(moving,position).is_equal_approx(_at(moved_opaque,position)), "moving foreground rejected at new location")
		report.moving_halo_pixels = _halo_pixels(moving, moved_opaque)
		_check(report.moving_halo_pixels == 0, "no halo after foreground movement")
		_check(_difference(moving,resolved).changed > 100, "moving foreground changes actual frame")
	# A late transparent probe behind the water is occluded by the native
	# resolved depth attachment, even though the optical material never writes depth.
	primary.depth_probe.show()
	await _frames()
	var probe_without := await _capture(primary, "probe-no-water")
	primary.water.show()
	await _frames()
	var probe_with := await _capture(primary, "probe-resolved")
	if graphical:
		var position := primary.camera.unproject_position(primary.depth_probe.position)
		_check(_at(probe_without,position).b > 0.8 and _at(probe_without,position).r > 0.8,
			"late transparent probe visible without water depth")
		_check(_at(probe_with,position).b < 0.8 or _at(probe_with,position).r < 0.8,
			"native nearest water depth occludes later probe")
	primary.depth_probe.hide()
	primary.water.refraction_amount = 0.0
	await _frames()
	var no_refraction := await _capture(primary, "no-refraction")
	primary.water.refraction_amount = 3.0
	await _frames()
	var refraction := await _capture(primary, "refraction")
	primary.water.tint_enabled = false
	await _frames()
	var no_tint := await _capture(primary, "no-tint")
	if graphical:
		report.refraction_change = _difference(no_refraction,refraction)
		report.tint_change = _difference(refraction,no_tint)
		_check(report.refraction_change.changed > 20 and report.tint_change.changed > 100, "refraction and attenuation controls affect receivers")
	primary.water.tint_enabled = true
	primary.water.refraction_amount = 1.0
	primary.water.flat = true
	await _frames()
	var flat := await _capture(primary, "flat")
	if graphical:
		_check(_difference(refraction,flat).changed > 100, "flat optical baseline")
	primary.water.flat = false
	# Resize and resolution scale exercise the viewport-owned opaque snapshots.
	primary.view.size = Vector2i(512,384)
	await _frames()
	var full_scale := await _capture(primary, "resized-full-scale")
	primary.view.scaling_3d_scale = 0.65
	await _frames()
	var scaled := await _capture(primary, "scaled-resolved")
	primary.water.optical_mode = BezierWater3D.OpticalMode.DIRECT
	await _frames()
	var scaled_direct := await _capture(primary, "scaled-direct")
	report.scale = {"requested":0.65,"viewport_scale":primary.view.scaling_3d_scale,
		"framebuffer":primary.water.rendering_counts().framebuffer}
	if graphical:
		report.scale.error = _difference(scaled,scaled_direct)
		report.scale.change_from_full_scale = _difference(full_scale,scaled)
		_check(scaled.get_size() == Vector2i(512,384) and report.scale.error.mean < 0.01, "resized render-scale composition")
	primary.water.optical_mode = BezierWater3D.OpticalMode.RESOLVED
	primary.view.scaling_3d_scale = 1.0
	primary.view.msaa_3d = Viewport.MSAA_4X
	await _frames()
	report.msaa = primary.water.optical_capabilities()
	var msaa := await _capture(primary, "msaa")
	if report.renderer == "mobile":
		_check(report.msaa.effective_mode == BezierWater3D.OpticalMode.OPAQUE, "Mobile MSAA explicit opaque fallback")
	else:
		_check(report.msaa.effective_mode == BezierWater3D.OpticalMode.RESOLVED, "native MSAA resolved path")
		if graphical:
			var position := primary.camera.unproject_position(primary.submerged.position)
			_check(_at(msaa,position).r > 0.3, "MSAA submerged receiver remains visible")
	primary.view.msaa_3d = Viewport.MSAA_DISABLED
	primary.camera.position = Vector3(-2,-0.35,1.5)
	primary.camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	primary.camera.look_at(Vector3(-2,0.4,-2))
	await _frames()
	var underside := await _capture(primary, "underwater-interface")
	primary.camera.position.y = 0.35
	primary.camera.look_at(Vector3(-2,0.15,-2))
	await _frames()
	var crossing := await _capture(primary, "crossing-interface")
	if graphical:
		_check(_difference(underside,crossing).changed > 100, "camera crossing interface remains renderable")
	# Grazing view with strong waves creates projected self-overlap. Hold geometry,
	# receiver state and time fixed across direct and resolved samples.
	primary.view.size = Vector2i(640,420)
	primary.camera.position = Vector3(-2,0.65,7)
	primary.camera.look_at(Vector3(-2,0.15,-1))
	primary.water.amplitude = 3.0
	primary.water.dry_culling = false
	primary.water.view_culling = false
	primary.water.maximum_density = 32
	second.view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	await _frames()
	if graphical:
		var grazing := await _capture(primary, "grazing-resolved")
		if report.renderer == "forward_plus":
			primary.water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
			await _frames()
			var gpu_grazing := await _capture(primary, "gpu-grazing-resolved")
			report.gpu_grazing_error = _difference(grazing, gpu_grazing)
			_check(report.gpu_grazing_error.mean < 0.01, "direct GPU grazing resolve agrees with nearest-depth baseline")
			primary.water.optical_mode = BezierWater3D.OpticalMode.RESOLVED
			await _frames()
		report.resolved = await _measure(primary, false)
		report.resolved_moving = await _measure(primary, true)
		primary.water.optical_mode = BezierWater3D.OpticalMode.DIRECT
		await _frames()
		var grazing_direct := await _capture(primary, "grazing-direct")
		report.direct = await _measure(primary, false)
		report.direct_moving = await _measure(primary, true)
		report.grazing_error = _difference(grazing,grazing_direct)
		_check(report.grazing_error.mean < 0.01, "grazing resolved and direct image agreement")
		primary.water.hide()
		await _frames()
		report.opaque = await _measure(primary, false)
		report.opaque_moving = await _measure(primary, true)
		primary.water.show()
		await _overdraw(primary)
	primary.water.optical_mode = BezierWater3D.OpticalMode.RESOLVED
	await _frames()
	var weak_material: WeakRef = weakref(primary.water.get_child(0).material_override)
	primary.view.free()
	second.view.free()
	await _frames()
	_check(weak_material.get_ref() == null, "pass material released with viewport")
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _gpu_check(fixture: Fixture, baseline: Image) -> void:
	fixture.water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
	await _frames()
	var counts := fixture.water.rendering_counts()
	var gpu: Dictionary = counts.get("gpu_resolve", {})
	report.gpu_resolve = gpu
	_check(gpu.get("status") == "active" and gpu.get("resolve_draws") == 1, "one real compositor optical draw")
	_check(gpu.get("upload_bytes") == 0, "stationary water chart data stays resident")
	var resolved := await _capture(fixture, "gpu-resolved")
	report.gpu_image_error = _difference(baseline, resolved)
	_check(report.gpu_image_error.mean < 0.005, "direct GPU optics agree with native baseline")
	var foreground := fixture.camera.unproject_position(fixture.foreground.position)
	_check(_at(resolved, foreground).is_equal_approx(_at(baseline, foreground)), "native foreground survives GPU optics")
	fixture.depth_probe.show()
	await _frames()
	var with_water := await _capture(fixture, "gpu-transparent-depth")
	fixture.water.hide()
	await _frames()
	var without_water := await _capture(fixture, "gpu-transparent-no-water")
	var pixel := fixture.camera.unproject_position(fixture.depth_probe.position)
	_check(_at(without_water, pixel).b > 0.8 and _at(with_water, pixel).b < 0.8,
		"GPU resolve writes depth for subsequent transparent geometry")
	fixture.depth_probe.hide()
	fixture.water.show()
	fixture.view.msaa_3d = Viewport.MSAA_4X
	await _frames()
	_check(fixture.water.optical_capabilities().status == "unsupported" and
		fixture.water.optical_capabilities().effective_mode == BezierWater3D.OpticalMode.RESOLVED,
		"MSAA reports the experimental limitation and uses the baseline")
	fixture.view.msaa_3d = Viewport.MSAA_DISABLED
	fixture.water.optical_mode = BezierWater3D.OpticalMode.RESOLVED
	await _frames()

func _fixture(size: Vector2i, foreground_color: Color) -> Fixture:
	var result := Fixture.new()
	result.view = SubViewport.new()
	result.view.size = size
	result.view.own_world_3d = true
	result.view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(result.view)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.11,0.16,0.22)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 1.0
	result.view.add_child(environment)
	result.camera = Camera3D.new()
	result.camera.position = Vector3(0,13,0)
	result.camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	result.camera.size = 9.0
	result.view.add_child(result.camera)
	result.camera.look_at(Vector3.ZERO, Vector3.FORWARD)
	result.terrain = BezierTerrain3D.new()
	result.terrain.cast_shadows = false
	result.view.add_child(result.terrain)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					heights.append((x*2.0+i*2.0/3.0-4.0)*0.25-0.3)
			patches.append({"origin":[x*2-4,z*2-4],"heights":heights})
	var imported := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":8,"patchSize":2,
		"origin":[-4,-4],"waterLevel":0.15,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch","patches":patches})
	_check(imported.ok(), "terrain fixture imports")
	result.terrain.install_terrain(imported.asset)
	var stack := BezierTerrainMaterial.new()
	stack.base = BezierSurfaceMaterial.new()
	stack.base.albedo = Color.WHITE
	stack.base.repeat_meters = 1.0
	var checker := Image.create_empty(32,32,false,Image.FORMAT_RGB8)
	for z in 32:
		for x in 32:
			checker.set_pixel(x,z,Color(0.8,0.76,0.42) if ((x<16)==(z<16)) else Color(0.28,0.39,0.17))
	stack.base.albedo_texture = ImageTexture.create_from_image(checker)
	result.terrain.terrain_material = stack
	result.water = BezierWater3D.new()
	result.water.extent = Rect2(-4,-4,8,8)
	result.water.grid = Vector2i(8,8)
	result.water.terrain = result.terrain
	result.water.animated = false
	result.water.wave_time = 1.25
	result.water.adaptive = false
	result.water.maximum_density = 20
	result.view.add_child(result.water)
	result.foreground = _prop(result.view,Vector3(-2,0.65,-1),foreground_color)
	result.submerged = _prop(result.view,Vector3(-2,-0.45,1),Color.RED)
	result.depth_probe = _prop(result.view,Vector3(-3,-0.45,-1),Color.MAGENTA,true)
	result.depth_probe.hide()
	return result

func _prop(parent: Node, at: Vector3, color: Color, transparent: bool = false) -> MeshInstance3D:
	var prop := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.7,0.2,0.7)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	if transparent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.render_priority = 100
		mesh.material = material
	else:
		mesh.material = material
	prop.mesh = mesh
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	prop.position = at
	parent.add_child(prop)
	return prop

func _frames(count: int = 5) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(fixture: Fixture, name: String) -> Image:
	if not graphical:
		return null
	var image := fixture.view.get_texture().get_image()
	_check(image.save_png(output.path_join(name+".png")) == OK, "capture "+name)
	return image

func _at(image: Image, position: Vector2) -> Color:
	var pixel := Vector2i(position).clamp(Vector2i.ZERO,image.get_size()-Vector2i.ONE)
	return image.get_pixel(pixel.x,pixel.y)

func _difference(a: Image,b: Image) -> Dictionary:
	var changed := 0
	var total := 0.0
	var maximum := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var first := a.get_pixel(x,y)
			var second := b.get_pixel(x,y)
			var error := (absf(first.r-second.r)+absf(first.g-second.g)+absf(first.b-second.b))/3.0
			total += error
			maximum = maxf(maximum,error)
			changed += int(error > 0.0)
	return {"changed":changed,"mean":total/(a.get_width()*a.get_height()),"max":maximum}

func _measure(fixture: Fixture, moving: bool) -> Dictionary:
	var rid := fixture.view.get_viewport_rid()
	var starting_transform := fixture.camera.transform
	RenderingServer.viewport_set_measure_render_time(rid,true)
	await _frames(12)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var intervals: Array[float] = []
	await RenderingServer.frame_post_draw
	var start := Time.get_ticks_usec()
	for i in 40:
		if moving:
			fixture.camera.position = starting_transform.origin + Vector3(sin(i*0.18)*0.5,0,0)
			fixture.camera.look_at(Vector3(-2,0.15,-1))
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now-start)/1000.0)
		start = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		var measured := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		if measured > 0.0:
			gpu.append(measured)
	fixture.camera.transform = starting_transform
	await _frames()
	var total := 0.0
	for interval in intervals:
		total += interval
	return {"frame_ms":_percentiles(intervals),"cpu_ms":_percentiles(cpu),"gpu_ms":_percentiles(gpu),
		"gpu_samples":gpu.size(),"delivered_fps":40000.0/total,
		"draw_calls":fixture.view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"primitives":fixture.view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),"water":fixture.water.rendering_counts()}

func _percentiles(values: Array[float]) -> Variant:
	if values.is_empty():
		return null
	values.sort()
	return {"p50":values[values.size()/2],"p95":values[ceili(values.size()*0.95)-1]}

func _halo_pixels(composed: Image, opaque: Image) -> int:
	var count := 0
	for y in composed.get_height():
		for x in composed.get_width():
			var color := composed.get_pixel(x,y)
			var base := opaque.get_pixel(x,y)
			if color.r > 0.8 and color.b > 0.8 and color.g < 0.25:
				if base.r < 0.8 or base.b < 0.8 or base.g >= 0.25:
					count += 1
	return count

func _overdraw(fixture: Fixture) -> void:
	fixture.terrain.hide()
	fixture.foreground.hide()
	fixture.submerged.hide()
	fixture.water.flat = true
	await _frames()
	var flat := await _coverage_capture(fixture, "coverage-flat")
	fixture.water.flat = false
	await _frames()
	var waves := await _coverage_capture(fixture, "coverage-waves")
	var peak := 0.0
	for y in flat.get_height():
		for x in flat.get_width():
			peak = maxf(peak,flat.get_pixel(x,y).r)
	var overlapping := 0
	for y in waves.get_height():
		for x in waves.get_width():
			overlapping += int(waves.get_pixel(x,y).r > peak+0.02)
	report.overdraw = {"flat_peak_red":peak,"wave_pixels_above_flat_peak":overlapping}
	_check(overlapping>100, "grazing benchmark has actual overlapping water coverage")
	fixture.terrain.show()
	fixture.foreground.show()
	fixture.submerged.show()

func _coverage_capture(fixture: Fixture, name: String) -> Image:
	var saved: Dictionary[GeometryInstance3D, Material] = {}
	for child: GeometryInstance3D in fixture.water.get_children():
		var original := child.material_override as ShaderMaterial
		saved[child] = original
		var material := ShaderMaterial.new()
		material.shader = preload("res://overdraw.gdshader")
		fixture.water.bind_wave_state(material)
		for parameter in ["chart_origin","chart_extent","chart_columns","resolution","splats","edge_density"]:
			material.set_shader_parameter(parameter,original.get_shader_parameter(parameter))
		child.material_override = material
	await _frames()
	var image := await _capture(fixture,name)
	for child: GeometryInstance3D in saved:
		child.material_override = saved[child]
	return image
