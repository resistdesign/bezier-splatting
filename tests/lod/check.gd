extends SceneTree

const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const LOD = preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")

var output: String
var viewport: SubViewport
var camera: Camera3D
var main_light: DirectionalLight3D
var terrain: LOD
var grid: Grid
var failures: Array[String]=[]
var report: Dictionary={}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,message: String) -> void:
	if not ok:
		failures.append(message)

func run() -> void:
	output=OS.get_cmdline_user_args()[0]
	viewport=SubViewport.new()
	viewport.size=Vector2i(480,320)
	viewport.own_world_3d=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var display:=TextureRect.new()
	display.texture=viewport.get_texture()
	display.size=Vector2(480,320)
	root.add_child(display)
	main_light=setup_lighting(viewport)
	camera=Camera3D.new()
	camera.near=0.2
	camera.far=800
	camera.fov=55
	camera.current=true
	viewport.add_child(camera)
	RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(),true)
	await run_cases()

func setup_lighting(target: SubViewport) -> DirectionalLight3D:
	var env:=WorldEnvironment.new()
	env.environment=Environment.new()
	env.environment.background_mode=Environment.BG_COLOR
	env.environment.background_color=Color(0.09,0.13,0.19)
	env.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color=Color.WHITE
	env.environment.ambient_light_energy=0.5
	target.add_child(env)
	var light:=DirectionalLight3D.new()
	light.rotation_degrees=Vector3(-48,35,0)
	target.add_child(light)
	return light

func run_cases() -> void:
	await world(24,6,"original")
	aim(Vector3(19,16,22),Vector3(0,0,0))
	terrain.maximum=32
	terrain.adaptive=false
	terrain.cull=false
	await frames(4)
	var fixed:=await capture("small-fixed")
	var baseline:=await measure()
	terrain.cull=true
	await frames(4)
	var culled:=await capture("small-fixed-culled")
	var culling:=await measure()
	check(rgb(fixed,culled)<0.1,"small fixed culling preserves pixels")
	terrain.adaptive=true
	await frames(4)
	var adapted:=await capture("small-adaptive")
	var adaptive:=await measure()
	report.small={"fixed":baseline,"culling":culling,"adaptive":adaptive,"culling_rgb":rgb(fixed,culled),"adaptive_rgb":rgb(fixed,adapted)}
	check(adaptive.cells<baseline.cells,"small adaptive cell reduction")
	# Near-plane/high-curvature stress: compare actual coverage with fixed culling disabled.
	await world(24,6,"ridges")
	terrain.maximum=12
	terrain.adaptive=false
	terrain.cull=false
	aim(Vector3(0,3,0.1),Vector3(6,1,-7))
	await frames(4)
	var near_base:=await capture("near-fixed")
	terrain.cull=true
	await frames(4)
	var near_cull:=await capture("near-culled")
	report.near={"rgb":rgb(near_base,near_cull),"counts":terrain.counts()}
	check(report.near.rgb<0.1,"near plane culling preserves pixels")
	report.near.coverage=await coverage_comparison()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=8
	aim(Vector3(9,12,9),Vector3(6,0,6))
	terrain.cull=false
	await frames(4)
	var ortho_base:=await capture("ortho-fixed")
	terrain.cull=true
	await frames(4)
	var ortho_cull:=await capture("ortho-culled")
	report.ortho={"rgb":rgb(ortho_base,ortho_cull),"counts":terrain.counts()}
	check(report.ortho.rgb<0.1,"orthographic edge culling preserves pixels")
	report.ortho.coverage=await coverage_comparison()
	# A separate view gets its own plan and hysteresis.
	terrain.adaptive=true
	await frames(3)
	var main_plan:=terrain.counts()
	var other_view:=SubViewport.new()
	other_view.size=Vector2i(640,480)
	other_view.own_world_3d=true
	other_view.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(other_view)
	setup_lighting(other_view)
	var alternate:=Camera3D.new()
	alternate.projection=Camera3D.PROJECTION_ORTHOGONAL
	alternate.size=5
	other_view.add_child(alternate)
	alternate.make_current()
	alternate.position=Vector3(-10,10,-10)
	alternate.look_at(Vector3(-10,0,-10),Vector3.FORWARD)
	var other_terrain:=new_terrain(24,6)
	other_view.add_child(other_terrain)
	await frames(4)
	var other:=other_terrain.counts()
	var other_image:=other_view.get_texture().get_image()
	other_image.save_png(output.path_join("alternate-view.png"))
	check(terrain.counts().cells==main_plan.cells,"alternate view does not mutate main state")
	report.other_view=other
	check(other.visible_patches!=main_plan.visible_patches,"alternate view selects different visible charts")
	check(Vector2(other_image.get_size())==Vector2(other.framebuffer[0],other.framebuffer[1])
		and other_image.get_size()==Vector2i(640,480),"alternate view uses its own framebuffer")
	check(other_image.get_pixel(320,240)!=other_image.get_pixel(0,0),"alternate view renders terrain")
	other_view.free()
	main_light.shadow_enabled=true
	terrain.shadow_casters=true
	await frames(3)
	report.shadow=terrain.counts()
	var shadow_only: int=0
	for mesh: MultiMeshInstance3D in terrain._active.values():
		shadow_only+=int(mesh.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	report.shadow.shadow_only=shadow_only
	report.shadow.draws=viewport.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	check(shadow_only>0,"off-camera shadow-only casters retained")
	check(report.shadow.submitted_patches==36,"all shadow candidates retained")
	check(report.shadow.draws>0,"Godot submits a native light shadow pass")
	main_light.shadow_enabled=false
	terrain.shadow_casters=false
	camera.projection=Camera3D.PROJECTION_PERSPECTIVE
	var intermediate: Array[Dictionary]=[]
	for size: int in [48,96,192]:
		await world(size,ceili(size/4.0),"ridges")
		aim(Vector3(31,19,37),Vector3(0,1,0))
		await frames(3)
		await capture("world-%d"%size)
		var counts:=terrain.counts()
		check(counts.visible_patches>0 and counts.cells<=Plan.MAX_CELLS,"bounded intermediate world")
		intermediate.append({"world_units":size,"counts":counts})
	report.intermediate=intermediate
	await world(384,96,"lake")
	terrain.minimum=4
	terrain.maximum=8
	terrain.adaptive=false
	terrain.cull=false
	aim(Vector3(31,19,37),Vector3(0,1,0))
	await frames(4)
	var big_fixed:=await capture("large-fixed")
	var large_base:=await measure()
	terrain.cull=true
	await frames(4)
	var big_cull:=await capture("large-culled")
	var large_cull:=await measure()
	check(rgb(big_fixed,big_cull)<0.1,"large culling preserves fixed pixels")
	check(large_cull.submitted_patches<large_base.submitted_patches,"chunk culling reduction")
	var large_coverage:=await coverage_comparison()
	terrain.maximum=8
	terrain.pixel_error=1.5
	terrain.adaptive=true
	await frames(4)
	var big_adaptive:=await capture("large-adaptive")
	var large_adaptive:=await measure()
	check(large_adaptive.cells<=large_cull.cells,"adaptive density does not exceed matched fixed cap")
	terrain.maximum=32
	terrain.pixel_error=0.35
	var path: Array[Dictionary]=[]
	for i in 5:
		aim(Vector3(31+i*4,19,37),Vector3(i*4,1,0))
		await frames(3)
		var frame:=await capture("path-%d"%i)
		var counts:=terrain.counts()
		counts.gpu_ms=RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid())
		counts.cpu_ms=RenderingServer.viewport_get_measured_render_time_cpu(viewport.get_viewport_rid())
		path.append(counts)
		check(frame.get_width()==480 and terrain.counts().cells<=Plan.MAX_CELLS,"bounded path frame")
	report.large={"fixed":large_base,"culling":large_cull,"adaptive":large_adaptive,"culling_rgb":rgb(big_fixed,big_cull),
		"adaptive_rgb":rgb(big_cull,big_adaptive),"culling_coverage":large_coverage,"path":path}
	report.adapter=RenderingServer.get_video_adapter_name()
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

