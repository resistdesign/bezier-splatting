extends Node

const Scene = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Preview = preload("res://addons/bezier_splatting/preview/terrain.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
const ShoreDepth = preload("res://shore_depth.gdshader")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
var generated: bool
var report: Dictionary = {}
var folder: String
var fixtures: String
var view: SubViewport
var scene: Preview
var water: BezierWater3D
var light: BezierProjectedLight3D
var camera: Camera3D
var sun: DirectionalLight3D
var failures: Array[String] = []

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	fixtures = args[0]
	folder = args[1]
	generated = args.size()>2 and args[2]=="generated"
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes.json"))
	report = {"adapter":RenderingServer.get_video_adapter_name(),"backend":RenderingServer.get_current_rendering_method(),"scenes":{}}
	if generated:
		report["geometry"] = "world-explorer version 1"
	for settings: Dictionary in manifest.scenes:
		if settings.name == "steep-seams":
			continue
		if settings.name == "large-world" and report.backend!="gl_compatibility":
			continue
		await _fixture(settings)
		var cache: Array = []
		if args.has("v9-port") or args.has("v9-order"):
			cache = await _reference_shadow_cache(settings.name)
		await _sample_scene(settings)
		if not cache.is_empty():
			report.scenes[settings.name]["reference_shadow_cache"] = cache
		view.free()
		await _frames(2)
	report.failures = failures
	var file := FileAccess.open(folder.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failures.is_empty() else 1)

func _reference_shadow_cache(workload: String) -> Array:
	var before: int = light.projection_stats().get("shadow_updates", 0)
	var phase := water.wave_time
	var orientation := sun.transform
	water.wave_time += 0.15
	await _frames()
	var after_wave: int = light.projection_stats().get("shadow_updates", 0)
	sun.rotate_y(0.17)
	await _frames()
	var after_sun: int = light.projection_stats().get("shadow_updates", 0)
	if before < 1 or after_wave != before or after_sun != before + 1:
		failures.append(workload + " cached light-space pass did not follow its invalidation contract")
	water.wave_time = phase
	sun.transform = orientation
	await _frames()
	return [before, after_wave, after_sun]

func _fixture(settings: Dictionary) -> void:
	view = SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(480,320)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	scene = Scene.instantiate() as Preview
	view.add_child(scene)
	water = scene.get_node("Water") as BezierWater3D
	light = scene.get_node("ProjectedLight") as BezierProjectedLight3D
	camera = scene.get_node("Camera") as Camera3D
	sun = scene.get_node("Sun") as DirectionalLight3D
	var asset := BezierTerrainImport.read_file(fixtures.path_join(settings.name+".json"))
	assert(asset.ok(),asset.diagnostic())
	if generated:
		var codec := Codec.new()
		var source := codec.read_file(fixtures.path_join(settings.name+".json"))
		var document := codec.from_legacy(source.data)
		assert(document.ok(),document.message)
		var job := Job.new(Job.VERSION,settings.terrain,document.data.scene.objects[0].geometry.materialId)
		assert(job.advance(200)==Job.Status.COMPLETE,job.error_message())
		document.data.scene.objects[0].geometry = job.geometry()
		asset = BezierTerrainImport.from_data(document.data)
		assert(asset.ok(),asset.diagnostic())
	assert(scene.terrain.install_terrain(asset.asset)==OK)
	var radius: float = settings.terrain.size*0.5
	water.extent = Rect2(-radius,-radius,2*radius,2*radius)
	var side := mini(64,ceili(radius/2.0))
	water.grid = Vector2i(side,side)
	water.animated = false
	water.wave_time = settings.waveSeconds
	water.level = 0.15
	water.refraction_amount = 0.2
	water.reflection_scale = 0.7
	light.rays_per_axis = 192
	light.map_resolution = 384
	light.receiver_resolution = 256
	light.strength = 0.85
	light.coverage_radius = minf(radius,maxf(12.0,settings.camera.distance*0.72))
	(scene.get_node("Prop") as Node3D).hide()
	var p: Array = settings.camera.pivot
	var pivot := Vector3(p[0],p[1],p[2])
	var az: float = settings.camera.azimuth
	var el: float = settings.camera.elevation
	var distance: float = settings.camera.distance
	Reference.camera_pose(camera,pivot,az,el,distance,radius)
	var world := scene.get_node("WorldEnvironment") as WorldEnvironment
	Reference.configure(scene.terrain,water,light,camera,world.environment,distance,settings.waveSeconds)
	var ordered := OS.get_cmdline_user_args().has("v9-order")
	var port := OS.get_cmdline_user_args().has("v9-port") or ordered
	if OS.get_cmdline_user_args().has("gpu-water") or port:
		water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
	if port:
		scene.terrain.reference_port = true
		scene.terrain.reference_order_gpu = ordered
		scene.terrain.exact_normals = false
		water.reference_port = true
	await _frames()
	if OS.get_cmdline_user_args().has("gpu-water") or port:
		var gpu: Dictionary = water.rendering_counts().get("gpu_resolve", {})
		if gpu.get("status") != "active":
			failures.append(settings.name + " experimental GPU resolve unavailable")
	if port and light.projection_stats().get("reference_port_status") != "active":
		failures.append(settings.name + " v9 light unavailable: " + str(light.projection_stats()))
	if ordered:
		await _frames()
		var submitted: Dictionary = scene.terrain.rendering_counts().get("ordered_gpu", {})
		if submitted.get("status") != "active":
			failures.append(settings.name + " ordered terrain unavailable: " + str(submitted))

func _sample_scene(settings: Dictionary) -> void:
	var name: String = settings.name
	var metrics := {"camera":str(camera.transform),"phase":water.wave_time,"render":BezierQualityProfile.diagnostics(scene.terrain,water,light)}
	_capture(name+"-lit")
	var lit := _image()
	light.concentration = false
	await _frames()
	metrics.gain = _difference(lit,_image())
	_capture(name+"-no-gain")
	light.concentration = true
	light.depletion = false
	await _frames()
	metrics.loss = _difference(lit,_image())
	_capture(name+"-no-loss")
	light.depletion = true
	water.wave_time += 0.65
	await _frames()
	_capture(name+"-lit-next")
	metrics.animation = _difference(lit,_image())
	if settings.terrain.size==24:
		if metrics.gain.changed<20 or metrics.loss.changed<20 or metrics.animation.changed<40:
			failures.append(name+" did not show independent caustic gain, depletion and motion through water")
	water.wave_time = settings.waveSeconds
	water.hide()
	light.inspect_ground = true
	await _frames()
	_capture(name+"-bed")
	var pose := camera.transform
	var radius: float = settings.terrain.size*0.5
	var target := Vector3(0.0,water.level,0.0)
	if radius>20.0:
		target = Vector3(46,water.level,-32)
		camera.look_at_from_position(target+Vector3(2.0,0.45,2.5),target)
	else:
		target = Reference.shore_pivot(name=="seeded-lake")
		Reference.camera_pose(camera,target,-0.8,0.05,3.2,12.0)
	water.show()
	light.inspect_ground = false
	await _frames()
	_capture(name+"-close")
	metrics.shore = _shore(target)
	if radius<=12.0:
		metrics.depth = await _depth_probe(name,target)
	water.wave_time += 0.65
	await _frames()
	_capture(name+"-close-next")
	metrics.shore_next = _shore(target)
	water.wave_time = settings.waveSeconds
	water.flat = true
	await _frames()
	_capture(name+"-flat")
	water.flat = false
	water.tint_enabled = false
	water.refraction_amount = 0.0
	water.reflection_enabled = false
	await _frames()
	_capture(name+"-no-optics")
	water.tint_enabled = true
	water.refraction_amount = 0.2
	water.reflection_enabled = true
	water.geometry_only = true
	await _frames()
	_capture(name+"-geometry")
	water.geometry_only = false
	camera.transform = pose
	metrics.near_path = await _path(name,pose,target)
	if radius<=12.0:
		await _matched_track(name,settings)
	metrics.coverage = await _coverage(target,radius>12.0)
	for comparison: Dictionary in metrics.coverage:
		for error: Dictionary in [comparison.error,comparison.water_error]:
			if error.changed>8 or error.mean_rgb>0.1:
				failures.append(name+" differs from its uncull fixed-density coverage reference")
	report.scenes[name] = metrics

func _depth_probe(name: String, target: Vector3) -> Dictionary:
	var probe := _probe(false)
	await _frames(4)
	var normal := _image()
	_capture(name+"-depth-wet-mask")
	water.hide()
	light.inspect_ground = true
	await _frames(4)
	var hidden := _image()
	var change := _difference(normal,hidden)
	var samples: Array[Dictionary] = []
	for offset in [-0.12,-0.06,0.0,0.06,0.12]:
		var hit := scene.terrain.sample_geometry(target.x+offset,target.z)
		var pixel := Vector2i(camera.unproject_position(hit.position)).clamp(Vector2i.ZERO,normal.get_size()-Vector2i.ONE)
		var value := normal.get_pixelv(pixel)
		var expected := water.sample(Vector2(hit.position.x,hit.position.z)).height>hit.position.y
		var wet := value.g>0.5
		var dry := value.r>0.5
		samples.append({"offset":offset,"pixel":[pixel.x,pixel.y],"wet":wet,"dry":dry,"expected_wet":expected})
		if wet!=expected or dry==wet:
			failures.append(name+" shoreline depth classification disagrees with the signed wave height")
	probe.free()
	water.show()
	light.inspect_ground = false
	await _frames(3)
	if change.changed>8:
		failures.append(name+" opaque depth changed when hiding optical water")
	return {"samples":samples,"water_visibility_delta":change}

func _probe(coverage_only: bool) -> MeshInstance3D:
	var probe := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2,2)
	probe.mesh = quad
	probe.custom_aabb = AABB(Vector3(-100,-100,-100),Vector3(200,200,200))
	probe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = ShoreDepth
	material.render_priority = 100
	water.bind_wave_state(material)
	material.set_shader_parameter("coverage_only",coverage_only)
	probe.material_override = material
	view.add_child(probe)
	return probe

