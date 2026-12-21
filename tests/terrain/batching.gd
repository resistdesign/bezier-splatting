extends SceneTree

const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const LOD = preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const Groups = preload("res://addons/bezier_splatting/rendering/terrain_groups.gd")
const DepthProbe = preload("res://depth_probe.gd")
const SIZE := Vector2i(480, 320)
const COLOR := Color(0.34, 0.48, 0.27)

class BenchView:
	var target: SubViewport
	var camera: Camera3D
	var sun: DirectionalLight3D

var output: String
var failures: Array[String] = []
var report: Dictionary = {}
var supports_depth: bool
var peak_buffer_bytes: int
var peak_texture_bytes: int


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	var backend := RenderingServer.get_current_rendering_method()
	supports_depth = backend == "forward_plus"
	report.backend = backend
	report.adapter = RenderingServer.get_video_adapter_name()
	report.driver = RenderingServer.get_current_rendering_driver_name()
	report.api = RenderingServer.get_video_adapter_api_version()
	report.framebuffer = [SIZE.x, SIZE.y]
	report.rendering_device = RenderingServer.get_rendering_device() != null
	report.indirect_api = ClassDB.class_has_method("RenderingServer", "multimesh_get_command_buffer_rd_rid")
	var view := make_view(SIZE)
	var small := landscape(24,6,"ridges")
	var large := landscape(384,96,"lake")
	report.small = await compare_modes(view, small, 24, 6, "small")
	report.large = await compare_modes(view, large, 384, 96, "large")
	view.target.free()
	var alternate := make_view(Vector2i(400,300))
	alternate.sun.shadow_enabled = true
	report.shadow_mirror = await compare_shadow_mirror(alternate, small)
	alternate.target.free()
	report.peak_buffer_bytes = peak_buffer_bytes
	report.peak_texture_bytes = peak_texture_bytes
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	print(JSON.stringify({"backend":backend,"failures":failures}))
	quit(0 if failures.is_empty() else 1)


func landscape(size: int, grid: int, preset: String) -> Dictionary:
	var job := Job.new(Job.VERSION, {"preset":preset,"size":size,"grid":grid,"seed":312,
		"relief":1.5,"scale":1.0,"detail":0.55}, "terrain")
	job.advance(1000)
	return job.geometry()


func renderer(geometry: Dictionary, grouped: bool) -> LOD:
	var terrain := LOD.new()
	var dimensions := Vector2i(geometry.columns, geometry.rows)
	var origin := Vector2(geometry.origin[0], geometry.origin[1])
	check(terrain.configure(Grid.create(geometry),origin,geometry.patchSize,dimensions,COLOR,0.95,0),"configure")
	terrain.batch_submissions = grouped
	return terrain


func compare_modes(view: BenchView, geometry: Dictionary, units: int, grid: int, label: String) -> Dictionary:
	var results := {}
	var images: Array[Image] = []
	var moving_images: Array[Image] = []
	var depths: Array[PackedFloat32Array] = []
	var moving_depths: Array[PackedFloat32Array] = []
	var camera := view.camera
	for grouped: bool in [false,true]:
		var mode := "grouped" if grouped else "patches"
		var started := Time.get_ticks_usec()
		var terrain := renderer(geometry, grouped)
		terrain.adaptive = false
		terrain.cull = false
		terrain.maximum = 8 if units == 384 else 24
		aim(camera,Vector3(5,510,6) if units == 384 else Vector3(14,15,16),
			Vector3.ZERO)
		view.target.add_child(terrain)
		await frames(2)
		var cold_usec := Time.get_ticks_usec()-started
		var static_counts := terrain.counts()
		check(static_counts.get("grouped",not grouped)==grouped, label + " selected " + mode)
		check(static_counts.get("submitted_patches",0)==grid*grid, label + " submits all charts in overview")
		var static_time := await timing(view)
		check(terrain.counts().view_updates==static_counts.view_updates,"static view keeps its submission")
		images.append(await capture(view,label+"-static-"+mode))
		if supports_depth:
			depths.append(await depth_capture(camera))
		terrain.diagnostics(false,false)
		var interpolated := await timing(view)
		terrain.diagnostics(true,false)

		terrain.adaptive = true
		terrain.cull = true
		terrain.minimum = 4
		terrain.maximum = 24
		terrain.pixel_error = 0.46
		aim(camera,Vector3(31,19,37) if units == 384 else Vector3(13,10,11),Vector3.ZERO)
		await frames(8)
		var path := []
		for i in range(1,13):
			var x := i*2.0 if units == 384 else i*0.49
			var eye := Vector3(31+x,19,37) if units == 384 else Vector3(13+x,10,11)
			aim(camera,eye,Vector3(x,1,0))
			var start := Time.get_ticks_usec()
			await frames(1)
			var counts := terrain.counts()
			counts.post_draw_usec = Time.get_ticks_usec()-start
			counts.merge(frame_times(view))
			path.append(counts)
		moving_images.append(await capture(view,label+"-moving-"+mode))
		if supports_depth:
			moving_depths.append(await depth_capture(camera))
		results[mode] = {"cold_usec":cold_usec, "static":static_counts, "timing":static_time,
			"interpolated_normal_timing":interpolated, "path":path}
		if grouped and units == 384:
			results.edit = await verify_edit(view,terrain,geometry)
		terrain.free()
		await frames(4)
	results.static_image = compare_image(images[0],images[1])
	results.moving_image = compare_image(moving_images[0],moving_images[1])
	check(results.static_image.mean<0.15 and results.moving_image.mean<0.15,label + " framebuffer parity")
	if supports_depth:
		results.static_depth = compare_depth(depths[0],depths[1],camera)
		results.moving_depth = compare_depth(moving_depths[0],moving_depths[1],camera)
		check(results.static_depth.get("mean",INF)<0.015 and results.static_depth.get("mismatch",SIZE.x*SIZE.y)<32,
			label + " native depth parity")
		check(results.moving_depth.get("mean",INF)<0.015 and results.moving_depth.get("mismatch",SIZE.x*SIZE.y)<32,
			label + " moving native depth parity")
	check(results.grouped.static.cells==results.patches.static.cells,label + " matched static carrier cells")
	check(results.grouped.timing.draws < results.patches.timing.draws,label + " fewer native visible draws")
	for i in results.patches.path.size():
		check(results.grouped.path[i].cells==results.patches.path[i].cells,label + " matched moving carrier cells")
	return results