func world(size: int,n: int,preset: String) -> void:
	if is_instance_valid(terrain):
		terrain.free()
	var job:=Job.new(Job.VERSION,{"preset":preset,"seed":312,"relief":2.0 if preset=="ridges" else 1.5,"scale":0.55 if preset=="ridges" else 1.0,
		"detail":1.0 if preset=="ridges" else 0.55,"size":size,"grid":n},"grass")
	job.advance(1000)
	var data:=job.geometry()
	grid=Grid.create(data)
	terrain=new_terrain(size,n)
	viewport.add_child(terrain)
	await frames(1)

func new_terrain(size: int,n: int) -> LOD:
	var renderer:=LOD.new()
	check(renderer.configure(grid,Vector2(-size/2.0,-size/2.0),float(size)/n,Vector2i(n,n),
		Color(0.35,0.48,0.24),0.95,0),"configure native terrain")
	return renderer

func aim(position: Vector3,target: Vector3) -> void:
	camera.position=position
	camera.look_at(target)

func frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func capture(name: String="") -> Image:
	await frames(2)
	var image:=viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	if not name.is_empty():
		image.save_png(output.path_join(name+".png"))
	return image

func measure() -> Dictionary:
	var data:=terrain.counts()
	await frames(8)
	var gpu: Array[float]=[]
	var cpu: Array[float]=[]
	var start:=Time.get_ticks_usec()
	for i in 8:
		await RenderingServer.frame_post_draw
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid()))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport.get_viewport_rid()))
	data.post_draw_events_per_second=8000000.0/(Time.get_ticks_usec()-start)
	cpu.sort()
	gpu.sort()
	data.gpu_median_ms=gpu[4]
	data.gpu_p90_ms=gpu[7]
	data.cpu_median_ms=cpu[4]
	data.cpu_p90_ms=cpu[7]
	data.draws=viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	return data

func rgb(a: Image,b: Image) -> float:
	var left:=a.get_data()
	var right:=b.get_data()
	var sum: int=0
	for i in left.size():
		sum+=absi(int(left[i])-int(right[i]))
	return float(sum)/left.size()

func coverage_comparison() -> Dictionary:
	terrain.diagnostics(true,false,false,true)
	terrain.cull=false
	var fixed:=await capture()
	terrain.cull=true
	var culled:=await capture()
	terrain.diagnostics(true,false)
	var left:=fixed.get_data()
	var right:=culled.get_data()
	var foreground: int=0
	var missing: int=0
	for i in range(0,left.size(),3):
		if left[i]>200:
			foreground+=1
			missing+=int(right[i]<=200)
	check(foreground>0 and missing==0,"culling preserves fixed foreground coverage")
	return {"foreground_pixels":foreground,"missing_pixels":missing}
