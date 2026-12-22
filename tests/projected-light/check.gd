extends Node3D

const GRID := preload("res://addons/bezier_splatting/rendering/projected_receiver_grid.gd")
var failures: Array[String] = []
var report: Dictionary = {}
var output: String
var graphical: bool
var view: SubViewport
var camera: Camera3D
var water: BezierWater3D
var terrain: BezierTerrain3D
var sun: DirectionalLight3D
var light: BezierProjectedLight3D

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	graphical = DisplayServer.get_name() != "headless"
	report = {"backend":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"graphical":graphical,"packaged":args.has("packaged")}
	if report.packaged:
		_check(not OS.has_feature("editor") and not DirAccess.dir_exists_absolute("res://addons/estragon"), "standalone game")
	_fixture()
	var flat := _asset(0)
	_check(terrain.install_terrain(flat)==OK, "analytic flat terrain installs")
	await _frames()
	var stats := light.projection_stats()
	_check(stats.status=="active" and stats.rays==4096 and stats.ground_bound, "native beam projection bound")
	var builds: int = stats.receiver_builds
	var build_start := Time.get_ticks_usec()
	var packed := GRID.new()
	packed.build(flat,65,true)
	var floating := GRID.new()
	floating.build(flat,65,false)
	var packed_value := packed.texture.get_image().get_pixel(32,32)
	var normalized := (packed_value.r*256.0 + packed_value.g)/257.0
	_check(absf(packed.height_range.x+normalized*packed.height_range.y+1.0)<0.00001 and
		absf(floating.height_range.x+floating.texture.get_image().get_pixel(0,0).r*floating.height_range.y+1.0)<0.00001,
		"packed and float receiver endpoints reconstruct exact constant")
	report.grid_pair_usec = Time.get_ticks_usec()-build_start
	var gradient := _asset(1)
	packed.build(gradient,17,true)
	floating.build(gradient,17,false)
	var packed_image := packed.texture.get_image()
	var float_image := floating.texture.get_image()
	var greatest := 0.0
	for x in 17:
		var sample := packed_image.get_pixel(x,8)
		var decoded := (sample.r*256.0+sample.g)/257.0
		greatest = maxf(greatest,absf(decoded-float_image.get_pixel(x,8).r)*packed.height_range.y)
	_check(greatest <= packed.height_range.y/65535.0, "16-bit height packing error below one quantization step")
	report.receiver_quantization_max = greatest
	if graphical:
		await _trace_checks()
		var captured := _map()
		report.flat_flux = _distribution(captured, true)
		_check(absf(report.flat_flux.mean-1.0)<0.13 and report.flat_flux.max-report.flat_flux.min<0.22,
			"flat interior flux is nearly uniform and normalized")
		light.rays_per_axis = 96
		await _frames()
		report.dense_flat_flux = _distribution(_map(), true)
		_check(absf(report.dense_flat_flux.mean-report.flat_flux.mean)<0.12, "density preserves mean flux")
		light.rays_per_axis = 64
		await _frames()
	water.flat = false
	await _frames()
	var first := _capture("bed-time-0")
	var first_map := _map() if graphical else null
	if graphical:
		if report.backend != "gl_compatibility":
			light.packed_irradiance = true
			await _frames()
		var compact := _map()
		report.packed_saturated_texels = _saturated(compact)
		report.strong_target_error = _error(first_map,compact)
		light.packed_irradiance = false
		await _frames()
	sun.rotation_degrees = Vector3(-68,22,0)
	await _frames()
	var lit := _capture("bed-oblique-sun")
	if graphical:
		report.sun_changes = _difference(first,lit)
		_check(report.sun_changes > 500, "sun direction changes the actual bed")
	water.wave_time = 1.25
	await _frames()
	var animated := _capture("bed-time-125")
	if graphical:
		report.time_changes = _difference(lit,animated)
		_check(report.time_changes > 1500, "wave motion changes caustics on static terrain")
		var wave_stats := _distribution(first_map,true)
		report.wave_flux = wave_stats
		_check(wave_stats.max-wave_stats.min>0.35, "wave refraction concentrates flux")
	light.inspect_ground = false
	await _frames()
	var unlit := _capture("bed-unlit")
	if graphical:
		report.brightened_pixels = _brighter(animated,unlit)
		_check(report.brightened_pixels>1500, "additive caustics brighten native terrain")
	light.inspect_ground = true
	var deep_map := _map() if graphical else null
	_check(terrain.install_terrain(_asset(1))==OK, "shallower authored receiver installs")
	await _frames()
	_check(light.projection_stats().receiver_builds==builds+1, "terrain revision rebuilds receiver exactly once")
	if graphical:
		var shallow_map := _map()
		report.depth_change = _difference(deep_map,shallow_map)
		_check(report.depth_change>1000, "receiver depth changes projected pattern")
		_capture("bed-shallow")
		light.packed_receiver = true
		await _frames()
		report.packed_receiver_error = _error(shallow_map,_map())
		_check(report.packed_receiver_error.mean<0.025, "packed height agrees with float height projection")
		light.packed_receiver = false
		await _frames()
		if report.backend != "gl_compatibility":
			light.packed_irradiance = true
			await _frames()
			report.packed_target_error = _error(shallow_map,_map())
			_check(report.packed_target_error.mean<0.06, "packed irradiance approximates float energy")
			light.packed_irradiance = false
			await _frames()
	_check(terrain.install_terrain(_asset(2))==OK, "split wet/dry fixture installs")
	await _frames()
	if graphical:
		var shore := _map()
		_capture("bed-shoreline")
		report.dry_peak = _region_peak(shore, Rect2i(212,32,40,190))
		report.wet_peak = _region_peak(shore, Rect2i(20,32,70,190))
		_check(report.dry_peak<0.005 and report.wet_peak>0.2, "dry and out-of-domain texels do not receive light")
		await _shore_trace()
	light.coverage_radius = 2.0
	camera.position.x = -1.8
	await _frames()
	var previous: Array = light.projection_stats().region
	camera.position.x = 1.8
	await _frames()
	_check(light.projection_stats().region != previous, "local projection follows camera")
	light.coverage_radius = 4.0
	camera.position.x = 0.0
	var ray_count: int = light.projection_stats().rays
	terrain.apply_quality(BezierTerrain3D.Quality.PERFORMANCE)
	await _frames()
	_check(light.projection_stats().rays==ray_count, "ray count independent of terrain LOD")
	terrain.clear_terrain()
	await _frames()
	_check(light.irradiance_texture()==null, "terrain removal invalidates irradiance immediately")
	terrain.install_terrain(flat)
	await _frames()
	_check(light.irradiance_texture()!=null, "reload restores irradiance")
	sun.light_energy = 0.0
	await _frames()
	_check(light.irradiance_texture()==null, "disabled direct sunlight releases active projection")
	sun.light_energy = 0.65
	await _frames()
	if graphical:
		report.float_or_default = await _benchmark(false)
		if report.backend != "gl_compatibility":
			report.packed = await _benchmark(true)
	light.queue_free()
	await _frames()
	_check(view.get_node_or_null("ProjectedLight")==null, "projection viewport retires with owner")
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _trace_checks() -> void:
	var vertical := await _ray(Vector2.ZERO,Vector3.UP)
	_check(vertical.distance_to(Vector3(0,-1,0))<0.012, "GPU vertical flat ray matches expected hit")
	var solar := Vector3(0.6,0.8,0)
	var refracted_x := -solar.x*0.75019
	var expected := Vector3(refracted_x / sqrt(1.0-refracted_x*refracted_x),-1,0)
	var diagonal := await _ray(Vector2.ZERO,solar)
	_check(diagonal.distance_to(expected)<0.012, "GPU oblique Snell hit matches analytic hit")
	var escaped := await _ray(Vector2(-3.95,0),solar)
	_check(escaped==Vector3.INF, "ray exits domain before intersection")
	_check(await _ray(Vector2(4.1,0),Vector3.UP)==Vector3.INF, "outside rays rejected")
	water.flat = false
	water.wave_time = 0.7
	var q := Vector2(0.45,-0.3)
	var sample := water.sample(q)
	var incidence := sample.normal.dot(solar)
	var eta := 0.75019
	var direction := -solar*eta + sample.normal*(eta*incidence-sqrt(1.0-eta*eta*(1.0-incidence*incidence)))
	var entry := Vector3(q.x,sample.height,q.y)
	expected = entry + direction*((-1.0-entry.y)/direction.y)
	var wave := await _ray(q,solar)
	_check(wave.distance_to(expected)<0.012, "fixed-time GPU wave ray matches shared CPU wave and Snell")
	report.trace_hits = {"flat":[vertical.x,vertical.y,vertical.z],"oblique":[diagonal.x,diagonal.y,diagonal.z],
		"wave":[wave.x,wave.y,wave.z],"wave_expected":[expected.x,expected.y,expected.z]}
	water.flat = true
	water.wave_time = 0.0
	await _frames()