func verify_edit(view: BenchView, terrain: LOD, geometry: Dictionary) -> Dictionary:
	terrain.adaptive = false
	terrain.maximum = 12
	var a := await capture(view,"large-before-edit")
	var root_id := terrain.get_instance_id()
	var index := 48*96+54
	var atlas: Texture2D
	for entry: Groups.Group in terrain._grouped.groups.values():
		for i in range(0,entry.payload.size(),5):
			if entry.payload[i]==index:
				atlas = entry.instance.material_override.get_shader_parameter("chart_coefficients")
	var edited := geometry.duplicate(true)
	# Move an interior control to retain geometric and adjacency continuity.
	edited.patches[index].heights[5] += 4.5
	var origin := Vector2(edited.origin[0], edited.origin[1])
	var dimensions := Vector2i(edited.columns, edited.rows)
	check(terrain.replace_grid(Grid.create(edited),origin,edited.patchSize,dimensions,COLOR,0.95,0),"same-layout coefficient replacement")
	await frames(3)
	var counts := terrain.counts()
	var b := await capture(view,"large-after-edit")
	var comparison := compare_image(a,b)
	check(terrain.get_instance_id()==root_id and is_instance_valid(atlas),"edit retains terrain and atlas ownership")
	check(counts.coefficient_upload_bytes==Groups.COEFFICIENT_BYTES,"one chunk coefficient upload")
	check(counts.instance_upload_bytes==0,"coefficient edit keeps all instance buffers")
	check(comparison.changed>0,"dirty coefficient reaches native framebuffer")
	var before: int = counts.view_updates
	terrain.update_view(view.camera,Vector2(view.target.size))
	var unchanged := terrain.counts()
	check(unchanged.view_updates==before+1 and unchanged.coefficient_upload_bytes==0
		and unchanged.instance_upload_bytes==0 and unchanged.repacked_batches==0,"unchanged regroup has no uploads")
	return {"counts":counts,"image":comparison,"no_op":unchanged}


func compare_shadow_mirror(view: BenchView, geometry: Dictionary) -> Dictionary:
	var results := {}
	var images: Array[Image] = []
	var depths: Array[PackedFloat32Array] = []
	for grouped: bool in [false,true]:
		var terrain := renderer(geometry,grouped)
		terrain.shadow_casters = true
		terrain.maximum = 24
		terrain.position = Vector3(1,0.3,-2)
		terrain.scale = Vector3(-0.9,1.15,1.05)
		view.target.add_child(terrain)
		aim(view.camera,Vector3(-5,8,11),Vector3(-4,0,-1))
		view.camera.fov = 38
		var mode := "grouped" if grouped else "patches"
		images.append(await capture(view,"mirror-shadow-"+mode))
		var amounts := terrain.counts()
		var times := await timing(view)
		check(amounts.shadow_only_patches>0,"mirror keeps off-camera casters")
		if supports_depth:
			check(times.shadow_draws>0,"native directional shadow draws")
			depths.append(await depth_capture(view.camera))
		results[mode] = {"counts":amounts,"timing":times}
		terrain.free()
		await frames(4)
	results.image = compare_image(images[0],images[1])
	check(results.image.mean<0.25,"mirrored transformed shadow view parity")
	if supports_depth:
		results.depth = compare_depth(depths[0],depths[1],view.camera, view.target.size)
		check(results.depth.get("mean",INF)<0.015 and results.depth.get("mismatch",SIZE.x*SIZE.y)<32,
			"mirrored transformed depth parity")
	return results


