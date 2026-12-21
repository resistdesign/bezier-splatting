extends SceneTree

const Batch = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const LOD = preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const DepthProbe = preload("res://depth_probe.gd")
const FRAME := Vector2i(480, 320)
const ORIGIN := Vector2(-12, -12)
const DIMENSIONS := Vector2i(6, 6)
const GROUND := Color(0.38, 0.50, 0.29)
const MODES: Array[String] = ["joined", "guard", "narrow"]

var grid: Grid
var output: String
var failures: Array[String] = []
var report: Dictionary = {}


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	var job := Job.new(Job.VERSION, {"preset":"ridges", "seed":312, "relief":2.0,
		"scale":0.55, "detail":1.0, "size":24, "grid":6}, "grass")
	job.advance(1000)
	grid = Grid.create(job.geometry())
	report.seams = grid.seam_errors()
	check(report.seams.c0 < 0.000001, "fixture has continuous edges")
	var main := make_view(FRAME)
	var camera := main.get_camera_3d()
	var transition := make_terrain(32, true)
	report.cases = {}
	for pose: Array in [
		["close", Vector3(6, 5, 8), Vector3(0, 0, 0), 16, false],
		["far", Vector3(28, 22, 34), Vector3.ZERO, 8, false],
		["grazing", Vector3(15, 2.3, 11), Vector3(-5, 1.6, -4), 16, false],
		["transition", Vector3(12, 6, 16), Vector3(-3, 0, -3), 32, true],
		["transition-next", Vector3(9, 5, 13), Vector3(-5, 0, -6), 32, true],
	]:
		camera.position = pose[1]
		camera.look_at(pose[2])
		var terrain := transition if pose[4] else make_terrain(pose[3], false)
		report.cases[pose[0]] = await compare_view(main, pose[0], terrain)
		if not pose[4]:
			terrain.free()
	transition.free()

	# Reflect the final camera across the vertical plane x=0. This render target
	# has its own world, render size and active camera.
	var reflected := make_view(Vector2i(400, 300))
	var mirror := reflected.get_camera_3d()
	mirror.position = camera.position.bounce(Vector3.RIGHT)
	var target := Vector3(-5, 0, -6)
	target.x = -target.x
	mirror.look_at(target)
	report.reflection = await compare_view(reflected, "mirror", make_terrain(32, true))
	reflected.free()

	report.shadow = await compare_shadow(main)
	report.adapter = RenderingServer.get_video_adapter_name()
	report.api = RenderingServer.get_video_adapter_api_version()
	report.buffer_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	report.texture_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "	"))
	file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)


func make_view(size: Vector2i) -> SubViewport:
	var view := SubViewport.new()
	view.size = size
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.09, 0.14, 0.20)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.35
	view.add_child(environment)
	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.rotation_degrees = Vector3(-46, 31, 0)
	view.add_child(light)
	var camera := Camera3D.new()
	camera.near = 0.2
	camera.far = 180.0
	camera.fov = 55
	view.add_child(camera)
	camera.make_current()
	RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	return view


func dense(view: SubViewport, resolution: int = 128) -> Batch:
	var reference := Batch.new()
	check(reference.configure(grid, ORIGIN, 4, DIMENSIONS, resolution, GROUND, 0.95, 0, true), "dense analytic reference")
	view.add_child(reference)
	return reference


func make_terrain(cap: int, adaptive: bool) -> LOD:
	var terrain := LOD.new()
	terrain.minimum = 8 if adaptive else cap
	terrain.maximum = cap
	terrain.pixel_error = 2.4
	terrain.adaptive = adaptive
	check(terrain.configure(grid, ORIGIN, 4, DIMENSIONS, GROUND, 0.95, 0), "test terrain")
	return terrain


