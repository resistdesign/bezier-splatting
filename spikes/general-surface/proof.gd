extends Node3D

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const XYZ = preload("res://addons/bezier_splatting/geometry/vector_patch.gd")
const ShaderSource = preload("res://carrier.gdshader")
const DepthProbe = preload("res://depth_probe.gd")
const SIZE := Vector2i(640,480)
const FIXED: int = 40
const COLORS: Array[Color] = [Color.GREEN,Color.BLUE,Color.YELLOW,Color.MAGENTA,Color.CYAN,Color(0.8,0.3,0.1)]

class Chart:
	var net: Array
	var evaluator: XYZ
	var material: ShaderMaterial
	var batch: MultiMeshInstance3D
	var triangle: MeshInstance3D
	var resolution: int
	var bounds: AABB
	var orientation: float

var viewport: SubViewport
var world: Node3D
var camera: Camera3D
var sun: DirectionalLight3D
var crossing: MeshInstance3D
var charts: Array[Chart] = []
var terrain: Chart
var failures: Array[String] = []
var output: String
var report: Dictionary = {}
var carrier: QuadMesh
var mesh_cache: Dictionary = {}
var control_bytes: int = 0

func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--evidence="):
			output=arg.trim_prefix("--evidence=")
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)

func setup() -> bool:
	var result := Contract.new().read_file("res://shell.json")
	if not result.ok():
		push_error(result.path+" "+result.message)
		return false
	var scene: Dictionary=result.data.scene
	var geometry: Dictionary=scene.objects[0].geometry
	var control_map: Dictionary={}
	for control: Dictionary in geometry.controls:
		control_map[control.id]=control.position
	control_bytes=geometry.controls.size()*3*4
	var evaluators: Dictionary={}
	var nets: Dictionary={}
	for patch: Dictionary in geometry.patches:
		var net: Array=[]
		for id: String in patch.controls:
			net.append(control_map[id])
		nets[patch.id]=net
		evaluators[patch.id]=XYZ.create(net,patch.orientation)
	var c0: float=0.0
	var c1: float=0.0
	var reversed: int=0
	for edge: Dictionary in geometry.edges:
		var first: Dictionary=edge.sides[0]
		var second: Dictionary=edge.sides[1]
		var errors: Dictionary=evaluators[first.patchId].edge_errors(first.side,evaluators[second.patchId],second.side,second.reversed)
		c0=maxf(c0,errors.c0)
		c1=maxf(c1,errors.c1)
		reversed+=int(second.reversed)
	check(c0<1e-10 and c1>0.1 and reversed>0,"closed crease topology")
	report.topology={"patches":geometry.patches.size(),"edges":geometry.edges.size(),"reversed_edges":reversed,"c0":c0,"crease_c1":c1,"controls":geometry.controls.size()}
	viewport=SubViewport.new()
	viewport.size=SIZE
	viewport.own_world_3d=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var display:=TextureRect.new()
	display.texture=viewport.get_texture()
	display.size=Vector2(SIZE)
	add_child(display)
	world=Node3D.new()
	viewport.add_child(world)
	var environment:=WorldEnvironment.new()
	environment.environment=Environment.new()
	environment.environment.background_mode=Environment.BG_COLOR
	environment.environment.background_color=Color(0.04,0.04,0.04)
	environment.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color=Color.WHITE
	environment.environment.ambient_light_energy=0.25
	world.add_child(environment)
	camera=Camera3D.new()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=6.0
	camera.near=0.1
	camera.far=30.0
	world.add_child(camera)
	camera.current=true
	aim(0.0)
	sun=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-48,36,0)
	sun.light_energy=0.8
	sun.shadow_enabled=true
	world.add_child(sun)
	carrier=QuadMesh.new()
	carrier.size=Vector2.ONE
	for instance: Dictionary in scene.instances:
		var transform: Dictionary=instance.transform
		var b: Array=transform.basis
		var node:=Node3D.new()
		node.transform=Transform3D(Basis(Vector3(b[0],b[3],b[6]),Vector3(b[1],b[4],b[7]),Vector3(b[2],b[5],b[8])),vec(transform.translation))
		world.add_child(node)
		for k in geometry.patches.size():
			var patch: Dictionary=geometry.patches[k]
			var chart:=make_chart(node,nets[patch.id],evaluators[patch.id],1.0 if patch.orientation=="uv" else -1.0,geometry_color(scene.materials[k].baseColor),false)
			chart.material.set_shader_parameter("id_color",COLORS[k])
			chart.triangle.material_override.set_shader_parameter("id_color",COLORS[k])
			charts.append(chart)
	crossing=MeshInstance3D.new()
	var box:=BoxMesh.new()
	box.size=Vector3(3.4,0.36,0.72)
	crossing.mesh=box
	crossing.position=Vector3(0,0.2,0.65)
	crossing.rotation_degrees.y=22
	var material:=StandardMaterial3D.new()
	material.albedo_color=Color(1.0,0.14,0.05)
	crossing.material_override=material
	world.add_child(crossing)
	var heights: Array=[-0.85,-0.65,0.35,0.70,-0.62,-0.35,0.65,1.02,-0.92,-0.28,0.43,0.85,-0.72,-0.48,0.24,0.64]
	var net: Array=[]
	for i in 16:
		net.append([(float(i%4)/3.0-0.5)*5.0,heights[i],(float(floori(i/4.0))/3.0-0.5)*5.0])
	terrain=make_chart(world,net,XYZ.create(net,"vu"),-1.0,Color(0.18,0.55,0.28),true)
	terrain.batch.hide()
	terrain.triangle.hide()
	RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(),true)
	return true