func make_view(size: Vector2i) -> BenchView:
	var result := BenchView.new()
	result.target = SubViewport.new()
	result.target.size = size
	result.target.own_world_3d = true
	result.target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(result.target)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.10,0.14,0.20)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.85,0.92,1.0)
	env.environment.ambient_light_energy = 0.45
	result.target.add_child(env)
	result.sun = DirectionalLight3D.new()
	result.sun.rotation_degrees = Vector3(-43,-32,0)
	result.sun.shadow_enabled = false
	result.sun.shadow_bias = 0.14
	result.sun.shadow_normal_bias = 1.5
	result.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	result.target.add_child(result.sun)
	result.camera = Camera3D.new()
	result.camera.fov = 62
	result.camera.near = 0.2
	result.camera.far = 1000
	result.target.add_child(result.camera)
	result.camera.make_current()
	RenderingServer.viewport_set_measure_render_time(result.target.get_viewport_rid(),true)
	return result


func aim(camera: Camera3D, position: Vector3, target: Vector3) -> void:
	camera.position = position
	camera.look_at(target)


func frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func capture(view: BenchView, name: String) -> Image:
	await frames(3)
	var image := view.target.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	check(image.save_png(output.path_join(name+".png"))==OK,"save native frame")
	return image


func frame_times(view: BenchView) -> Dictionary:
	var rid := view.target.get_viewport_rid()
	var buffers := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	var textures := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	peak_buffer_bytes = maxi(peak_buffer_bytes,buffers)
	peak_texture_bytes = maxi(peak_texture_bytes,textures)
	return {"viewport_cpu_ms":RenderingServer.viewport_get_measured_render_time_cpu(rid),
		"viewport_gpu_ms":RenderingServer.viewport_get_measured_render_time_gpu(rid),"buffers":buffers,"textures":textures,
		"draws":view.target.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"shadow_draws":view.target.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}


func timing(view: BenchView) -> Dictionary:
	await frames(10)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var start := Time.get_ticks_usec()
	for i in 12:
		await frames(1)
		var result := frame_times(view)
		cpu.append(result.viewport_cpu_ms)
		gpu.append(result.viewport_gpu_ms)
	var elapsed := Time.get_ticks_usec()-start
	cpu.sort()
	gpu.sort()
	var counts := frame_times(view)
	counts.merge({"viewport_cpu_median_ms":(cpu[5]+cpu[6])/2.0,"viewport_gpu_median_ms":(gpu[5]+gpu[6])/2.0,
		"viewport_cpu_p90_ms":cpu[10],"viewport_gpu_p90_ms":gpu[10],"post_draw_hz":12000000.0/elapsed})
	return counts


func compare_image(a: Image,b: Image) -> Dictionary:
	var left := a.get_data()
	var right := b.get_data()
	var total := 0
	var changed := 0
	for i in range(0,left.size(),3):
		var error := absi(int(left[i])-int(right[i]))+absi(int(left[i+1])-int(right[i+1]))+absi(int(left[i+2])-int(right[i+2]))
		total += error
		changed += int(error>9)
	return {"mean":float(total)/left.size(),"changed":changed}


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


func compare_depth(a: PackedFloat32Array,b: PackedFloat32Array,camera: Camera3D,size: Vector2i = SIZE) -> Dictionary:
	check(a.size()==size.x*size.y and a.size()==b.size(),"read native opaque depth")
	if a.size()!=size.x*size.y or a.size()!=b.size():
		return {}
	var shared := 0
	var mismatch := 0
	var total := 0.0
	var maximum := 0.0
	for i in a.size():
		if a[i]>0 and b[i]>0:
			var delta := absf(camera.near*camera.far/(camera.near+a[i]*(camera.far-camera.near))
				-camera.near*camera.far/(camera.near+b[i]*(camera.far-camera.near)))
			total += delta
			maximum = maxf(maximum,delta)
			shared += 1
		elif (a[i]>0)!=(b[i]>0):
			mismatch += 1
	check(shared>10000,"sufficient shared native depth pixels")
	return {"mean":total/maxi(shared,1),"max":maximum,"shared":shared,"mismatch":mismatch}


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