func compare_view(view: SubViewport, label: String, terrain: LOD) -> Dictionary:
	if not terrain.is_inside_tree():
		view.add_child(terrain)
	terrain.hide()
	var reference := dense(view)
	await frames(4)
	await capture(view, label + "-reference")
	var reference_timing := await timing(view)
	reference_timing.merge(reference.counts())
	var target := await depth_capture(view.get_camera_3d())
	reference.free()
	if label == "grazing":
		var lower_reference := dense(view, 64)
		await frames(3)
		var lower_depth := await depth_capture(view.get_camera_3d())
		report.reference_convergence = compare_depth(lower_depth, target, view.get_camera_3d(), view.size)
		lower_reference.free()
	terrain.show()
	await frames(4)
	var counts := terrain.counts()
	if terrain.adaptive:
		check(counts.get("mixed_density_edges", 0)>0, label + " mixed-density edges")
	if label == "transition-next":
		check(counts.get("resized_batches", 0)>0, "moving camera changes existing density")
	var results := {"counts":counts, "framebuffer":[view.size.x,view.size.y], "reference":reference_timing}
	for mode in MODES.size():
		terrain.surface_options(mode, 0)
		await frames(3)
		await capture(view, label + "-" + MODES[mode])
		var sample_timing := await timing(view)
		var sample := await depth_capture(view.get_camera_3d())
		results[MODES[mode]] = {"timing":sample_timing,
			"depth":compare_depth(sample, target, view.get_camera_3d(), view.size)}
	if label == "transition":
		results.uncoordinated = await compare_uncoordinated(view, terrain, target)
	if label == "grazing":
		terrain.surface_options(1, 1)
		await capture(view, "footprint-overlap")
		terrain.surface_options(0, 2)
		await capture(view, "surface-error")
		terrain.surface_options(0, 0)
		terrain.diagnostics(true, true)
		await capture(view, "cell-boundaries")
	if label == "transition":
		terrain.surface_options(0, 3)
		await capture(view, "patch-edges")
	var joined: Dictionary = results.joined.depth
	check(joined.get("interior_missing", FRAME.x*FRAME.y)<=2, label + " joined interior coverage")
	check(joined.get("missing", FRAME.x*FRAME.y)+joined.get("extra", FRAME.x*FRAME.y)<view.size.x*view.size.y*0.003,
		label + " joined silhouette agreement")
	check(joined.get("mean", INF)<results.guard.depth.get("mean", 0.0), label + " joined improves mean depth error")
	return results


func compare_uncoordinated(view: SubViewport, terrain: LOD, target: PackedFloat32Array) -> Dictionary:
	terrain.surface_options(0, 0)
	var original: Dictionary[ShaderMaterial, Vector4i] = {}
	for batch: MultiMeshInstance3D in terrain.get_children():
		var material := batch.material_override as ShaderMaterial
		var edge: Variant = material.get_shader_parameter("edge_density")
		if edge is Vector4i and edge != Vector4i.ZERO:
			original[material] = edge
			material.set_shader_parameter("edge_density", Vector4i.ZERO)
	await capture(view, "transition-uncoordinated")
	var sample := await depth_capture(view.get_camera_3d())
	for material: ShaderMaterial in original:
		material.set_shader_parameter("edge_density", original[material])
	return compare_depth(sample, target, view.get_camera_3d(), view.size)


func compare_shadow(view: SubViewport) -> Dictionary:
	var camera := view.get_camera_3d()
	camera.position = Vector3(16, 25, 24)
	camera.look_at(Vector3(-1, -3, 3))
	var light := view.get_node("Sun") as DirectionalLight3D
	light.shadow_enabled = true
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	light.directional_shadow_max_distance = 70
	var plane := PlaneMesh.new()
	plane.size = Vector2(75, 75)
	var receiver := MeshInstance3D.new()
	receiver.mesh = plane
	receiver.position.y = grid.bounds()[1] - 0.8
	receiver.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.add_child(receiver)
	var unshadowed := await capture(view, "shadow-clear")
	var reference := dense(view)
	for batch: GeometryInstance3D in reference.get_children():
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	var target := await capture(view, "shadow-reference")
	reference.free()
	var terrain := LOD.new()
	terrain.minimum = 12
	terrain.maximum = 24
	terrain.pixel_error = 2.4
	terrain.shadow_casters = true
	check(terrain.configure(grid, ORIGIN, 4, DIMENSIONS, GROUND, 0.95, 0), "shadow terrain")
	view.add_child(terrain)
	await frames(3)
	for batch: GeometryInstance3D in terrain.get_children():
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	var results := {"counts":terrain.counts()}
	check(terrain.counts().get("mixed_density_edges", 0)>0, "shadow view uses mixed-density terrain")
	for mode in MODES.size():
		terrain.surface_options(mode, 0)
		var image := await capture(view, "shadow-" + MODES[mode])
		var draws := view.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		check(draws>0, "terrain light pass submits native draws")
		results[MODES[mode]] = {"draws":draws, "pixels":compare_shadow_pixels(image, target, unshadowed),
			"timing":await timing(view)}
	var joined: Dictionary = results.joined.pixels
	check(joined.missing + joined.extra < joined.reference * 0.01, "joined shadow agrees with dense caster")
	terrain.free()
	return results