func _shore_trace() -> void:
	water.flat = true
	_check(await _ray(Vector2(3,0),Vector3.UP)==Vector3.INF, "dry entry rejected")
	# Uphill sun ray is blocked by the exposed ridge at X=0.
	var low_sun := Vector3(0.95,0.3122499,0)
	light.entry_shadows = true
	var blocked := await _ray(Vector2(-0.55,0),low_sun)
	light.entry_shadows = false
	var unblocked := await _ray(Vector2(-0.55,0),low_sun)
	_check(blocked==Vector3.INF and unblocked.is_finite(), "terrain entry shadow rejects a ray that otherwise reaches the bed")
	light.entry_shadows = true
	water.flat = false

func _ray(origin: Vector2, direction: Vector3) -> Vector3:
	var target := SubViewport.new()
	target.size = Vector2i(8,8)
	target.disable_3d = true
	add_child(target)
	var rect := ColorRect.new()
	rect.size = Vector2(8,8)
	var material := ShaderMaterial.new()
	material.shader = preload("res://trace.gdshader")
	light.bind_trace_state(material,direction,12.0)
	material.set_shader_parameter("entry_point",origin)
	rect.material = material
	target.add_child(rect)
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await _frames()
	var sample := target.get_texture().get_image().get_pixel(4,4)
	target.free()
	return Vector3.INF if sample.r==0.0 and sample.g==0.0 and sample.b==0.0 else Vector3(
		origin.x+(sample.r-0.5)*2.5, -1.0+(sample.b-0.5)*2.5, origin.y+(sample.g-0.5)*2.5)