func _matched_track(name: String, settings: Dictionary) -> void:
	var source: Dictionary = settings.camera
	var pivot := Vector3(source.pivot[0],source.pivot[1],source.pivot[2])
	var end := Reference.shore_pivot(name=="seeded-lake")
	for i in 12:
		var t := float(i)/11.0
		Reference.camera_pose(camera,pivot.lerp(end,t),lerpf(source.azimuth,-0.8,t),
			lerpf(source.elevation,0.05,t),lerpf(source.distance,1.65,t),12.0)
		water.wave_time = settings.waveSeconds+t*0.65
		await _frames(2)
		_capture(name+"-track-%02d"%i)

func _shore(target: Vector3) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for offset in [-0.12,-0.06,0.0,0.06,0.12]:
		var at := Vector2(target.x+offset,target.z)
		var hit := scene.terrain.sample_geometry(at.x,at.y)
		var surface := water.sample(at)
		if hit == null or surface == null:
			continue
		var water_point := Vector3(at.x,surface.height,at.y)
		result.append({"xz":[at.x,at.y],"ground":hit.position.y,"water":surface.height,
			"signed_height":surface.height-hit.position.y,"slope":[surface.slope.x,surface.slope.y],
			"view_depth_delta":(camera.to_local(water_point)-camera.to_local(hit.position)).z})
	return result

