extends SceneTree
const Plan=preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const WorldExplorer=preload("res://addons/bezier_splatting/rendering/world_explorer_plan.gd")
const LOD=preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const Job=preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Grid=preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Scalar=preload("res://addons/bezier_splatting/geometry/bicubic.gd")
var failures: Array[String]=[]
var report: Dictionary={}
var witnesses: int=0
var camera: Camera3D

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,message: String) -> void:
	if not ok:
		failures.append(message)

func run() -> void:
	var viewport:=SubViewport.new()
	viewport.size=Vector2i(480,320)
	viewport.own_world_3d=true
	root.add_child(viewport)
	camera=Camera3D.new()
	camera.near=0.2
	camera.far=1000
	camera.fov=55
	viewport.add_child(camera)
	camera.current=true
	await process_frame
	var cases: Array[Dictionary]=[]
	for size: int in Job.WORLD_SIZES:
		var n: int=96 if size==384 else 12
		var job:=Job.new(Job.VERSION,{"preset":"ridges","seed":312,"relief":2.0,
			"scale":0.55,"detail":1.0,"size":size,"grid":n},"grass")
		job.advance(1000)
		var grid: Grid=Grid.create(job.geometry())
		var terrain:=LOD.new()
		check(terrain.configure(grid,Vector2(-size/2.0,-size/2.0),float(size)/n,Vector2i(n,n),Color.WHITE,1,0),"configure")
		var planner:=terrain._plan
		# A nonuniform reflected basis, shear, and a translation exercise transformed hulls.
		var transform:=Transform3D(Basis(Vector3(-0.8,0,0.1),Vector3(0.1,1.2,0),Vector3(0.2,0,0.9)),Vector3(3,1,2))
		var budget:=n*n*4
		var constrained:=planner.plan(camera,transform,Vector2(480,320),4,32,0.35,true,false,false,budget)
		check(constrained.stats.cells==budget and constrained.stats.effective_min==2,"budget reduces minimum uniformly")
		check(constrained.stats.submitted_patches==n*n,"minimum retains every chart")
		for projection: int in [Camera3D.PROJECTION_PERSPECTIVE,Camera3D.PROJECTION_ORTHOGONAL]:
			camera.projection=projection
			camera.size=18
			camera.position=Vector3(4,7,10)
			camera.look_at(Vector3(-3,0,-6))
			var size_px:=Vector2(480,320)
			var plan:=planner.plan(camera,transform,size_px,4,32,0.35,true,true,false,Plan.MAX_CELLS)
			var visible: Dictionary={}
			var last: float=-INF
			for entry: Plan.Candidate in plan.candidates:
				visible[entry.chart.index]=true
				check(entry.depth>=last-0.0001,"near ordering")
				last=entry.depth
				check(entry.resolution>=4 and entry.resolution<=32,"density range")
			check(plan.stats.cells<=Plan.MAX_CELLS,"budget")
			# Test a representative actual surface point and every tangent corner at n=4
			# for each rejected chart. Any point inside all six planes would expose a false cull.
			var planes:=camera.get_frustum()
			for index in n*n:
				if visible.has(index):
					continue
				var patch: Scalar=grid.patch_at(index)
				var origin:=terrain._records[index].origin
				var step: float=float(size)/n
				for center: Vector2 in [Vector2(0.125,0.125),Vector2(0.875,0.875),Vector2(0.375,0.625)]:
					var jet:=patch.evaluate(center.x,center.y)
					for corner: Vector2 in [Vector2(-1,-1),Vector2(-1,1),Vector2(1,-1),Vector2(1,1)]:
						var uv: Vector2=(center+corner*0.2).clamp(Vector2.ZERO,Vector2.ONE)
						var height: float=jet.value+jet.du*(uv.x-center.x)+jet.dv*(uv.y-center.y)
						if uv.x==0 or uv.x==1 or uv.y==0 or uv.y==1:
							height=patch.evaluate(uv.x,uv.y).value
						var point: Vector3=transform*(origin+Vector3(uv.x*step,height,uv.y*step))
						var inside: bool=true
						for plane: Plane in planes:
							if plane.distance_to(point)>0.0001:
								inside=false
								break
						check(not inside,"rejected carrier vertex inside frustum")
						witnesses+=1
			var repeated:=planner.plan(camera,transform,size_px,4,32,0.35,true,true,false,Plan.MAX_CELLS)
			check(repeated.stats.changed_lod==0,"stationary hysteresis")
			cases.append({"size":size,"grid":n,"projection":projection,"visible":plan.stats.visible_patches,"cells":plan.stats.cells})
		terrain.free()
	# Simple synthetic near-plane and exact side-plane witnesses.
	camera.projection=Camera3D.PROJECTION_PERSPECTIVE
	camera.position=Vector3.ZERO
	camera.rotation=Vector3.ZERO
	var planes:=camera.get_frustum()
	check(not Plan.outside(AABB(Vector3(-0.1,-0.1,-0.3),Vector3(0.2,0.2,0.2)),planes),"near-plane intersection")
	check(Plan.outside(AABB(Vector3(100,100,-2),Vector3.ONE),planes),"outside plane")
	var low:=Plan.projected_scale(camera,Vector2(480,320),10)
	var high:=Plan.projected_scale(camera,Vector2(960,640),10)
	check(is_equal_approx(high,low*2),"framebuffer sensitivity")
	check(is_equal_approx(Plan.stretch_bound(Basis.IDENTITY),1.0),"orthogonal unit transform preserves the projected error scale")
	check_dense_reuse()
	check_reflection_plane()
	check_world_explorer()
	check_edge_updates(viewport)
	report={"cases":cases,"rejected_carrier_vertices":witnesses,"failures":failures}
	var file:=FileAccess.open(OS.get_cmdline_user_args()[0],FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func check_world_explorer() -> void:
	var chunk := Plan.Chunk.new()
	for index: int in [2, 0, 1]:
		var chart := Plan.Chart.new()
		chart.index = index
		var center := Vector3(float(index)-1.0, 0.0, -80.0 if index == 1 else -12.0)
		chart.bounds = AABB(center-Vector3(1.0,0.1,1.0),Vector3(2.0,0.2,2.0))
		chart.curvature = 0.5
		chunk.charts.append(chart)
	var planner := WorldExplorer.new()
	planner.rebuild([chunk], 3)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.position = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	camera.fov = rad_to_deg(0.87)
	var framebuffer := Vector2(2720,1796)
	var actual := planner.plan(camera, Transform3D.IDENTITY, framebuffer,32,0.35,true,true,Vector4.ZERO)
	check(actual.status == "active" and actual.order == [2,0,1], "v9 radial priority and stable traversal tie order")
	check(actual.selection == PackedInt32Array([16,8,16]), "v9 quantization and minimum")
	var clipped := planner.plan(camera, Transform3D.IDENTITY, framebuffer,32,0.35,true,true,Vector4(0,1,0,-0.15))
	check(clipped.order.is_empty(), "v9 mirror plane rejects wholly dry chart bounds")
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	var unsupported := planner.plan(camera, Transform3D.IDENTITY, framebuffer,32,0.35,true,true,Vector4.ZERO)
	check(unsupported.status != "active", "v9 reports unsupported orthographic density")


func check_dense_reuse() -> void:
	var dense := Plan.new()
	var reference := Plan.new()
	for planner in [dense, reference]:
		for group in 8:
			var chunk := Plan.Chunk.new()
			for slot in 24:
				var chart := Plan.Chart.new()
				chart.index = group*24+slot
				chart.bounds = AABB(Vector3(group*2.0-8.0,0.0,-slot*0.8),Vector3(2.0,0.4,0.8))
				chart.error = 0.01 + (slot % 5)*0.03
				chunk.charts.append(chart)
			planner.chunks.append(chunk)
		planner.chart_count = 192
	var reused := 0
	for step in 40:
		var close_view := step >= 15 and step < 30
		camera.position = Vector3(step*0.018, 3.0, 1.5) if close_view else Vector3(step*0.025, 18.0, 30.0)
		camera.look_at(Vector3(1.0,0.0,-8.0))
		camera.near = 0.2 + step*0.004
		var budget := 4200 if step in [10, 22, 32] else Plan.MAX_CELLS
		var expected := reference.plan(camera,Transform3D.IDENTITY,Vector2(2720,1796),4,32,0.35,true,true,true,budget)
		var actual := dense.plan(camera,Transform3D.IDENTITY,Vector2(2720,1796),4,32,0.35,true,true,true,budget,true)
		var expected_selection := PackedInt32Array()
		expected_selection.resize(reference.chart_count)
		for candidate: Plan.Candidate in expected.candidates:
			expected_selection[candidate.chart.index] = candidate.resolution if candidate.camera_visible else -candidate.resolution
		check(actual.selection == expected_selection, "dense reuse preserves visibility and density through camera or budget change")
		for key in ["cells", "visible_patches", "submitted_patches", "lod_min", "lod_max", "changed_lod"]:
			check(actual.stats[key] == expected.stats[key], "dense plan preserves " + key)
		reused += actual.stats.reused_chunks
	check(reused > 0, "moving dense path exercises conservative chunk reuse")

func check_reflection_plane() -> void:
	var planner := Plan.new()
	var chunk := Plan.Chunk.new()
	for index in 3:
		var chart := Plan.Chart.new()
		chart.index = index
		chart.bounds = AABB(Vector3(index-1,-4.0+index*2.0,-5.0),Vector3(1.0,0.25,1.0))
		chart.error = 0.1
		chunk.charts.append(chart)
	planner.chunks.append(chunk)
	planner.chart_count = chunk.charts.size()
	var normal := Vector3(0.0,1.0,0.25).normalized()
	planner.reflection_plane = Vector4(normal.x,normal.y,normal.z,0.0)
	var transform := Transform3D(Basis.IDENTITY, Vector3(0.0,2.0,0.0))
	var clipped := planner.plan(camera,transform,Vector2(480,320),4,32,0.35,true,false,true,1024,true)
	check(clipped.stats.clip_culled_patches == 2 and clipped.selection[0] == 0
		and clipped.selection[1] == 0 and clipped.selection[2] > 0, "reflection plane omits only fully clipped carriers")
	var moved := planner.plan(camera,transform.translated(Vector3.UP*4.0),Vector2(480,320),4,32,0.35,true,false,true,1024,true)
	check(moved.stats.clip_culled_patches == 0,"moving a reflected terrain invalidates its clip classification")
	planner.reflection_plane.w = 2.0
	var lowered := planner.plan(camera,transform,Vector2(480,320),4,32,0.35,true,false,true,1024,true)
	check(lowered.stats.clip_culled_patches == 1 and lowered.selection[1] > 0,"changing the reflection plane restores newly dry carriers")

func check_edge_updates(viewport: Viewport) -> void:
	var flat: Array[float] = []
	flat.resize(16)
	flat.fill(0.0)
	var raised := flat.duplicate()
	raised[0] = 1.0
	camera.position = Vector3(2, 4, 5)
	camera.look_at(Vector3(1, 0, 0.5))
	for continuous: bool in [true, false]:
		var grid: Grid = Grid.create({"kind":"heightfield", "origin":[0,0], "patchSize":1,
			"columns":2, "rows":1, "patches":[{"id":"left","heights":flat},
				{"id":"right","heights":flat if continuous else raised}]})
		var terrain := LOD.new()
		terrain.configure(grid, Vector2.ZERO, 1, Vector2i(2,1), Color.WHITE, 1, 0)
		terrain.minimum = 1
		terrain.maximum = 7
		terrain.adaptive = false
		terrain.cull = false
		terrain.budget = 58
		viewport.add_child(terrain)
		terrain.update_view(camera, Vector2(480,320))
		var left: ShaderMaterial = terrain._active[0].material_override
		var right: ShaderMaterial = terrain._active[1].material_override
		var left_density: int = left.get_shader_parameter("resolution")
		var right_density: int = right.get_shader_parameter("resolution")
		check(mini(left_density,right_density)==3 and maxi(left_density,right_density)==7,"nondivisible edge density")
		if continuous:
			check(left.get_shader_parameter("edge_density")==Vector4i(0,3,0,0),"shared left edge density")
			check(right.get_shader_parameter("edge_density")==Vector4i(3,0,0,0),"shared right edge density")
		else:
			check(terrain.counts().mixed_density_edges==0,"authored discontinuity remains independent")
		terrain.budget = 98
		terrain.update_view(camera, Vector2(480,320))
		if continuous:
			check(left.get_shader_parameter("edge_density")==Vector4i.ZERO,"left edge reset after transition")
			check(right.get_shader_parameter("edge_density")==Vector4i.ZERO,"right edge reset after transition")
		terrain.batch_submissions = true
		terrain.update_view(camera, Vector2(480,320))
		var batched := terrain.counts()
		if batched.grouped:
			check(batched.batch_submissions==1 and batched.patch_submissions==2,"equal density shares a native group")
			check(batched.coefficient_upload_bytes==2304 and batched.instance_upload_bytes==128,"bounded initial uploads")
			terrain.update_view(camera, Vector2(480,320))
			var repeated := terrain.counts()
			check(repeated.coefficient_upload_bytes==0 and repeated.instance_upload_bytes==0,"unchanged group keeps its payload")
			terrain.surface_options(1,0)
			terrain.update_view(camera, Vector2(480,320))
			check(not terrain.counts().grouped and terrain.counts().batch_submissions==2,"tangent mode restores patch reference")
		terrain.free()