func _fixture() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(480,420)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var background := WorldEnvironment.new()
	background.environment = Environment.new()
	background.environment.background_mode = Environment.BG_COLOR
	background.environment.background_color = Color(0.08,0.12,0.17)
	background.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	background.environment.ambient_light_energy = 0.45
	view.add_child(background)
	camera = Camera3D.new()
	camera.position = Vector3(0,12,0)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 9
	view.add_child(camera)
	camera.look_at(Vector3.ZERO,Vector3.FORWARD)
	camera.current = true
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-90,0,0)
	sun.light_energy = 0.65
	view.add_child(sun)
	terrain = BezierTerrain3D.new()
	view.add_child(terrain)
	terrain.terrain_material = BezierTerrainMaterial.grass_and_sand()
	water = BezierWater3D.new()
	water.terrain = terrain
	water.level = 0
	water.amplitude = 2.25
	water.flat = true
	water.animated = false
	water.hide()
	view.add_child(water)
	light = BezierProjectedLight3D.new()
	light.name = "ProjectedLight"
	light.water = water
	light.sun = sun
	light.inspect_ground = true
	light.coverage_radius = 4
	light.receiver_resolution = 65
	view.add_child(light)

func _asset(mode: int) -> BezierTerrainAsset:
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					var px := -4.0 + x*2.0+i*2.0/3.0
					var value := -1.0 if mode==0 else (-0.38+px*0.025 if mode==1 else (-1.0 if x<2 else 0.65))
					heights.append(value)
			patches.append({"origin":[x*2-4,z*2-4],"heights":heights})
	var result := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":8,"patchSize":2,
		"origin":[-4,-4],"waterLevel":0,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch",
		"patches":patches})
	_check(result.ok(), "fixture imports")
	return result.asset

