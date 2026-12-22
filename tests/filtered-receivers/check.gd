extends Node3D

var failures: Array[String] = []
var report: Dictionary = {}
var output: String
var graphical: bool
var view: SubViewport
var camera: Camera3D
var water: BezierWater3D
var terrain: BezierTerrain3D
var sun: DirectionalLight3D
var projector: BezierProjectedLight3D
var receiver: MeshInstance3D
var blocker: MeshInstance3D
var wet_material: BezierWetReceiverMaterial
var probe: MeshInstance3D

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	graphical = DisplayServer.get_name() != "headless"
	report = {"backend":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"graphical":graphical,"packaged":args.has("packaged")}
	if report.packaged:
		_check(not OS.has_feature("editor") and not DirAccess.dir_exists_absolute("res://addons/estragon"), "ordinary game export")
	_fixture()
	await _frames()
	_check(projector.projection_stats().receiver_mode=="direct" and projector.projection_stats().mesh_receivers==1,
		"terrain and registered mesh use the same filtered projector")
	var material := terrain.get_child(0).get_child(0).material_override as ShaderMaterial
	_check(material.shader.resource_path.ends_with("terrain_filtered.gdshader"),
		"fixed terrain uses the filtered shader variant")
	_check(material.get_shader_parameter("heights") != null and material.get_shader_parameter("layered_surface") == true,
		"live shader switch retains height and layered material inputs")
	var updates: int = projector.projection_stats().updates
	_toggles(false,false,false)
	await _frames()
	var baseline := _capture("bed-baseline")
	_toggles(true,false,false)
	await _frames()
	var tinted := _capture("bed-tint")
	_toggles(false,true,false)
	await _frames()
	var gained := _capture("bed-concentration")
	_toggles(false,false,true)
	await _frames()
	var depleted := _capture("bed-depletion")
	_check(projector.projection_stats().updates==updates, "receiver-only toggles reuse frozen irradiance")
	if graphical:
		report.tint = _changes(baseline,tinted)
		report.concentration = _changes(baseline,gained)
		report.depletion = _changes(baseline,depleted)
		_check(report.tint.darker>1000 and report.concentration.brighter>1000 and report.depletion.darker>1000,
			"tint, concentration and depletion independently change actual bed")
		_check(report.concentration.darker<40 and report.depletion.brighter<40, "gain and loss have independent signs")
		var dry := Vector3(3.6,0.85,1)
		_check(_at(baseline,dry).is_equal_approx(_at(tinted,dry)) and
			_at(baseline,dry).is_equal_approx(_at(gained,dry)) and
			_at(baseline,dry).is_equal_approx(_at(depleted,dry)), "dry side of steep shore is unchanged")
		var wet_top := receiver.position + Vector3.UP*0.14
		var base := _at(baseline,wet_top)
		var submerged := _at(tinted,wet_top)
		report.mesh_tint = {"base":[base.r,base.g,base.b],"wet":[submerged.r,submerged.g,submerged.b]}
		_check(base.r-submerged.r>0.012 and base.r-submerged.r>base.b-submerged.b,
			"native submerged prop receives wavelength-dependent direct loss")
		var bed := Vector3(-5,-1.1,1.6)
		_check(_at(baseline,bed).r-_at(tinted,bed).r>0.018, "deep terrain receives filtered sunlight")
	_toggles(true,true,true)
	await _frames()
	var combined := _capture("bed-combined")
	var reflection_paused: bool = water.reflection_stats().get("status") == "no visible optical water"
	_check(reflection_paused, "ground inspection suspends the reflection viewport")
	water.show()
	await _frames()
	var normal := _capture("water-composed")
	var mirror_texture := water.reflection_texture()
	_check(mirror_texture!=null, "native reflection remains available in normal view")
	var mirror := _capture_texture(mirror_texture,"dry-mirror")
	probe.show()
	await _frames()
	var opaque_through := _capture("opaque-with-water")
	water.hide()
	await _frames()
	var opaque_inspection := _capture("opaque-inspection")
	probe.hide()
	await _frames()
	if graphical:
		report.opaque_parity = _changes(opaque_inspection,opaque_through)
		_check(report.opaque_parity.changed<=10, "showing water preserves the frozen opaque bed pass")
		_check(_changes(combined,normal).changed>1000, "normal view composes the lit bed through water")
	water.show()
	await _frames()
	var mirror_updates: int = water.reflection_stats().updates
	_toggles(false,false,false)
	await _frames()
	var mirror_after := _capture_texture(water.reflection_texture(),"dry-mirror-toggles-off")
	_check(water.reflection_stats().updates==mirror_updates, "receiver-only toggles leave reflection cache valid")
	if graphical:
		report.mirror_parity = _changes(mirror,mirror_after)
		_check(report.mirror_parity.changed<=10, "dry reflection excludes receiver modulation")
	water.tint_enabled = true
	await _frames()
	var view_tinted := _capture("view-path-tinted")
	water.tint_enabled = false
	await _frames()
	var view_clear := _capture("view-path-clear")
	if graphical:
		report.view_path = _changes(view_clear,view_tinted)
		_check(report.view_path.changed>1000, "compositor view absorption is independent of sunlight tint")
	water.hide()
	# A moving dry box projects an ordinary native directional shadow onto
	# submerged terrain. The caustic receiver may not light through it.
	await _frames()
	var shadow_base := _capture("bed-shadow-baseline")
	_toggles(false,true,false)
	await _frames()
	var in_shadow := _capture("bed-shadow-caustics")
	var old_blocker := blocker.position
	blocker.position.z += 3.0
	await _frames()
	var moved := _capture("bed-shadow-moved")
	_toggles(false,false,false)
	await _frames()
	var moved_plain := _capture("bed-shadow-moved-baseline")
	if graphical:
		var cast_point := blocker.position - Vector3(0,0,3) \
			- sun.global_basis.z*((blocker.position.y+1.1)/sun.global_basis.z.y)
		report.shadow = _shadow_response(shadow_base,in_shadow,moved_plain,moved,cast_point)
		_check(report.shadow.revealed>20 and report.shadow.suppressed>10 and report.shadow.gain_ratio<0.95,
			"native moving occluder reduces concentrated sunlight in its shadow")
	blocker.position = old_blocker
	receiver.position.y = 0.75
	await _frames()
	var above_before := _capture("prop-raised")
	_toggles(true,true,true)
	await _frames()
	var above_after := _capture("prop-raised-filtered")
	if graphical:
		_check(_at(above_before,receiver.position+Vector3.UP*0.14).is_equal_approx(
			_at(above_after,receiver.position+Vector3.UP*0.14)), "above-water native prop stays unfiltered")
	water.show()
	await _frames()
	var mirror_world := water.get_node("PlanarReflection") as SubViewport
	var found_dry := false
	for child: Node in mirror_world.get_children():
		if child is MeshInstance3D and child.global_transform == receiver.global_transform:
			found_dry = child.get_surface_override_material(0) == wet_material.dry_material
	_check(found_dry, "raised reflected prop uses original dry material")
	water.hide()
	receiver.position.y = -0.65
	var old_updates: int = projector.projection_stats().updates
	water.level = -1.25
	await _frames()
	var low := _capture("bed-lowered-water")
	_check(projector.projection_stats().updates>old_updates, "water level updates irradiance and receiver mask")
	_toggles(false,false,false)
	await _frames()
	var low_disabled := _capture("bed-lowered-toggles-off")
	if graphical:
		report.lowered_parity = _changes(low,low_disabled)
		_check(report.lowered_parity.changed<=10, "lowered water removes underwater filtering from exposed bed")
	water.level = 0.0
	sun.rotation_degrees = Vector3(-31,70,0)
	sun.shadow_caster_mask = 1
	terrain.cast_shadows = true
	_toggles(true,true,true)
	await _frames()
	var ridge := _capture("terrain-ridge-shadow")
	terrain.cast_shadows = false
	await _frames()
	var ridge_lit := _capture("terrain-ridge-unshadowed")
	if graphical:
		report.ridge_shadow = _ridge_pixels(ridge,ridge_lit)
		_check(report.ridge_shadow>40, "native terrain shadows modulate the submerged receiver")
	terrain.cast_shadows = true
	sun.rotation_degrees = Vector3(-50,-45,0)
	sun.shadow_caster_mask = 2
	water.reflection_enabled = false
	if graphical:
		await _fog_and_background()
	water.show()
	terrain.apply_quality(BezierTerrain3D.Quality.BALANCED)
	await _frames()
	_check(terrain.rendering_counts().get("grouped",false) or report.backend=="mobile", "adaptive native receiver path")
	if graphical:
		_toggles(true,true,true)
		await _frames()
		_capture("adaptive-water")
		report.cached = await _benchmark(false)
		report.live = await _benchmark(true)
		projector.enabled = false
		receiver.material_override = wet_material.dry_material
		water.wave_time = 1.25
		await _frames()
		report.stock = await _benchmark(false)
	projector.enabled = false
	await _frames()
	_check(wet_material.get_shader_parameter("projected_light_enabled")==false,
		"disabling projector releases explicit mesh binding")
	_check(projector.irradiance_texture()==null, "disabled projector publishes no stale texture")
	projector.queue_free()
	await _frames()
	_check(view.get_node_or_null("ProjectedLight")==null, "projector and target release on removal")
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _fog_and_background() -> void:
	var environment := (view.get_child(0) as WorldEnvironment).environment
	await _frames()
	var fogged := _capture("fogged-bed")
	environment.fog_enabled = false
	await _frames()
	var clear := _capture("bed-without-fog")
	report.opaque_fog = _changes(clear,fogged)
	_check(report.opaque_fog.changed>1000, "native fog affects the filtered opaque bed")
	environment.fog_enabled = true
	var pose := camera.transform
	camera.position = Vector3(0,-4,0.5)
	camera.look_at(Vector3.ZERO)
	terrain.hide()
	receiver.hide()
	blocker.hide()
	await _frames()
	var background := _capture("below-background")
	water.show()
	water.tint_enabled = false
	await _frames()
	var surface := _capture("below-water-clear")
	water.tint_enabled = true
	await _frames()
	var tinted := _capture("below-water-tinted")
	report.background_view_path = _changes(surface,tinted)
	_check(report.background_view_path.changed<=10, "view-path absorption leaves background without a receiver alone")
	var background_rgb := _at(background,Vector3.ZERO)
	var surface_rgb := _at(surface,Vector3.ZERO)
	var difference := absf(background_rgb.get_luminance()-surface_rgb.get_luminance())
	report.background_surface_delta = difference
	_check(difference>0.002 and difference<0.12, "water interface transmits background with a Fresnel contribution")
	water.tint_enabled = false
	camera.transform = pose
	terrain.show()
	receiver.show()
	blocker.show()

