extends SceneTree

const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Terrain = preload("res://addons/bezier_splatting/runtime/terrain_node.gd")
const Queries = preload("res://addons/bezier_splatting/geometry/terrain_queries.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const TERRAIN_LAYER: int = 8
const CAPSULE_HEIGHT: float = 1.55
const BALL_RADIUS: float = 0.34

var output: String
var graphical: bool
var report: Dictionary = {}
var failures: Array[String] = []
var camera: Camera3D


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	graphical = DisplayServer.get_name() != "headless"
	if graphical:
		setup_display()
	else:
		setup_camera()
	check_analytical_rays()
	var rolling := imported_asset("rolling", false, false)
	var terrain := add_terrain(rolling, 0.5)
	await ticks(5)
	check(terrain.collision_stats().get("chunks",0) == 4, "four native chunks published")
	check(terrain.contains_geometry(-8,-8) and terrain.contains_geometry(8,8), "closed authored bounds")
	check(not terrain.contains_geometry(8.001,0) and not terrain.contains_geometry(NAN,0), "outside and nonfinite bounds")
	check(terrain.sample_geometry(9,0) == null and terrain.sample_world_column(9,0) == null, "outside misses")
	var edge := terrain.sample_geometry(0,0)
	check(edge != null and edge.uv == Vector2.ZERO, "exact boundary uses positive chart")
	report.rolling = await interpolation(terrain)
	report.gameplay = await gameplay(terrain)
	report.edit = await check_edit(terrain)
	terrain.free()
	var cliff := add_terrain(imported_asset("cliff", true, false), 1.0)
	report.cliff = {}
	for spacing: float in [1.0, 0.5, 0.25]:
		cliff.collision_spacing = spacing
		await ticks(4)
		report.cliff[str(spacing)] = await interpolation(cliff)
	var crossing := cliff.intersect_segment(Vector3(-10,1.8,0.29),Vector3(10,1.8,0.29))
	check(crossing != null and absf(crossing.position.x+1.0)<0.01, "cliff pick crosses chart intervals from outside")
	report.cliff_crossing_x = crossing.position.x if crossing else 0.0
	check(report.cliff["0.25"].max_height < report.cliff["1.0"].max_height, "finer proxy reduces cliff height error")
	check(report.cliff["0.25"].rms_slope < report.cliff["1.0"].rms_slope, "finer proxy improves slope error")
	if graphical:
		camera.position = Vector3(10,10,15)
		camera.look_at(Vector3(0,1,0))
		await capture("cliff")
	cliff.free()
	report.transformed = await check_transform()
	report.engine = Engine.get_version_info().string
	report.physics_backend = ProjectSettings.get_setting("physics/3d/physics_engine")
	report.physics_ticks = Engine.physics_ticks_per_second
	report.failures = failures
	write(output.path_join("report.json"), JSON.stringify(report, "\t"))
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)


func imported_asset(label: String, cliff: bool, edited: bool, portable: bool = false) -> BezierTerrainAsset:
	var patches: Array[Dictionary] = []
	for z in 8:
		for x in 8:
			var origin := Vector2(-8+2*x, -8+2*z)
			var hs := cubic_profile(origin.x, cliff)
			var heights: Array[float] = []
			for j in 4:
				var q := origin.y
				# Bernstein coefficients of 0.018 * (q + 2v)^2.
				var side := 0.018 * (q*q + 4.0*q*j/3.0 + 4.0*j*(j-1)/6.0)
				for i in 4:
					heights.append(hs[i] + side + (0.9 if edited and x==6 and z==6 and i==1 and j==1 else 0.0))
			patches.append({"origin":[origin.x,origin.y],"heights":heights})
	var data := {"format":"bezier-terrain-v1","worldSize":16,"patchSize":2,"origin":[-8,-8],"waterLevel":-2,
		"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch","patches":patches}
	if portable:
		var converted := Contract.new().from_legacy(data)
		check(converted.ok(), "compile portable fixture")
		data = converted.data
		data.scene.metersPerUnit = 0.5
		data.scene.instances[0].transform.translation = [4.0,1.0,-6.0]
	var path := output.path_join(label + ".json")
	write(path, JSON.stringify(data, "", true, true))
	var imported := Import.read_file(path)
	check(imported.ok(), "import physics fixture " + imported.diagnostic())
	return imported.asset