func geometry_color(a: Array) -> Color:
	return Color(a[0],a[1],a[2],a[3])

func vec(a: Array) -> Vector3:
	return Vector3(a[0],a[1],a[2])

func make_chart(parent: Node3D,net: Array,evaluator: XYZ,orientation: float,color: Color,scalar: bool) -> Chart:
	var chart:=Chart.new()
	chart.net=net
	chart.evaluator=evaluator
	chart.orientation=orientation
	chart.material=ShaderMaterial.new()
	chart.material.shader=ShaderSource
	chart.material.set_shader_parameter("orientation",orientation)
	chart.material.set_shader_parameter("surface_color",color)
	chart.material.set_shader_parameter("scalar_terrain",scalar)
	for axis in 3:
		if scalar and axis!=1:
			continue
		var rows: Array[Vector4]=[]
		for j in 4:
			rows.append(Vector4(net[j*4][axis],net[j*4+1][axis],net[j*4+2][axis],net[j*4+3][axis]))
		chart.material.set_shader_parameter(["cx","cy","cz"][axis],Projection(rows[0],rows[1],rows[2],rows[3]))
	var bounds:=evaluator.bounds()
	var lo:=Vector3(bounds[0],bounds[1],bounds[2])
	var hi:=Vector3(bounds[3],bounds[4],bounds[5])
	chart.bounds=AABB(lo,hi-lo)
	chart.batch=MultiMeshInstance3D.new()
	chart.batch.material_override=chart.material
	parent.add_child(chart.batch)
	chart.triangle=MeshInstance3D.new()
	chart.triangle.material_override=chart.material.duplicate()
	chart.triangle.material_override.set_shader_parameter("splats",false)
	parent.add_child(chart.triangle)
	set_resolution(chart,FIXED)
	chart.triangle.hide()
	return chart

func set_resolution(chart: Chart,n: int) -> void:
	if n==chart.resolution:
		return
	chart.resolution=n
	var second:=chart.evaluator.second_bounds()
	var margin:=Scalar.tangent_error(second,0.53/n,0.53/n)+0.0001
	var bounds:=chart.bounds.grow(margin)
	var batch:=MultiMesh.new()
	batch.transform_format=MultiMesh.TRANSFORM_3D
	batch.mesh=carrier
	batch.instance_count=n*n
	for i in batch.instance_count:
		batch.set_instance_transform(i,Transform3D.IDENTITY)
	batch.custom_aabb=bounds
	chart.batch.multimesh=batch
	chart.material.set_shader_parameter("resolution",n)
	chart.triangle.mesh=grid(n)
	chart.triangle.custom_aabb=bounds