func _fixture() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(600,450)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color(0.09,0.16,0.22)
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color.WHITE
	world.environment.ambient_light_energy = 0.20
	world.environment.fog_enabled = true
	world.environment.fog_light_color = Color(0.20,0.27,0.33)
	world.environment.fog_density = 0.006
	view.add_child(world)
	camera = Camera3D.new()
	camera.position = Vector3(0,14,3)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 13.8
	camera.near = 0.15
	camera.far = 60.0
	view.add_child(camera)
	camera.look_at(Vector3.ZERO)
	camera.current = true
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50,-45,0)
	sun.light_energy = 0.85
	sun.shadow_enabled = true
	sun.shadow_caster_mask = 2
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 44
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 0.3
	view.add_child(sun)
	terrain = BezierTerrain3D.new()
	view.add_child(terrain)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					var px := -6.0 + x*3.0+i
					heights.append(-1.1+clampf(px,0.0,1.25)*1.56)
			patches.append({"origin":[x*3-6,z*3-6],"heights":heights})
	var result := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":12,"patchSize":3,
		"origin":[-6,-6],"waterLevel":0,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch",
		"patches":patches})
	_check(result.ok() and terrain.install_terrain(result.asset)==OK, "steep shore fixture imports")
	terrain.terrain_material = BezierTerrainMaterial.grass_and_sand()
	terrain.terrain_material.base.albedo = Color(0.54,0.54,0.54)
	receiver = _box(Vector3(-3.8,-0.65,1.8),Vector3(0.7,0.3,0.7),Color(0.55,0.55,0.55))
	wet_material = BezierWetReceiverMaterial.from_standard(receiver.mesh.surface_get_material(0) as StandardMaterial3D)
	_check(wet_material != null, "ordinary opaque mesh material has a wet adapter")
	receiver.material_override = wet_material
	blocker = _box(Vector3(-3.0,1.1,-0.6),Vector3(1.25,0.5,1.25),Color(0.65,0.33,0.15))
	blocker.layers = 2
	water = BezierWater3D.new()
	water.extent = Rect2(-6,-6,12,12)
	water.grid = Vector2i(6,6)
	water.level = 0.0
	water.amplitude = 2.0
	water.animated = false
	water.wave_time = 1.25
	water.terrain = terrain
	water.refraction_amount = 0.0
	water.tint_enabled = false
	water.reflection_enabled = true
	water.reflection_lights.assign([sun])
	water.reflection_meshes.assign([receiver,blocker])
	water.hide()
	view.add_child(water)
	projector = BezierProjectedLight3D.new()
	projector.name = "ProjectedLight"
	projector.water = water
	projector.sun = sun
	projector.filter_receivers = true
	projector.strength = 0.75
	projector.coverage_radius = 6.0
	projector.receiver_resolution = 65
	projector.mesh_receivers.assign([wet_material])
	view.add_child(projector)
	probe = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2,2)
	probe.mesh = quad
	probe.custom_aabb = AABB(Vector3(-100,-100,-100),Vector3(200,200,200))
	probe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var diagnostic := ShaderMaterial.new()
	diagnostic.shader = preload("res://opaque_probe.gdshader")
	diagnostic.render_priority = 100
	probe.material_override = diagnostic
	probe.hide()
	view.add_child(probe)