func cubic_profile(x: float, cliff: bool) -> PackedFloat64Array:
	if cliff:
		if x < -2.0:
			return PackedFloat64Array([0,0,0,0])
		if x == -2.0:
			return PackedFloat64Array([0,0,3.6,3.6])
		return PackedFloat64Array([3.6,3.6,3.6,3.6])
	var x1 := x + 2
	var a := 0.28*sin(x*0.75) + x*0.010
	var b := 0.28*sin(x1*0.75) + x1*0.010
	return PackedFloat64Array([a, a+(0.21*cos(x*0.75)+0.010)*2.0/3.0,
		b-(0.21*cos(x1*0.75)+0.010)*2.0/3.0, b])


func add_terrain(asset: BezierTerrainAsset, spacing: float) -> Terrain:
	var terrain := Terrain.new()
	terrain.asset = asset
	terrain.collision_enabled = true
	terrain.collision_layer = TERRAIN_LAYER
	terrain.collision_spacing = spacing
	terrain.density = 8
	terrain.adaptive_lod = true
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.33,0.48,0.24)
	terrain.material_override = material
	root.add_child(terrain)
	return terrain


func check_analytical_rays() -> void:
	var multiple := profile_grid(PackedFloat64Array([-0.08,0.14,-0.14,0.08]))
	var identity := Transform3D.IDENTITY
	var from := Vector3(0,0,0.25)
	var end := Vector3(1,0,0.75)
	var forward := Queries.segment(multiple, identity, from, end)
	var reverse := Queries.segment(multiple, identity, end, from)
	check(forward != null and absf(forward.fraction-0.2)<1e-6, "nearest of three roots")
	check(reverse != null and absf(reverse.position.x-0.8)<1e-6, "reverse segment chooses other nearest root")
	var tangent := profile_grid(PackedFloat64Array([0.25,-1.0/12.0,-1.0/12.0,0.25]))
	var touch := Queries.segment(tangent, identity, from, end)
	check(touch != null and absf(touch.fraction-0.5)<1e-6, "even multiplicity tangent root")
	check(Queries.segment(tangent, identity, from-Vector3.UP*0.02, end-Vector3.UP*0.02)==null, "near tangency miss")
	var zero := profile_grid(PackedFloat64Array([0,0,0,0]))
	var coplanar := Queries.segment(zero, identity, Vector3(-1,0,0.5), Vector3(2,0,0.5))
	check(coplanar != null and absf(coplanar.fraction-1.0/3.0)<1e-6, "clipped coincident interval")
	var back := Queries.segment(tangent, identity, Vector3(0.5,-2,0.5), Vector3(0.5,2,0.5))
	check(back != null and absf(back.position.y)<1e-6, "vertical back-side analytic hit")
	check(Queries.segment(tangent, identity, Vector3(1.1,4,0.5), Vector3(1.1,-4,0.5))==null,
		"parallel outside chart")
	var sextic := profile_grid(root_controls(0.15,0.4,0.7), root_controls(0.2,0.65,0.85))
	var diagonal := Queries.segment(sextic, identity, Vector3.ZERO, Vector3(1,0,1))
	var reverse_diagonal := Queries.segment(sextic, identity, Vector3(1,0,1), Vector3.ZERO)
	check(diagonal != null and absf(diagonal.fraction-0.15)<1e-5, "first of six oblique roots")
	check(reverse_diagonal != null and absf(reverse_diagonal.position.x-0.85)<1e-5, "last of six oblique roots")
	report.roots = {"near":forward.fraction if forward else -1.0,
		"reverse_x":reverse.position.x if reverse else -1.0,"tangent":touch.fraction if touch else -1.0,
		"sextic_first":diagonal.fraction if diagonal else -1.0,
		"sextic_last":reverse_diagonal.position.x if reverse_diagonal else -1.0}


func root_controls(a: float, b: float, c: float) -> PackedFloat64Array:
	var p := -a*b*c
	var q := a*b+a*c+b*c
	var r := -a-b-c
	return PackedFloat64Array([p,p+q/3.0,p+2.0*q/3.0+r/3.0,p+q+r+1.0])


