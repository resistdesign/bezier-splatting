extends Node3D

var failures: Array[String] = []
var report: Dictionary = {}
var output: String
var graphical: bool
var view: SubViewport
var camera: Camera3D
var water: BezierWater3D
var terrain: BezierTerrain3D
var environment: Environment
var sun: DirectionalLight3D
var prop: MeshInstance3D
var receiver: MeshInstance3D

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	graphical = DisplayServer.get_name() != "headless"
	report = {"backend":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(), "graphical":graphical, "packaged":args.has("packaged")}
	if report.packaged:
		_check(not OS.has_feature("editor") and not DirAccess.dir_exists_absolute("res://addons/estragon"), "standalone game")
	_fixture()
	if graphical:
		for frame in 6:
			await _frames(1)
			if _updates() > 0:
				break
		var first_terrain: Dictionary = water.reflection_stats().get("terrain", {})
		_check(first_terrain.get("cells", first_terrain.get("splats", 0)) > 0,
			"first scheduled mirror frame includes terrain before it is cached")
	await _frames()
	var initial_updates := _updates()
	var initial := _capture(water.reflection_texture(),"reflection")
	var composed := _capture(view.get_texture(),"composed")
	_check(water.reflection_stats().status == "cached" and initial_updates > 0, "stationary mirror caches")
	_check(water.reflection_stats().resolution == [320,210], "initial half-resolution target")
	await _frames()
	_check(_updates() == initial_updates, "stationary frame reuses native texture")
	var mirror := water.get_node("PlanarReflection") as SubViewport
	var reflected_camera := mirror.get_camera_3d()
	_check(reflected_camera.global_position.is_equal_approx(Vector3(0,-3.2,7))
		and is_equal_approx(reflected_camera.global_basis.determinant(),1.0), "camera reflection has proper handedness")
	_check(reflected_camera.get_world_3d() != camera.get_world_3d(), "mirror world cannot recursively draw source water")
	var point_on_plane := Vector3(-0.5,0,-1)
	var source_uv := camera.unproject_position(point_on_plane)/Vector2(view.size)
	var reflected_uv := reflected_camera.unproject_position(point_on_plane)/Vector2(mirror.size)
	_check(reflected_uv.distance_to(Vector2(source_uv.x,1.0-source_uv.y)) < 0.002, "native projection retains horizontal and flips vertical orientation")
	if graphical:
		report.markers = _markers(initial)
		_check(report.markers.green>50 and report.markers.red==0 and report.markers.blue>15, "dry prop and clipped crossing prop retained, wet receiver omitted")
		_check(_markers(composed).green>50, "native water preview includes reflected prop")
		# A raw mirror would reflect the bright submerged receiver through an
		# under-hill sightline. Insert that excluded receiver only as a positive control.
		var leak := MeshInstance3D.new()
		leak.mesh = receiver.mesh
		mirror.add_child(leak)
		leak.global_transform = receiver.global_transform
		mirror.render_target_update_mode = SubViewport.UPDATE_ONCE
		await _frames()
		var control := _capture(water.reflection_texture(),"under-hill-unclipped-control")
		report.leak_control = _markers(control)
		_check(report.leak_control.red>20, "under-hill receiver leak reproduced without dry exclusion")
		leak.free()
		for child: Node in mirror.get_children():
			if child is BezierTerrain3D:
				child.set_reflection_clip(Vector4.ZERO)
				await _frames()
				mirror.render_target_update_mode = SubViewport.UPDATE_ONCE
				await _frames()
				var unclipped := _capture(water.reflection_texture(),"terrain-unclipped-control")
				report.terrain_clip_pixels = _difference(initial,unclipped)
				_check(report.terrain_clip_pixels>300, "dry clipping removes submerged terrain pixels")
				child.set_reflection_clip(Vector4(0,1,0,0))
		water.reflection_scene_revision += 1
		await _frames()
		var clean := _capture(water.reflection_texture(),"terrain-clip-restored")
		report.clip_restore_error = _difference(initial,clean,0.03)
		_check(report.clip_restore_error==0 and _markers(clean).red==0,
			"restored clipping reproduces the dry frame within native shadow raster variation")
	camera.position.x += 1.2
	camera.look_at(Vector3(0,0,-1))
	await _frames()
	var moved := _capture(water.reflection_texture(),"moving-camera")
	_check(_updates()>initial_updates, "moving camera invalidates cached pass")
	if graphical:
		_check(_difference(moved,initial)>300, "moving mirror changes framebuffer")
	var revision := _updates()
	water.level = 0.35
	await _frames()
	_check(_updates()>revision and is_equal_approx(reflected_camera.global_position.y, -2.5), "mean plane change moves camera")
	var raised := _capture(water.reflection_texture(),"raised-plane")
	revision = _updates()
	prop.position.x -= 1.0
	await _frames()
	_check(_updates()>revision, "moving prop invalidates")
	var moved_prop := _capture(water.reflection_texture(),"moving-prop")
	if graphical:
		_check(_difference(raised,moved_prop)>100, "moving prop changes reflected pixels")
	revision = _updates()
	(prop.mesh.surface_get_material(0) as StandardMaterial3D).albedo_color = Color.YELLOW
	await _frames()
	_check(_updates()>revision, "prop material change invalidates")
	if graphical:
		_check(_difference(moved_prop,_capture(water.reflection_texture(),"prop-material"))>100, "prop material pixels change")
	var shader_material := ShaderMaterial.new()
	shader_material.shader = preload("res://test_prop.gdshader")
	shader_material.set_shader_parameter("marker", Color.YELLOW)
	prop.material_override = shader_material
	await _frames()
	revision = _updates()
	shader_material.set_shader_parameter("marker", Color.CYAN)
	await _frames()
	_check(_updates()>revision, "reflected shader parameter changes invalidate")
	revision = _updates()
	environment.background_color = Color(0.3,0.16,0.31)
	await _frames()
	_check(_updates()>revision, "environment change invalidates")
	revision = _updates()
	sun.rotation_degrees.x -= 12.0
	sun.light_energy = 0.65
	await _frames()
	_check(_updates()>revision, "moving light and energy invalidate")
	revision = _updates()
	var edits: Dictionary[String,PackedFloat64Array] = {}
	var controls := terrain.asset.patch_heights(3)
	controls[5] += 0.5
	edits[terrain.asset.patch_id(3)] = controls
	_check(terrain.apply_patch_edits(edits)==OK, "terrain edit applies")
	await _frames()
	_check(_updates()>revision, "terrain revision invalidates")
	revision = _updates()
	terrain.terrain_material.base.albedo = Color(0.5,0.3,0.1)
	terrain.refresh_surface_material()
	await _frames()
	_check(_updates()>revision, "terrain material revision invalidates")
	revision = _updates()
	water.reflection_distortion = 0.0
	await _frames()
	var undistorted := _capture(view.get_texture(),"undistorted")
	water.reflection_distortion = 3.0
	await _frames()
	if graphical:
		report.distortion_pixels = _difference(undistorted,_capture(view.get_texture(),"distorted"))
		_check(report.distortion_pixels>20, "wave slopes distort reflection in final compositing")
	water.wave_time += 0.4
	await _frames()
	_check(_updates()==revision, "optical distortion only reuses mean-plane texture")
	water.reflection_scene_revision += 1
	await _frames()
	_check(_updates()>revision, "explicit reflected scene revision invalidates")
	view.size = Vector2i(560,360)
	water.reflection_scale = 0.65
	await _frames()
	_check(water.reflection_stats().resolution == [364,234], "native reflection resizes")
	var resized := _capture(water.reflection_texture(),"resized")
	if graphical:
		_check(resized.get_size()==Vector2i(364,234), "resize changes actual texture")
	water.reflection_distance = 1.0
	await _frames()
	_check(water.reflection_texture()==null, "distance limit selects fallback")
	water.reflection_distance = 128.0
	await _frames()
	_check(water.reflection_texture()!=null, "reflected texture restores in range")
	var saved := camera.position
	camera.position.y = -1.0
	camera.look_at(Vector3.ZERO)
	await _frames()
	_check(water.reflection_texture()==null, "underside uses fallback")
	camera.position = saved
	camera.look_at(Vector3(0,0,-1))
	await _frames()
	if graphical:
		report.cached = await _benchmark(false,false)
		report.live = await _benchmark(true,false)
		report.moving = await _benchmark(false,true)
		_check(report.cached.refreshes==0 and report.live.refreshes>=20 and report.moving.refreshes>=20, "live and moving cameras refresh, stationary cache does not")
	var weak_mirror: WeakRef = weakref(mirror)
	water.reflection_enabled = false
	await _frames()
	_check(weak_mirror.get_ref()==null and water.reflection_texture()==null, "disabling releases mirror viewport")
	var fallback := _capture(view.get_texture(),"fallback")
	water.reflection_enabled = true
	await _frames()
	var restored := _capture(view.get_texture(),"restored")
	if graphical:
		report.fallback_difference = _difference(fallback,restored)
		_check(report.fallback_difference>300, "reflection has an observable effect in final water composition")
	revision = _updates()
	remove_child(view)
	add_child(view)
	await _frames()
	_check(_updates()>revision, "reattached viewport refreshes its mirror")
	weak_mirror = weakref(water.get_node("PlanarReflection"))
	view.free()
	await _frames()
	_check(weak_mirror.get_ref()==null, "viewport teardown releases active reflection")
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _fixture() -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(640,420)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var scene_environment := WorldEnvironment.new()
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.12,0.18,0.26)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color.WHITE
	environment.ambient_light_energy = 0.65
	scene_environment.environment = environment
	view.add_child(scene_environment)
	camera = Camera3D.new()
	view.add_child(camera)
	camera.position = Vector3(0,3.2,7)
	camera.look_at(Vector3(0,0,-1))
	camera.current = true
	terrain = BezierTerrain3D.new()
	terrain.adaptive_lod = true
	view.add_child(terrain)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					var px := x*2.0+i*2.0/3.0-4.0
					heights.append(px*0.4 - 0.1)
			patches.append({"origin":[x*2-4,z*2-4],"heights":heights})
	var imported := BezierTerrainImport.from_data({"format":"bezier-terrain-v1","worldSize":8,"patchSize":2,
		"origin":[-4,-4],"waterLevel":0,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch","patches":patches})
	_check(imported.ok() and terrain.install_terrain(imported.asset)==OK, "shore fixture imports")
	terrain.terrain_material = BezierTerrainMaterial.grass_and_sand()
	sun = DirectionalLight3D.new()
	view.add_child(sun)
	sun.rotation_degrees = Vector3(-55,-30,0)
	prop = _mesh(Vector3(-1.1,0.8,-2),Vector3(0.8,0.75,0.8),Color.GREEN)
	receiver = _mesh(Vector3(-2.2,-0.43,-1),Vector3(0.9,0.28,0.9),Color.RED)
	var crossing := _mesh(Vector3(0.6,0,-1),Vector3(0.65,1.6,0.6),Color.BLUE)
	var underwater_light := OmniLight3D.new()
	view.add_child(underwater_light)
	underwater_light.position = Vector3(-0.6,-0.4,-1)
	underwater_light.light_color = Color.RED
	underwater_light.light_energy = 5.0
	water = BezierWater3D.new()
	water.terrain = terrain
	water.extent = Rect2(-4,-4,8,8)
	water.grid = Vector2i(6,6)
	water.level = 0
	water.animated = false
	water.reflection_enabled = true
	water.reflection_meshes.assign([prop,receiver,crossing])
	water.reflection_lights.assign([sun,underwater_light])
	view.add_child(water)

func _mesh(position: Vector3, dimensions: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = dimensions
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	box.material = material
	node.mesh = box
	node.position = position
	view.add_child(node)
	return node

func _updates() -> int:
	return water.reflection_stats().get("updates",0)

func _check(ok: bool, description: String) -> void:
	if not ok:
		failures.append(description)
		push_error(description)

func _frames(count: int = 6) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(texture: Texture2D, name: String) -> Image:
	if not graphical:
		return null
	var image := texture.get_image()
	_check(image.save_png(output.path_join(name+".png"))==OK, name)
	return image

func _markers(image: Image) -> Dictionary:
	var counts := {"red":0,"green":0,"blue":0}
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x,y)
			counts.red += int(c.r>0.8 and c.g<0.15 and c.b<0.15)
			counts.green += int(c.g>0.8 and c.r<0.15 and c.b<0.15)
			counts.blue += int(c.b>0.8 and c.r<0.15 and c.g<0.15)
	return counts

func _difference(a: Image,b: Image,tolerance: float = 0.0) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			var first := a.get_pixel(x,y)
			var second := b.get_pixel(x,y)
			count += int(maxf(absf(first.r-second.r),maxf(absf(first.g-second.g),absf(first.b-second.b)))>tolerance)
	return count

func _benchmark(live: bool, moving: bool) -> Dictionary:
	water.reflection_cache = not live
	await _frames(12)
	var start_updates := _updates()
	var pose := camera.transform
	var frame_times: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var mirror_stats: Dictionary
	var start := Time.get_ticks_usec()
	var previous := start
	for i in 32:
		if moving:
			camera.position = pose.origin + Vector3(0.5*sin(i*0.2),0,0)
			camera.look_at(Vector3(0,0,-1))
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frame_times.append((now-previous)/1000.0)
		previous = now
		mirror_stats = water.reflection_stats()
		if live or moving:
			cpu.append(mirror_stats.viewport_cpu_ms)
			if mirror_stats.viewport_gpu_ms > 0:
				gpu.append(mirror_stats.viewport_gpu_ms)
	var result := {"refreshes":_updates()-start_updates,"frames":32,"fps":32000000.0/(previous-start),
		"frame_ms":_percentiles(frame_times),"mirror_cpu_ms":_percentiles(cpu),"mirror_gpu_ms":_percentiles(gpu),
		"cached_submissions":0 if not live and not moving and _updates()==start_updates else -1,
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),"mirror":mirror_stats}
	camera.transform = pose
	return result

func _percentiles(values: Array[float]) -> Variant:
	if values.is_empty():
		return null
	values.sort()
	return {"p50":values[values.size() >> 1],"p95":values[ceili(values.size()*0.95)-1]}