func _path(name: String, pose: Transform3D, target: Vector3) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for i in 16:
		var fraction := float(i)/15.0
		var close := target+Vector3(0.6,0.2,0.8)
		camera.look_at_from_position(pose.origin.lerp(close,fraction),target)
		await _frames(2)
		result.append({"frame":i,"position":str(camera.position),"terrain":scene.terrain.rendering_counts(),
			"water":water.rendering_counts()})
		if i in [0,8,15]:
			_capture(name+"-path-%02d"%i)
	return result

func _frames(count: int = 8) -> void:
	for i in count:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func _capture(name: String) -> void:
	assert(_image().save_png(folder.path_join(name+".png"))==OK)

func _image() -> Image:
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	return image

func _difference(first: Image, second: Image) -> Dictionary:
	var a := first.get_data()
	var b := second.get_data()
	var total: int = 0
	var changed: int = 0
	for i in range(0,a.size(),3):
		var delta := absi(a[i]-b[i])+absi(a[i+1]-b[i+1])+absi(a[i+2]-b[i+2])
		total += delta
		changed += int(delta>24)
	return {"mean_rgb":float(total)/a.size(),"changed":changed}

func _coverage(target: Vector3, large: bool) -> Array[Dictionary]:
	var terrain := scene.terrain
	if large:
		# Keep the entire 9,216-patch reference below the cell budget.
		terrain.density = 8
		water.maximum_density = 8
	terrain.projected_lod = false
	terrain.cast_shadows = false
	terrain.render_layers = 2
	light.enabled = false
	sun.shadow_enabled = false
	water.adaptive = false
	water.reflection_enabled = false
	water.geometry_only = true
	var probe := _probe(true)
	probe.layers = 3
	var result: Array[Dictionary] = []
	for mode in [Camera3D.PROJECTION_PERSPECTIVE,Camera3D.PROJECTION_ORTHOGONAL]:
		camera.projection = mode
		camera.size = 6.0
		for position in [Vector3(0.6,0.2,0.8),Vector3(0.0,0.12,2.0),Vector3(3.0,0.65,5.0)]:
			camera.look_at_from_position(target+position,target)
			terrain.view_culling = true
			water.view_culling = true
			camera.cull_mask = 2
			await _frames(3)
			var culled_terrain := _image()
			camera.cull_mask = 1
			await _frames(3)
			var culled_water := _image()
			terrain.view_culling = false
			water.view_culling = false
			await _frames(3)
			var water_delta := _difference(culled_water,_image())
			camera.cull_mask = 2
			await _frames(3)
			var terrain_delta := _difference(culled_terrain,_image())
			result.append({"projection":mode,"offset":str(position),"error":terrain_delta,"water_error":water_delta,
				"uncull_terrain_patches":terrain.rendering_counts().submitted_patches})
			if large and result.back().uncull_terrain_patches!=terrain.asset.patch_count():
				failures.append("large-world reference omitted authored patches")
	probe.free()
	return result