func profile_grid(profile: PackedFloat64Array, other: PackedFloat64Array = PackedFloat64Array([1,1,1,1])) -> Grid:
	var heights: Array[float] = []
	for y in other:
		for x in profile:
			heights.append(x*y)
	return Grid.create({"kind":"heightfield","origin":[0,0],"patchSize":1,
		"columns":1,"rows":1,"patches":[{"id":"polynomial","heights":heights}]})


func interpolation(terrain: Terrain) -> Dictionary:
	var sum_height := 0.0
	var sum_slope := 0.0
	var max_height := 0.0
	var max_slope := 0.0
	var residual := 0.0
	var count := 0
	var misses := 0
	await physics_frame
	for j in 11:
		for i in 73:
			var x := -7.75 + i*15.45/73.0
			var z := -7.71 + j*15.42/11.0
			var proxy := physics_pick(Vector3(x,8,z),Vector3(x,-5,z))
			var exact := terrain.sample_world_column(x,z)
			if proxy.is_empty() or exact == null:
				misses += 1
				continue
			var error := absf(exact.position.y-proxy.position.y)
			var slope := rad_to_deg(acos(clampf(exact.normal.dot(proxy.normal),-1,1)))
			sum_height += error*error
			sum_slope += slope*slope
			max_height = maxf(max_height,error)
			max_slope = maxf(max_slope,slope)
			residual = maxf(residual,exact.height_residual)
			count += 1
	check(misses==0, "between-sample native ray coverage at spacing " + str(terrain.collision_spacing))
	check(residual<1e-6, "analytic height residual")
	return {"samples":count,"misses":misses,"rms_height":sqrt(sum_height/maxi(count,1)),
		"max_height":max_height,"rms_slope":sqrt(sum_slope/maxi(count,1)),"max_slope":max_slope,
		"max_analytic_residual":residual,"proxy":terrain.collision_stats()}