func _frames(count: int = 5) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(name: String) -> Image:
	if not graphical:
		return null
	var image := view.get_texture().get_image()
	_check(image.save_png(output.path_join(name+".png"))==OK,"native capture "+name)
	return image

func _map() -> Image:
	var image := light.irradiance_texture().get_image()
	image.convert(Image.FORMAT_RGBAF)
	var gain: float = light.projection_stats().decode_scale
	for z in image.get_height():
		for x in image.get_width():
			var energy := image.get_pixel(x,z).r * gain
			image.set_pixel(x,z,Color(energy,0,0,1))
	return image

func _distribution(image: Image, interior: bool) -> Dictionary:
	var margin := 42 if interior else 0
	var minimum := INF
	var maximum := 0.0
	var total := 0.0
	var count := 0
	for y in range(margin,image.get_height()-margin):
		for x in range(margin,image.get_width()-margin):
			var energy := image.get_pixel(x,y).r
			minimum = minf(minimum,energy)
			maximum = maxf(maximum,energy)
			total += energy
			count += 1
	return {"min":minimum,"max":maximum,"mean":total/count}

func _error(a: Image,b: Image) -> Dictionary:
	var total := 0.0
	var peak := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var error := absf(a.get_pixel(x,y).r-b.get_pixel(x,y).r)
			total += error
			peak = maxf(peak,error)
	return {"mean":total/(a.get_width()*a.get_height()),"peak":peak}

func _difference(a: Image,b: Image) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			count += int(absf(a.get_pixel(x,y).r-b.get_pixel(x,y).r)>0.008)
	return count

func _brighter(a: Image,b: Image) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			count += int(a.get_pixel(x,y).get_luminance()-b.get_pixel(x,y).get_luminance()>0.012)
	return count

func _region_peak(image: Image, rect: Rect2i) -> float:
	var peak := 0.0
	for y in range(rect.position.y,rect.end.y):
		for x in range(rect.position.x,rect.end.x):
			peak = maxf(peak,image.get_pixel(x,y).r)
	return peak

func _saturated(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			count += int(image.get_pixel(x,y).r>=4.0)
	return count

func _benchmark(packed: bool) -> Dictionary:
	light.packed_irradiance = packed
	water.wave_time = 1.25
	await _frames(10)
	var intervals: Array[float] = []
	var gpu: Array[float] = []
	var cpu: Array[float] = []
	var previous := Time.get_ticks_usec()
	var start := previous
	for i in 32:
		water.wave_time = 1.25+(i+1)*0.015625
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now-previous)/1000.0)
		previous = now
		var stats := light.projection_stats()
		if stats.viewport_gpu_ms > 0:
			gpu.append(stats.viewport_gpu_ms)
		cpu.append(stats.viewport_cpu_ms)
	return {"fps":32000000.0/(previous-start),"frame_ms":_percentiles(intervals),"target_gpu_ms":_percentiles(gpu),
		"target_cpu_ms":_percentiles(cpu),"projection":light.projection_stats(),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)}

func _percentiles(samples: Array[float]) -> Variant:
	if samples.is_empty():
		return null
	samples.sort()
	return {"p50":samples[samples.size() >> 1],"p95":samples[ceili(samples.size()*0.95)-1]}

func _check(ok: bool, description: String) -> void:
	if not ok:
		failures.append(description)
		push_error(description)