func _box(at: Vector3, dimensions: Vector3, color: Color) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	mesh.material = material
	instance.mesh = mesh
	instance.position = at
	view.add_child(instance)
	return instance

func _toggles(tint: bool, gain: bool, loss: bool) -> void:
	projector.receiver_tint = tint
	projector.concentration = gain
	projector.depletion = loss

func _benchmark(live: bool) -> Dictionary:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid,true)
	water.wave_time = 1.25
	await _frames(12)
	var intervals: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var start := Time.get_ticks_usec()
	var previous := start
	for i in 32:
		if live:
			water.wave_time = 1.25 + (i+1)*0.015625
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now-previous)/1000.0)
		previous = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		var elapsed := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		if elapsed>0.0:
			gpu.append(elapsed)
	return {"fps":32000000.0/(previous-start),"frame_ms":_percentiles(intervals),
		"viewport_cpu_ms":_percentiles(cpu),"viewport_gpu_ms":_percentiles(gpu),
		"draw_calls":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"visible_primitives":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"projection":projector.projection_stats(),"terrain":terrain.rendering_counts()}

func _percentiles(samples: Array[float]) -> Variant:
	if samples.is_empty():
		return null
	samples.sort()
	return {"p50":samples[samples.size() >> 1],"p95":samples[ceili(samples.size()*0.95)-1]}

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error(label)