func gameplay(terrain: Terrain) -> Dictionary:
	var walker := CharacterBody3D.new()
	walker.floor_snap_length = 0.22
	walker.collision_layer = 2
	walker.collision_mask = TERRAIN_LAYER
	var capsule := CapsuleShape3D.new()
	capsule.height = CAPSULE_HEIGHT
	capsule.radius = 0.34
	body_shape(walker, capsule)
	walker.position = terrain.sample_geometry(-4.6,-1.0).position + Vector3.UP*1.1
	root.add_child(walker)

	var roller := RigidBody3D.new()
	roller.collision_layer = 4
	roller.collision_mask = TERRAIN_LAYER
	roller.continuous_cd = true
	roller.can_sleep = false
	var round_shape := SphereShape3D.new()
	round_shape.radius = BALL_RADIUS
	body_shape(roller, round_shape)
	roller.position = terrain.sample_geometry(-4.4,1.1).position + Vector3.UP*0.6
	roller.physics_material_override = PhysicsMaterial.new()
	roller.physics_material_override.friction = 0.4
	root.add_child(roller)
	roller.linear_velocity = Vector3(2.4,0,0)
	var rest := RigidBody3D.new()
	rest.collision_layer = 4
	rest.collision_mask = TERRAIN_LAYER
	rest.physics_material_override = PhysicsMaterial.new()
	rest.physics_material_override.friction = 1.0
	var box := BoxShape3D.new()
	box.size = Vector3(0.45,0.45,0.45)
	body_shape(rest, box)
	rest.position = terrain.sample_geometry(0,-2.4).position + Vector3.UP*0.48
	root.add_child(rest)
	if graphical:
		var c := CapsuleMesh.new()
		c.radius = capsule.radius
		c.height = capsule.height
		visual(walker,c,Color(0.14,0.55,0.92))
		var s := SphereMesh.new()
		s.radius = BALL_RADIUS
		s.height = BALL_RADIUS*2
		visual(roller,s,Color(0.94,0.51,0.16))
		var cube := BoxMesh.new()
		cube.size = box.size
		visual(rest,cube,Color(0.73,0.53,0.34))

	var worst_walk := 0.0
	var worst_roll := 0.0
	var airborne := 0
	var rotation := 0.0
	var captured := false
	var latest := {}
	var rest_start := Vector3.ZERO
	for i in 248:
		await physics_frame
		if roller.position.x < 3.5:
			# A bounded drive keeps the freely rotating sphere rolling uphill.
			roller.apply_central_force(Vector3(clampf((2.3-roller.linear_velocity.x)*3.0+0.7,0,4),0,0))
		walker.velocity.x = 0.0 if i < 24 else 2.55
		walker.velocity.y -= 9.8 / Engine.physics_ticks_per_second
		walker.move_and_slide()
		if i < 24:
			continue
		if i==120:
			rest_start = rest.position
		var foot := terrain.sample_world_column(walker.position.x, walker.position.z)
		var ground := terrain.sample_world_column(roller.position.x, roller.position.z)
		if foot == null or ground == null:
			check(false, "body left the test course")
			break
		worst_walk = maxf(worst_walk,absf(walker.position.y-foot.position.y-CAPSULE_HEIGHT*0.5))
		worst_roll = maxf(worst_roll,absf(roller.position.y-ground.position.y-BALL_RADIUS))
		airborne += int(not walker.is_on_floor())
		rotation = maxf(rotation,roller.angular_velocity.length())
		if graphical:
			camera.position = Vector3(walker.position.x+3.1,4.3,7.4)
			camera.look_at(Vector3(walker.position.x-0.6,0,0))
		if walker.position.x > 0.12 and not captured:
			captured = true
			latest = {"walker_x":walker.position.x,"roller_x":roller.position.x}
			if graphical:
				await capture("character-seam")
	check(walker.position.x>3.8 and airborne==0 and worst_walk<0.08, "character walks grounded across chunk and patch seams")
	check(roller.position.x>0.5 and rotation>1.0 and worst_roll<0.08, "rigid sphere rolls grounded across seams")
	var rest_drift := rest.position.distance_to(rest_start)
	check(rest_drift<0.02 and rest.linear_velocity.length()<0.05, "rigid box rests on a chunk seam")
	if graphical:
		await capture("gameplay-end")
	var result := {"walker_end_x":walker.position.x,"rigid_end_x":roller.position.x,"character_airborne_ticks":airborne,
		"character_max_vertical_offset":worst_walk,"rigid_max_vertical_offset":worst_roll,
		"rigid_max_angular_speed":rotation,"rigid_rest_drift":rest_drift,"seam_frame":latest}
	walker.free()
	roller.free()
	rest.free()
	return result


func check_edit(terrain: Terrain) -> Dictionary:
	await ticks(2)
	var original := terrain.collision_stats()
	var untouched: CollisionShape3D = terrain.get_node("TerrainCollision/TerrainCollision_0_0").get_child(0)
	var original_shape := untouched.shape.get_instance_id()
	var edited_point := Vector3(4.6,7,4.6)
	var before := physics_pick(edited_point,edited_point-Vector3.UP*12)
	var render_before: int = terrain.rendering_counts().get("cells",0)
	terrain.projected_lod = false
	terrain.density = 24
	await ticks(4)
	var render_after: int = terrain.rendering_counts().get("cells",0)
	check(render_before>0 and render_after>render_before, "camera render density changes independently")
	check(terrain.collision_stats().revision==original.revision, "render LOD does not change collision revision")
	terrain.asset = imported_asset("rolling-edited", false, true)
	await ticks(4)
	var changed := terrain.collision_stats()
	var after := physics_pick(edited_point,edited_point-Vector3.UP*12)
	var exact := terrain.sample_world_column(edited_point.x,edited_point.z)
	check(changed.rebuilt_chunks==1 and changed.revision==original.revision+1, "control edit publishes only one dirty chunk")
	check(untouched.shape.get_instance_id()==original_shape, "unaffected chunk keeps the same shape")
	check(not before.is_empty() and not after.is_empty() and after.position.y>before.position.y+0.05,
		"edited proxy changes native hit")
	check(exact != null and after.get("position", Vector3.INF).distance_to(exact.position)<0.05,
		"edited proxy matches the revised continuous surface")
	terrain.collision_spacing = 0.025
	await ticks(4)
	var rejected := terrain.collision_stats()
	check(rejected.status=="spacing_subdivision_limit" and rejected.revision==changed.revision,
		"over-limit build retains active revision")
	check(not physics_pick(edited_point,edited_point-Vector3.UP*12).is_empty(), "invalid rebuild leaves collision active")
	terrain.collision_enabled = false
	await ticks(4)
	check(terrain.collision_stats().chunks==0 and physics_pick(edited_point,edited_point-Vector3.UP*12).is_empty(),
		"disabling removes all native shapes")
	check(terrain.sample_world_column(edited_point.x, edited_point.z)!=null, "queries survive collision disable")
	return {"initial":original,"published":changed,"rejected":rejected,"disabled":terrain.collision_stats(),
		"render_cells_before":render_before,"render_cells_after":render_after}