func compare_shadow_pixels(sample: Image, reference: Image, clear: Image) -> Dictionary:
	var a := sample.get_data()
	var b := reference.get_data()
	var c := clear.get_data()
	var covered := 0
	var missing := 0
	var extra := 0
	for i in range(0, a.size(), 3):
		var actual := int(c[i]) - int(a[i]) > 30
		var expected := int(c[i]) - int(b[i]) > 30
		covered += int(expected)
		missing += int(expected and not actual)
		extra += int(actual and not expected)
	check(covered>1000, "dense terrain casts a measurable shadow")
	return {"reference":covered, "missing":missing, "extra":extra}


func capture(view: SubViewport, name: String) -> Image:
	await frames(3)
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	image.save_png(output.path_join(name + ".png"))
	return image


func frames(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func timing(view: SubViewport) -> Dictionary:
	var rid := view.get_viewport_rid()
	await frames(8)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var start := Time.get_ticks_usec()
	for i in 12:
		await frames(1)
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	var elapsed := Time.get_ticks_usec() - start
	cpu.sort()
	gpu.sort()
	return {"cpu_ms":(cpu[5]+cpu[6])*0.5, "gpu_ms":(gpu[5]+gpu[6])*0.5, "cpu_p90_ms":cpu[10],
		"gpu_p90_ms":gpu[10], "post_draw_hz":12000000.0/elapsed,
		"draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}


func depth_capture(camera: Camera3D) -> PackedFloat32Array:
	var probe := DepthProbe.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [probe]
	camera.compositor = compositor
	for i in 60:
		await frames(1)
		if not probe.result.is_empty():
			break
	camera.compositor = null
	probe.release()
	await frames(2)
	return probe.result


func compare_depth(sample: PackedFloat32Array, reference: PackedFloat32Array,
		camera: Camera3D, size: Vector2i) -> Dictionary:
	check(sample.size()==size.x*size.y and sample.size()==reference.size(), "native opaque depth readback")
	if sample.size()!=size.x*size.y or sample.size()!=reference.size():
		return {}
	var errors: PackedFloat64Array = []
	var missing := 0
	var interior_missing := 0
	var extra := 0
	var sum := 0.0
	var outliers := 0
	for y in size.y:
		for x in size.x:
			var i := y*size.x+x
			if reference[i]>0.0 and sample[i]>0.0:
				var a := view_depth(camera, sample[i])
				var b := view_depth(camera, reference[i])
				var error := absf(a-b)
				errors.append(error)
				sum += error
				outliers += int(error > 1.0)
			elif reference[i]>0.0:
				missing += 1
				if x>0 and x<size.x-1 and y>0 and y<size.y-1:
					interior_missing += int(reference[i-1]>0 and reference[i+1]>0
						and reference[i-size.x]>0 and reference[i+size.x]>0)
			elif sample[i]>0.0:
				extra += 1
	errors.sort()
	var shared := errors.size()
	check(shared>1000, "shared visible terrain")
	return {"shared":shared, "missing":missing, "interior_missing":interior_missing, "extra":extra,
		"mean":sum/maxi(shared,1), "p95":errors[int(shared*0.95)] if shared>0 else 0.0,
		"max":errors[-1] if shared>0 else 0.0, "over_one_unit":outliers}


func view_depth(camera: Camera3D, reverse_z: float) -> float:
	return camera.near*camera.far/(camera.near+reverse_z*(camera.far-camera.near))


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