func _frames(count: int = 6) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(name: String) -> Image:
	return _capture_texture(view.get_texture(),name)

func _capture_texture(texture: Texture2D,name: String) -> Image:
	if not graphical:
		return null
	var image := texture.get_image()
	_check(image.save_png(output.path_join(name+".png"))==OK, "capture "+name)
	return image

func _at(image: Image,point: Vector3) -> Color:
	var pixel := Vector2i(camera.unproject_position(point)).clamp(Vector2i.ZERO,image.get_size()-Vector2i.ONE)
	return image.get_pixel(pixel.x,pixel.y)

func _changes(a: Image,b: Image) -> Dictionary:
	var brighter := 0
	var darker := 0
	var changed := 0
	var sum := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var first := a.get_pixel(x,y)
			var second := b.get_pixel(x,y)
			var error := absf(second.r-first.r)+absf(second.g-first.g)+absf(second.b-first.b)
			sum += error/3.0
			changed += int(error>0.024)
			var delta := second.get_luminance()-first.get_luminance()
			brighter += int(delta>0.012)
			darker += int(delta< -0.012)
	return {"brighter":brighter,"darker":darker,"changed":changed,"mean_rgb_error":sum/(a.get_width()*a.get_height())}

func _shadow_response(shadow: Image, gained: Image, revealed: Image, revealed_gain: Image, point: Vector3) -> Dictionary:
	var center := Vector2i(camera.unproject_position(point))
	var lit := 0
	var suppressed := 0
	var shadow_gain := 0.0
	var open_gain := 0.0
	var greatest := 0.0
	for y in range(center.y-15,center.y+16):
		for x in range(center.x-15,center.x+16):
			var first := shadow.get_pixel(x,y).get_luminance()
			var open := revealed.get_pixel(x,y).get_luminance()
			var before_gain := gained.get_pixel(x,y).get_luminance()-first
			var after_gain := revealed_gain.get_pixel(x,y).get_luminance()-open
			greatest = maxf(greatest,open-first)
			if open-first>0.065:
				lit += 1
				if after_gain>0.022:
					open_gain += after_gain
					shadow_gain += maxf(before_gain,0.0)
					suppressed += int(before_gain < after_gain * 0.9)
	return {"revealed":lit,"suppressed":suppressed,"peak_shadow_difference":greatest,
		"gain_ratio":shadow_gain/maxf(open_gain,0.00001)}

func _ridge_pixels(shadow: Image, unshadowed: Image) -> int:
	var count := 0
	for z in range(-25,30):
		for x in range(-20,-3):
			var p := Vector3(x*0.1,-1.1,z*0.1)
			count += int(_at(unshadowed,p).get_luminance()-_at(shadow,p).get_luminance()>0.04)
	return count
