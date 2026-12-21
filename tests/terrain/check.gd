extends SceneTree

const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Terrain = preload("res://addons/bezier_splatting/runtime/terrain_node.gd")
const DepthProbe = preload("res://depth_probe.gd")
const Vectors = preload("res://vectors.gd")
const Batch = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")

var viewport: SubViewport
var terrain: Terrain
var camera: Camera3D
var output: String
var failures: Array[String] = []
var report: Dictionary = {}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)

func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	var imported := Import.read_file("res://original-basin.json")
	if not imported.ok():
		push_error(imported.diagnostic())
		quit(1)
		return
	viewport = SubViewport.new()
	viewport.size = Vector2i(480,320)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display := TextureRect.new()
	display.texture = viewport.get_texture()
	display.size = Vector2(480,320)
	root.add_child(display)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.63,0.74,0.76)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.48
	viewport.add_child(env)
	var light := DirectionalLight3D.new()
	light.light_energy = 0.78
	viewport.add_child(light)
	light.look_at_from_position(Vector3(-0.65,0.75,-0.42),Vector3.ZERO)
	camera = Camera3D.new()
	camera.fov = rad_to_deg(0.87)
	camera.near = 0.12
	camera.far = 130
	viewport.add_child(camera)
	camera.current = true
	aim(0.8)
	terrain = Terrain.new()
	terrain.asset = imported.asset
	terrain.density = 32
	terrain.surface_mode = 1 # Reproduce the historical tangent reference.
	viewport.add_child(terrain)
	RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(),true)
	await frames(5)
	check(terrain.rendering_counts().get("splats",0)==36864,"native imported terrain submission")
	var splats := await capture("native-splats")
	var splat_depth := await depth_capture()
	report.splats = await timing()
	terrain.reference_triangles = true
	await frames(5)
	var triangles := await capture("native-triangles")
	var triangle_depth := await depth_capture()
	report.depth = compare_depth(splat_depth,triangle_depth)
	report.triangles = await timing()
	report.rgb = difference(splats,triangles)
	terrain.reference_triangles = false
	await frames(5)
	var batch := terrain.get_child(0) as Batch
	batch.diagnostics(true,false,false,true)
	var mask := await capture("native-mask")
	terrain.reference_triangles = true
	await frames(5)
	batch = terrain.get_child(0) as Batch
	batch.diagnostics(true,false,false,true)
	var triangle_mask := await capture("triangle-mask")
	report.silhouette = mask_error(mask,triangle_mask)
	check(report.silhouette.mismatch<600 and report.silhouette.shared>10000,"matched coverage")
	terrain.reference_triangles = false
	await frames(5)
	batch=terrain.get_child(0) as Batch
	batch.diagnostics(true,true,false,false)
	await capture("cells")
	batch.diagnostics(true,false,true,false)
	var exact := await capture("exact-normal")
	batch.diagnostics(false,false,true,false)
	var fast := await capture("interpolated-normal")
	report.normal_rgb = difference(exact,fast)
	batch.diagnostics(true,false,false,true)
	var ground := await capture("ground-only")
	var cube := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size=Vector3(9,0.45,1.4)
	cube.mesh=box
	var material:=StandardMaterial3D.new()
	material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color=Color.RED
	cube.material_override=material
	cube.position=Vector3(0,0,0)
	viewport.add_child(cube)
	var both:=await capture("crossing")
	terrain.hide()
	var cube_only:=await capture("cube-only")
	terrain.show()
	var win: int=0
	var lose: int=0
	for y in 320:
		for x in 480:
			var a:=ground.get_pixel(x,y)
			var b:=cube_only.get_pixel(x,y)
			var c:=both.get_pixel(x,y)
			if a.r>0.9 and a.g>0.9 and b.r>0.8 and b.g<0.2:
				if c.g>0.8:
					win+=1
				elif c.r>0.8 and c.g<0.2:
					lose+=1
	report.occlusion={"terrain_over_mesh":win,"mesh_over_terrain":lose}
	check(win>10 and lose>10,"ordinary mesh depth both directions")
	batch.diagnostics(true,false)
	await capture("native-crossing-lit")
	cube.hide()
	var grid := imported.asset.create_evaluator()
	for above: bool in [true,false]:
		var marker:=MeshInstance3D.new()
		var marker_mesh:=BoxMesh.new()
		marker_mesh.size=Vector3(0.8,0.8,0.8)
		marker.mesh=marker_mesh
		marker.material_override=material
		var x: float=2.0 if above else -2.0
		marker.position=Vector3(x,grid.query(x,0).height+(1.0 if above else -1.0),0)
		viewport.add_child(marker)
	await capture("above-below-cubes")
	var vectors := Vectors.new()
	vectors.start(imported.asset.create_evaluator(),imported.asset.patch_count(),imported.asset.patch_size_in_source_units())
	for i in 120:
		await frames(1)
		if not vectors.result.is_empty():
			break
	report.vectors=vectors.result
	check(vectors.result.get("pass",false),"GPU terrain positions and normals")
	report.adapter=RenderingServer.get_video_adapter_name()
	report.renderer=RenderingServer.get_current_rendering_method()
	report.api=RenderingServer.get_video_adapter_api_version()
	report.framebuffer=[480,320]
	report.buffer_bytes=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	report.texture_bytes=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	report.failures=failures
	var file:=FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func aim(az: float) -> void:
	var pivot:=Vector3(0,0.1,0)
	camera.position=pivot+Vector3(sin(az)*cos(0.57)*37,sin(0.57)*37+0.9,cos(az)*cos(0.57)*37)
	camera.look_at(pivot)

func frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func capture(name: String) -> Image:
	await frames(3)
	var image:=viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	image.save_png(output.path_join(name+".png"))
	return image

func timing() -> Dictionary:
	var result: Dictionary=terrain.rendering_counts()
	for moving in [false,true]:
		aim(0.8)
		await frames(12)
		var gpu: Array[float]=[]
		var cpu: Array[float]=[]
		var start:=Time.get_ticks_usec()
		for i in 12:
			if moving:
				aim(0.8+(i+1)*0.015)
			await RenderingServer.frame_post_draw
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid()))
			cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport.get_viewport_rid()))
		var fps:=12000000.0/(Time.get_ticks_usec()-start)
		gpu.sort()
		cpu.sort()
		result["moving" if moving else "static"]={"gpu_median_ms":gpu[6],"gpu_p90_ms":gpu[10],
			"cpu_median_ms":cpu[6],"cpu_p90_ms":cpu[10],"post_draw_events_per_second":fps,
			"visible_draws":viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}
	aim(0.8)
	return result

func difference(a: Image,b: Image) -> Dictionary:
	var bytes:=a.get_data()
	var other:=b.get_data()
	var total: int=0
	for i in bytes.size():
		total+=absi(int(bytes[i])-int(other[i]))
	return {"mean_rgb_255":float(total)/bytes.size()}

func mask_error(a: Image,b: Image) -> Dictionary:
	var mismatch: int=0
	var shared: int=0
	for y in 320:
		for x in 480:
			var first: bool=a.get_pixel(x,y).r>0.9
			var second: bool=b.get_pixel(x,y).r>0.9
			mismatch+=int(first!=second)
			shared+=int(first and second)
	return {"mismatch":mismatch,"shared":shared}

func depth_capture() -> PackedFloat32Array:
	var probe := DepthProbe.new()
	var compositor := Compositor.new()
	compositor.compositor_effects=[probe]
	camera.compositor=compositor
	for i in 60:
		await frames(1)
		if not probe.result.is_empty():
			break
	camera.compositor=null
	probe.release()
	await frames(2)
	return probe.result

func compare_depth(a: PackedFloat32Array,b: PackedFloat32Array) -> Dictionary:
	check(a.size()==480*320 and b.size()==a.size(),"native depth capture")
	if a.size()!=480*320 or b.size()!=a.size():
		return {}
	var shared: int=0
	var mismatch: int=0
	var maximum: float=0
	var sum: float=0
	var outliers: int=0
	for i in a.size():
		if a[i]>0 and b[i]>0:
			shared+=1
			# Perspective reverse-Z: invert the projection's depth mapping.
			var z1: float=camera.near*camera.far/(camera.near+a[i]*(camera.far-camera.near))
			var z2: float=camera.near*camera.far/(camera.near+b[i]*(camera.far-camera.near))
			var delta: float=absf(z1-z2)
			sum+=delta
			maximum=maxf(maximum,delta)
			outliers+=int(delta>0.02)
		elif (a[i]>0)!=(b[i]>0):
			mismatch+=1
	check(shared>10000 and mismatch<600 and sum/maxi(shared,1)<0.03,"depth comparison")
	return {"shared_pixels":shared,"silhouette_mismatch":mismatch,"mean_view_units":sum/maxi(shared,1),"max_view_units":maximum,"pixels_over_0_02":outliers}