func grid(n: int) -> ArrayMesh:
	if mesh_cache.has(n):
		return mesh_cache[n]
	var vertices:=PackedVector3Array()
	var uv:=PackedVector2Array()
	var indices:=PackedInt32Array()
	for j in n+1:
		for i in n+1:
			vertices.append(Vector3(float(i)/n,float(j)/n,0))
			uv.append(Vector2(float(i)/n,float(j)/n))
	for j in n:
		for i in n:
			var k: int=j*(n+1)+i
			indices.append_array(PackedInt32Array([k,k+1,k+n+1,k+1,k+n+2,k+n+1]))
	var arrays: Array=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_TEX_UV]=uv
	arrays[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	mesh_cache[n]=mesh
	return mesh

func aim(angle: float) -> void:
	camera.position=Vector3(4,3,7).rotated(Vector3.UP,angle)
	camera.look_at(Vector3(0.6,0,0))

func representation(triangles: bool,active: Array[Chart]) -> void:
	for chart: Chart in active:
		chart.batch.visible=not triangles
		chart.triangle.visible=triangles

func diagnostic(enabled: bool,depth: bool=false) -> void:
	for chart: Chart in charts:
		for m: ShaderMaterial in [chart.material,chart.triangle.material_override]:
			m.set_shader_parameter("diagnostic",enabled)
			m.set_shader_parameter("depth_diagnostic",depth)

func wait_frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func capture(name: String) -> Image:
	await wait_frames(3)
	var image:=viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	if not output.is_empty():
		check(image.save_png(output.path_join(name+".png"))==OK,"capture "+name)
	return image

func measure(active: Array[Chart],moving: bool) -> Dictionary:
	aim(0)
	await wait_frames(12)
	var gpu: Array[float]=[]
	var cpu: Array[float]=[]
	var frame: Array[float]=[]
	var window_start:=Time.get_ticks_usec()
	for i in 12:
		if moving:
			aim((i+1)*0.0125)
		var start:=Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		frame.append(float(Time.get_ticks_usec()-start)/1000.0)
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid()))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport.get_viewport_rid()))
	var window_seconds: float=(Time.get_ticks_usec()-window_start)/1000000.0
	var draws: int=0
	var primitives: int=0
	for pass_type in [Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_TYPE_SHADOW]:
		draws+=viewport.get_render_info(pass_type,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		primitives+=viewport.get_render_info(pass_type,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
	var samples: int=0
	for chart: Chart in active:
		samples+=chart.resolution*chart.resolution
	aim(0)
	return {"gpu_ms":stats(gpu),"cpu_ms":stats(cpu),"frame_wait_ms":stats(frame),"observed_post_draw_fps":12.0/window_seconds,"draws":draws,"primitives":primitives,"cells":samples,"carrier_triangles":2*samples}

func stats(values: Array[float]) -> Dictionary:
	values.sort()
	return {"median":(values[5]+values[6])*0.5,"p90":values[10]}

func difference(a: Image,b: Image) -> Dictionary:
	var left:=a.get_data()
	var right:=b.get_data()
	var sum: int=0
	var changed: int=0
	for i in range(0,left.size(),3):
		var delta: int=absi(int(left[i])-int(right[i]))+absi(int(left[i+1])-int(right[i+1]))+absi(int(left[i+2])-int(right[i+2]))
		sum+=delta
		changed+=int(delta>36)
	return {"mean_rgb_255":float(sum)/left.size(),"changed_pixels":changed}

func _run() -> void:
	if not setup():
		get_tree().quit(1)
		return
	if output.is_empty():
		return
	var fixed_static:=await measure(charts,false)
	var fixed_moving:=await measure(charts,true)
	var splats:=await capture("splats")
	representation(true,charts)
	var triangle_static:=await measure(charts,false)
	var triangle_moving:=await measure(charts,true)
	var triangles:=await capture("triangles")
	report.fixed={"splats_static":fixed_static,"splats_moving":fixed_moving,"triangles_static":triangle_static,"triangles_moving":triangle_moving,"rgb":difference(splats,triangles)}
	representation(false,charts)
	crossing.hide()
	diagnostic(true)
	var combined:=await capture("shell-id")
	# Compare coverage/depth at pixels occupied by isolated face charts.
	var overlap: int=0
	var hidden: int=0
	var front: int=0
	for chart: Chart in charts:
		for other: Chart in charts:
			other.batch.visible=other==chart
		var isolated:=await capture("isolated-"+str(charts.find(chart)))
		var a:=combined.get_data()
		var b:=isolated.get_data()
		for i in range(0,a.size(),3):
			if maxi(b[i],maxi(b[i+1],b[i+2]))<100 or maxi(a[i],maxi(a[i+1],a[i+2]))<100:
				continue
			overlap+=1
			if absi(int(a[i])-int(b[i]))+absi(int(a[i+1])-int(b[i+1]))+absi(int(a[i+2])-int(b[i+2]))>80:
				hidden+=1
			else:
				front+=1
	report.self_occlusion={"isolated_overlap_pixels":overlap,"hidden_face_pixels":hidden,"visible_face_pixels":front}
	check(hidden>100 and front>100,"self occlusion")
	representation(false,charts)
	diagnostic(true,true)
	var depth_splat:=await capture("splat-depth")
	var native_splat:=await native_depth()
	representation(true,charts)
	var depth_tri:=await capture("triangle-depth")
	report.depth_encoded=difference(depth_splat,depth_tri)
	var native_tri:=await native_depth()
	report.native_depth=compare_depth(native_splat,native_tri)
	diagnostic(false)
	representation(false,charts)
	diagnostic(true)
	var shell_only:=await capture("shell-only")
	crossing.show()
	var both:=await capture("intersection")
	for chart: Chart in charts:
		chart.batch.hide()
	var mesh_only:=await capture("mesh-only")
	var shell_wins: int=0
	var mesh_wins: int=0
	var a:=shell_only.get_data()
	var b:=mesh_only.get_data()
	var c:=both.get_data()
	for i in range(0,a.size(),3):
		if int(b[i])-int(b[i+1])<40 or maxi(a[i],maxi(a[i+1],a[i+2]))<100:
			continue
		if int(c[i])-int(c[i+1])>40:
			mesh_wins+=1
		elif maxi(c[i],maxi(c[i+1],c[i+2]))>100:
			shell_wins+=1
	report.mesh_occlusion={"shell_over_mesh":shell_wins,"mesh_over_shell":mesh_wins}
	check(shell_wins>100 and mesh_wins>100,"mesh depth both directions")
	diagnostic(false)
	representation(false,charts)
	var resolutions:=adaptive_resolutions(camera.size)
	var near_resolutions:=adaptive_resolutions(camera.size*0.5)
	var far_resolutions:=adaptive_resolutions(camera.size*2.0)
	check(near_resolutions[0]>resolutions[0] and far_resolutions[0]<resolutions[0],"view scale changes sampling")
	for i in charts.size():
		set_resolution(charts[i],resolutions[i])
	report.adaptive={"resolutions":resolutions,"near_resolutions":near_resolutions,"far_resolutions":far_resolutions,"static":await measure(charts,false)}
	var adaptive:=await capture("adaptive")
	report.adaptive.rgb=difference(adaptive,triangles)
	check(report.fixed.rgb.mean_rgb_255<2 and report.adaptive.rgb.mean_rgb_255<3,"framebuffer color fidelity")
	crossing.hide()
	report.adaptive.depth=compare_depth(await native_depth(),native_tri)
	crossing.show()
	for chart: Chart in charts:
		chart.batch.hide()
	crossing.hide()
	var active: Array[Chart]=[terrain]
	representation(false,active)
	var terrain_splat:=await measure(active,false)
	var terrain_image:=await capture("terrain-splats")
	var terrain_depth:=await native_depth()
	representation(true,active)
	var terrain_tri:=await measure(active,false)
	var terrain_reference:=await capture("terrain-triangles")
	report.terrain={"splats":terrain_splat,"triangles":terrain_tri,"rgb":difference(terrain_image,terrain_reference),"depth":compare_depth(terrain_depth,await native_depth()),"scalar_control_bytes":64,"instance_transform_bytes":FIXED*FIXED*48}
	report.query=probe_queries()
	report.smooth_join=probe_smooth_join()
	report.bounds_and_normals=probe_bounds()
	report.renderer=RenderingServer.get_current_rendering_method()
	report.driver=RenderingServer.get_current_rendering_driver_name()
	report.adapter=RenderingServer.get_video_adapter_name()
	report.api=RenderingServer.get_video_adapter_api_version()
	report.framebuffer=[SIZE.x,SIZE.y]
	report.unique_xyz_control_bytes=control_bytes
	report.patch_uniform_bytes=charts.size()*16*3*4
	report.storage_estimates={
		"fixed_instance_transform_bytes":charts.size()*FIXED*FIXED*48,
		"adaptive_instance_transform_bytes":report.adaptive.static.cells*48,
		"shared_fixed_grid_input_bytes":(FIXED+1)*(FIXED+1)*20+FIXED*FIXED*6*4,
	}
	report.buffer_memory_global=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	report.texture_memory_global=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	report.failures=failures
	var file:=FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t",true,true)+"\n")
	file.close()
	print(JSON.stringify(report))
	get_tree().quit(0 if failures.is_empty() else 1)

func adaptive_resolutions(view_size: float) -> Array[int]:
	var resolutions: Array[int]=[]
	for chart: Chart in charts:
		var second:=chart.evaluator.second_bounds()
		var basis:=chart.batch.global_transform.basis
		var world_scale: float=sqrt(basis.x.length_squared()+basis.y.length_squared()+basis.z.length_squared())
		var n:=clampi(ceili(sqrt(Scalar.tangent_error(second,0.53,0.53)*world_scale*SIZE.y/view_size/0.25)),8,64)
		resolutions.append(n)
	return resolutions

func native_depth() -> PackedFloat32Array:
	var probe := DepthProbe.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [probe]
	camera.compositor = compositor
	for i in 60:
		await RenderingServer.frame_post_draw
		if not probe.result.is_empty():
			break
	camera.compositor = null
	probe.release()
	await wait_frames(2)
	return probe.result

func compare_depth(a: PackedFloat32Array,b: PackedFloat32Array) -> Dictionary:
	if a.size() != SIZE.x*SIZE.y or b.size() != a.size():
		check(false,"native depth readback")
		return {}
	var shared: int=0
	var unmatched: int=0
	var sum: float=0.0
	var outliers: int=0
	var maximum: float=0.0
	for i in a.size():
		if a[i]>0.0 and b[i]>0.0:
			shared+=1
			var error: float=absf(a[i]-b[i])*(camera.far-camera.near)
			sum+=error
			outliers+=int(error>0.02)
			maximum=maxf(maximum,error)
		elif (a[i]>0.0)!=(b[i]>0.0):
			unmatched+=1
	check(shared>100 and unmatched<1000 and sum/maxi(shared,1)<0.02,"native depth and silhouette")
	return {"shared_pixels":shared,"silhouette_mismatch_pixels":unmatched,"mean_view_units":sum/maxi(shared,1),"max_view_units":maximum,"pixels_over_0_02":outliers}

func probe_smooth_join() -> Dictionary:
	var a: Array=[]
	var b: Array=[]
	for j in 4:
		for i in 4:
			a.append([float(i)/3.0,float(j)/3.0,0.0])
			b.append([1.0+2.0*i/3.0,1.0-float(j)/3.0,0.0])
	var left:=XYZ.create(a,"uv")
	var right:=XYZ.create(b,"vu")
	var raw: Dictionary=left.edge_errors("u1",right,"u0",true)
	var scaled: Dictionary=left.edge_errors("u1",right,"u0",true,1.0,2.0)
	check(raw.c0<1e-10 and raw.c1>0.9 and scaled.c1<1e-10,"scaled smooth join")
	return {"raw":raw,"scaled":scaled}

func probe_bounds() -> Dictionary:
	var corners: int=0
	var minimum_alignment: float=1.0
	for chart: Chart in charts:
		var n:=chart.resolution
		var box:=chart.batch.multimesh.custom_aabb
		var basis:=chart.batch.global_transform.basis
		for j in n:
			for i in n:
				var u: float=(i+0.5)/n
				var v: float=(j+0.5)/n
				var sample:=chart.evaluator.evaluate(u,v)
				var p:=Vector3(sample.position[0],sample.position[1],sample.position[2])
				var du:=Vector3(sample.du[0],sample.du[1],sample.du[2])
				var dv:=Vector3(sample.dv[0],sample.dv[1],sample.dv[2])
				var normal:=Vector3(sample.normal[0],sample.normal[1],sample.normal[2])
				var transformed: Vector3=(basis.inverse().transposed()*normal*signf(basis.determinant())).normalized()
				var cross: Vector3=(basis*du).cross(basis*dv).normalized()*chart.orientation
				minimum_alignment=minf(minimum_alignment,transformed.dot(cross))
				for offset: Vector2 in [Vector2(-1,-1),Vector2(-1,1),Vector2(1,-1),Vector2(1,1)]:
					var uv:=Vector2(u,v)+offset*0.53/n
					uv=uv.clamp(Vector2.ZERO,Vector2.ONE)
					var corner:=p+du*(uv.x-u)+dv*(uv.y-v)
					check(box.has_point(corner),"carrier outside conservative bounds")
					corners+=1
	check(minimum_alignment>0.9999,"transformed analytic normals")
	return {"carrier_corners":corners,"min_transformed_normal_dot":minimum_alignment}

func probe_queries() -> Dictionary:
	# Bounded ray against a derived low-detail triangle proxy, independent of render LOD.
	# The center ray along -Z hits +Z face 4 at (u,v)=(.5,.5).
	var chart:=charts[4]
	var sample:=chart.evaluator.evaluate(0.5,0.5)
	var exact:=Vector3(sample.position[0],sample.position[1],sample.position[2])
	var ray_origin:=Vector3(0,0,4)
	var direction:=Vector3(0,0,-1)
	var best: float=INF
	var n: int=8
	for face: Chart in charts.slice(0,6):
		for j in n:
			for i in n:
				var p: Array[Vector3]=[]
				for corner: Vector2i in [Vector2i(0,0),Vector2i(1,0),Vector2i(0,1),Vector2i(1,1)]:
					var s:=face.evaluator.evaluate(float(i+corner.x)/n,float(j+corner.y)/n)
					p.append(Vector3(s.position[0],s.position[1],s.position[2]))
				for tri: Array in [[0,1,2],[1,3,2]]:
					var hit: Variant=Geometry3D.ray_intersects_triangle(ray_origin,direction,p[tri[0]],p[tri[1]],p[tri[2]])
					if hit is Vector3:
						best=minf(best,ray_origin.distance_to(hit))
	var error: float=absf(best-ray_origin.distance_to(exact))
	check(error<0.001,"independent proxy ray")
	var degenerate: Array=[]
	for i in 16:
		degenerate.append([float(i%4),0,0])
	check(XYZ.create(degenerate).evaluate(0.5,0.5).normal.is_empty(),"degenerate guard")
	return {"proxy_grid":n,"proxy_triangles":6*2*n*n,"center_ray_distance_error":error,"analytic_hit":[exact.x,exact.y,exact.z]}