func check_transform() -> Dictionary:
	var terrain := add_terrain(imported_asset("transformed",false,false,true),0.25)
	terrain.placement_id = "terrain-placement"
	terrain.transform = Transform3D(Basis(Vector3(-1.2,-0.14,0.1),Vector3(0.17,1.4,0.05),Vector3(0.12,0.04,0.85)),
		Vector3(3,2,-4))
	await ticks(5)
	var transform := terrain.geometry_to_world()
	var exact := terrain.sample_geometry(1.31,0.61)
	var direct := terrain.sample_world(exact.position + transform.basis.y*2)
	var a := transform * Vector3(1.31,7,0.61)
	var b := transform * Vector3(1.31,-7,0.61)
	var hit := terrain.intersect_ray(a,b-a,a.distance_to(b))
	await physics_frame
	var proxy := physics_pick(a,b)
	var error := proxy.get("position",Vector3.INF).distance_to(exact.position) as float
	check(exact.patch_id==direct.patch_id and exact.position.distance_to(direct.position)<0.00002,
		"affine world point conversion and source unit placement")
	check(hit != null and hit.position.distance_to(exact.position)<0.00002, "affine ray returns analytic point")
	check(hit != null and hit.normal.dot(exact.normal)>0.99999, "inverse transpose normal")
	check(error<0.035 and exact.normal.dot(proxy.get("normal",Vector3.ZERO))>0.96,"native affine proxy and reflected winding")
	var vertical := terrain.sample_world_column(exact.position.x, exact.position.z)
	check(vertical != null and vertical.position.distance_to(exact.position)<0.0001, "tilted world column")
	check(not Queries.transform_supported(Transform3D(Basis.from_scale(Vector3(1,0,1)),Vector3.ZERO)), "singular transform rejected")
	var initial := terrain.collision_stats()
	terrain.position += Vector3(0,3,0)
	await ticks(5)
	check(terrain.collision_stats().rebuilt_chunks==0 and terrain.collision_stats().revision==initial.revision+1,
		"translation repositions without rebuilding shapes")
	var translated := physics_pick(a+Vector3.UP*3,b+Vector3.UP*3)
	check(not translated.is_empty() and translated.position.distance_to(proxy.get("position", Vector3.INF)+Vector3.UP*3)<0.0001,
		"translated native hit tracks the terrain")
	var result := {"native_error":error,"initial":initial,"translated":terrain.collision_stats()}
	terrain.free()
	return result


func physics_pick(start: Vector3, end: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(start,end,TERRAIN_LAYER)
	query.hit_back_faces = false
	return root.world_3d.direct_space_state.intersect_ray(query)


func ticks(count: int) -> void:
	for i in count:
		await physics_frame


func body_shape(body: CollisionObject3D, shape: Shape3D) -> void:
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)


func visual(body: Node3D, mesh: Mesh, color: Color) -> void:
	var instance := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	instance.material_override = material
	instance.mesh = mesh
	body.add_child(instance)


func setup_display() -> void:
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.10,0.15,0.22)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color(0.90,0.93,1.0)
	environment.environment.ambient_light_energy = 0.48
	root.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-53,-28,0)
	sun.shadow_enabled = true
	root.add_child(sun)
	setup_camera()


func setup_camera() -> void:
	camera = Camera3D.new()
	camera.position = Vector3(1,6,10)
	root.add_child(camera)
	camera.look_at(Vector3.ZERO)
	camera.make_current()


func capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image.save_png(output.path_join(name+".png"))==OK, "save native frame " + name)


func write(path: String, content: String) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(content)
	file.close()


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
