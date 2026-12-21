extends SceneTree

const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Terrain = preload("res://addons/bezier_splatting/runtime/terrain_node.gd")
const TERRAIN_LAYER: int = 1
const PROP_LAYER: int = 2
const CHARACTER_LAYER: int = 4
const DRY_EXCLUDED_LAYER: int = 8
const SCENE_LAYERS: int = TERRAIN_LAYER | PROP_LAYER | CHARACTER_LAYER
const DRY_WATER_DATUM: float = -0.5
const TARGET := Vector3(0, 1, 0)
const MAIN_POSE := Vector3(13, 9, 13)
const EAST_SUN := Vector3(10, 6, 5)
const WEST_SUN := Vector3(-10, 4, 4)

class Scene:
	var view: SubViewport
	var camera: Camera3D
	var sun: DirectionalLight3D
	var environment: Environment
	var terrain: Terrain
	var prop: MeshInstance3D
	var character: CharacterBody3D
	var character_mesh: MeshInstance3D

var output: String
var failures: Array[String] = []
var report: Dictionary = {}
var asset: BezierTerrainAsset


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	var fixture := output.path_join("lighting-fixture.json")
	write_fixture(fixture)
	var imported := Import.read_file(fixture)
	if not imported.ok():
		push_error(imported.diagnostic())
		quit(1)
		return
	asset = imported.asset
	var scene := make_scene(Vector2i(480,320))
	await frames(6)
	if "profile" in OS.get_cmdline_user_args():
		await profile_passes(scene)
		finish()
		return
	report.capabilities = scene.terrain.lighting_diagnostics(scene.sun)
	scene.sun.light_angular_distance = 0.2
	report.soft_shadow_request = scene.terrain.lighting_diagnostics(scene.sun)
	if report.capabilities.rendering_method != "forward_plus":
		check(report.soft_shadow_request.diagnostics.has("directional_pcss_requires_forward_plus"),
			"reports unavailable directional PCSS")
	scene.sun.light_angular_distance = 0
	report.adapter = RenderingServer.get_video_adapter_name()
	report.api = RenderingServer.get_video_adapter_api_version()
	report.framebuffer = [scene.view.size.x, scene.view.size.y]
	report.scene = await verify_scene(scene)
	report.off_camera = await verify_off_camera(scene)
	report.dry_mirror = await verify_dry_mirror()
	report.buffer_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	report.texture_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	finish()


func finish() -> void:
	report.failures = failures
	var file := FileAccess.open(output.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "	"))
	file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)


func profile_passes(scene: Scene) -> void:
	scene.sun.visible = false
	await profile_stage("ambient")
	scene.sun.visible = true
	scene.sun.shadow_enabled = false
	await profile_stage("direct")
	scene.sun.shadow_enabled = true
	await profile_stage("shadowed")
	scene.view.free()
	var mirror := make_scene(Vector2i(400,300))
	aim(mirror, MAIN_POSE.bounce(Vector3.BACK), TARGET)
	await profile_stage("dry_mirror")
	report.profile = "Native render.log contains engine GPU timestamps between the stage markers."


func profile_stage(name: String) -> void:
	await create_timer(1.2).timeout
	print("BEGIN LIGHTING PROFILE ", name)
	await create_timer(2.3).timeout
	print("END LIGHTING PROFILE ", name)


func write_fixture(path: String) -> void:
	var profiles := [[0.0,0.0,3.2,3.2], [3.2,3.2,0.0,0.0], [0.0,0.0,0.45,0.45]]
	var patches: Array[Dictionary] = []
	for z in 3:
		for x in 3:
			var origin := Vector2(-6+4*x, -6+4*z)
			var heights: Array[float] = []
			for v in 4:
				for u in 4:
					heights.append(profiles[x][u] + 0.12 * (origin.y + 4.0*v/3.0))
			patches.append({"origin":[origin.x,origin.y], "heights":heights})
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"format":"bezier-terrain-v1", "worldSize":12, "patchSize":4,
		"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch",
		"origin":[-6,-6], "waterLevel":DRY_WATER_DATUM, "patches":patches}, "", true, true))
	file.close()


func make_scene(size: Vector2i) -> Scene:
	var scene := Scene.new()
	scene.view = SubViewport.new()
	scene.view.size = size
	scene.view.own_world_3d = true
	scene.view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(scene.view)
	RenderingServer.viewport_set_measure_render_time(scene.view.get_viewport_rid(), true)

	var world := WorldEnvironment.new()
	scene.environment = Environment.new()
	scene.environment.background_mode = Environment.BG_SKY
	var atmosphere := ProceduralSkyMaterial.new()
	atmosphere.sky_top_color = Color(0.17,0.31,0.52)
	atmosphere.sky_horizon_color = Color(0.68,0.76,0.83)
	atmosphere.ground_bottom_color = Color(0.12,0.19,0.28)
	atmosphere.ground_horizon_color = atmosphere.sky_horizon_color
	scene.environment.sky = Sky.new()
	scene.environment.sky.sky_material = atmosphere
	scene.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	scene.environment.ambient_light_sky_contribution = 0.0
	scene.environment.ambient_light_color = Color(0.74,0.83,1.0)
	scene.environment.ambient_light_energy = 0.32
	world.environment = scene.environment
	scene.view.add_child(world)

	scene.sun = DirectionalLight3D.new()
	scene.sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	scene.sun.light_cull_mask = SCENE_LAYERS
	scene.sun.shadow_caster_mask = SCENE_LAYERS
	scene.sun.shadow_enabled = true
	scene.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	scene.sun.directional_shadow_max_distance = 44
	scene.sun.shadow_bias = 0.06
	scene.sun.shadow_normal_bias = 0.65
	scene.view.add_child(scene.sun)
	aim_sun(scene, EAST_SUN)

	scene.camera = Camera3D.new()
	scene.camera.fov = 45.0
	scene.camera.near = 0.15
	scene.camera.far = 100
	scene.camera.cull_mask = SCENE_LAYERS
	scene.view.add_child(scene.camera)
	scene.camera.make_current()
	aim(scene, MAIN_POSE, TARGET)

	scene.terrain = Terrain.new()
	scene.terrain.asset = asset
	scene.terrain.scale = Vector3(1.15, 1.2, 0.85)
	scene.terrain.material_override = material(Color(0.34,0.49,0.26))
	scene.terrain.render_layers = TERRAIN_LAYER
	scene.terrain.adaptive_lod = true
	scene.terrain.preserve_shadow_casters = true
	scene.terrain.minimum_density = 12
	scene.terrain.density = 24
	scene.view.add_child(scene.terrain)

	var box := BoxMesh.new()
	box.size = Vector3(1.25, 1.55, 1.15)
	scene.prop = mesh(box, Color(0.80,0.38,0.15), PROP_LAYER)
	scene.view.add_child(scene.prop)
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.43
	capsule.height = 1.8
	scene.character = CharacterBody3D.new()
	scene.character_mesh = mesh(capsule, Color(0.10,0.49,0.84), CHARACTER_LAYER)
	var collision := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = capsule.radius
	shape.height = capsule.height
	collision.shape = shape
	scene.character.add_child(collision)
	scene.character.add_child(scene.character_mesh)
	scene.view.add_child(scene.character)
	place_objects(scene, 0.0)
	return scene


func material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = color
	surface.roughness = 0.86
	if unshaded:
		surface.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return surface


func mesh(shape: Mesh, color: Color, layer: int, unshaded: bool = false) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = shape
	instance.material_override = material(color, unshaded)
	instance.layers = layer
	return instance


func place_objects(scene: Scene, offset: float) -> void:
	var evaluator := asset.create_evaluator()
	var prop_uv := Vector2(2.2 - offset * 0.25, -2.1 + offset)
	var char_uv := Vector2(2.5 + offset, 1.55 - offset * 0.6)
	var prop_height := evaluator.query(prop_uv.x, prop_uv.y).height
	var char_height := evaluator.query(char_uv.x, char_uv.y).height
	scene.prop.position = scene.terrain.to_global(Vector3(prop_uv.x, prop_height, prop_uv.y)) + Vector3.UP*0.44
	scene.prop.rotation.y = 0.32 + offset * 0.4
	scene.character.position = scene.terrain.to_global(Vector3(char_uv.x, char_height, char_uv.y)) + Vector3.UP*0.64


func aim(scene: Scene, position: Vector3, target: Vector3) -> void:
	scene.camera.position = position
	scene.camera.look_at(target)


func aim_sun(scene: Scene, position: Vector3) -> void:
	scene.sun.look_at_from_position(position, Vector3.ZERO)


func verify_scene(scene: Scene) -> Dictionary:
	var results := {}
	var combined := await capture(scene.view, "main")
	results.terrain = scene.terrain.rendering_counts()
	var full_timing := await timing(scene.view)
	var masks := await mask_capture(scene, "depth-groups", SCENE_LAYERS)
	var ground_only := await mask_capture(scene, "", TERRAIN_LAYER)
	var actors_only := await mask_capture(scene, "", PROP_LAYER | CHARACTER_LAYER)
	results.occlusion = occlusion(masks, ground_only, actors_only)
	for role: String in ["prop", "character"]:
		var witnesses: Dictionary = results.occlusion[role]
		check(witnesses.mesh_front>20 and witnesses.terrain_front>5, role + " depth in both directions")

	scene.sun.shadow_caster_mask = PROP_LAYER
	var prop_shadow := await capture(scene.view, "prop-casts")
	scene.sun.shadow_caster_mask = CHARACTER_LAYER
	var character_shadow := await capture(scene.view, "character-casts")
	scene.sun.shadow_enabled = false
	var lit_only := await capture(scene.view, "direct-only")
	var light_timing := await timing(scene.view)
	results.prop_on_terrain = darkened(lit_only, prop_shadow, masks, 1)
	results.character_on_terrain = darkened(lit_only, character_shadow, masks, 1)
	check(results.prop_on_terrain>15 and results.character_on_terrain>15, "both native actors cast onto terrain")

	scene.sun.visible = false
	var ambient_only := await capture(scene.view, "ambient-only")
	var ambient_timing := await timing(scene.view)
	results.directional = changed(lit_only, ambient_only, masks)
	scene.sun.visible = true
	scene.sun.light_cull_mask = PROP_LAYER | CHARACTER_LAYER
	var excluded := await capture(scene.view, "terrain-direct-mask-off")
	results.direct_mask = changed(lit_only, excluded, masks)
	check(results.directional.terrain>1000 and results.directional.prop>20
		and results.directional.character>20, "directional sun lights all three participants")
	check(results.direct_mask.terrain>1000 and results.direct_mask.prop<5
		and results.direct_mask.character<5, "direct mask excludes terrain only")
	scene.sun.light_cull_mask = SCENE_LAYERS
	results.timings = {"ambient":ambient_timing, "direct":light_timing, "shadowed":full_timing}
	results.matched_geometry = await compare_geometry(scene)

	aim_sun(scene, WEST_SUN)
	scene.sun.shadow_enabled = true
	scene.sun.shadow_caster_mask = TERRAIN_LAYER
	var ridge := await capture(scene.view, "terrain-casts")
	scene.terrain.cast_shadows = false
	var ridge_disabled := await capture(scene.view, "terrain-cast-off")
	scene.terrain.cast_shadows = true
	results.terrain_on_prop = darkened(ridge_disabled, ridge, masks, 2)
	results.terrain_on_character = darkened(ridge_disabled, ridge, masks, 3)
	check(results.terrain_on_prop>12 and results.terrain_on_character>12, "terrain casts on both actors")

	scene.sun.shadow_caster_mask = SCENE_LAYERS
	var west := await capture(scene.view, "sun-moved")
	results.sun_motion = changed(combined, west, masks)
	check(results.sun_motion.terrain>1000, "moving sun changes native shading")
	scene.environment.ambient_light_color = Color(1.0,0.65,0.40)
	scene.environment.ambient_light_energy = 0.65
	var sky := scene.environment.sky.sky_material as ProceduralSkyMaterial
	sky.sky_top_color = Color(0.32,0.13,0.27)
	sky.sky_horizon_color = Color(0.91,0.55,0.33)
	sky.ground_bottom_color = Color(0.31,0.18,0.30)
	sky.ground_horizon_color = sky.sky_horizon_color
	var dusk := await capture(scene.view, "ambient-sky-changed")
	results.environment = changed(west, dusk, masks)
	check(results.environment.terrain>1000 and results.environment.background>1000
		and results.environment.prop>20 and results.environment.character>20, "ambient and sky changes reach scene")

	var track: Array[Dictionary] = []
	for i in range(1, 6):
		var offset := float(i)*0.25
		place_objects(scene, offset)
		aim(scene, MAIN_POSE + Vector3(-offset,0.2*offset,-offset*1.5), TARGET)
		await frames(2)
		track.append(scene.terrain.rendering_counts())
	var moved := await capture(scene.view, "actors-camera-moved")
	var moved_masks := await mask_capture(scene, "moved-depth-groups", SCENE_LAYERS)
	var moved_ground := await mask_capture(scene, "", TERRAIN_LAYER)
	var moved_actors := await mask_capture(scene, "", PROP_LAYER | CHARACTER_LAYER)
	results.moved_occlusion = occlusion(moved_masks, moved_ground, moved_actors)
	results.motion_frames = track
	results.moved_pixels = changed(dusk, moved, masks)
	check(results.moved_pixels.character>100 and results.moved_pixels.prop>100, "moving scene produces new actor coverage")
	for role: String in ["prop", "character"]:
		var witnesses: Dictionary = results.moved_occlusion[role]
		check(witnesses.mesh_front>20 and witnesses.terrain_front>5, role + " depth after movement")
	return results


func compare_geometry(scene: Scene) -> Dictionary:
	scene.sun.shadow_enabled = true
	scene.sun.shadow_caster_mask = SCENE_LAYERS
	scene.terrain.projected_lod = false
	await frames(3)
	var carriers := await capture(scene.view, "matched-carriers")
	var carrier_timing := await timing(scene.view)
	var carrier_counts := scene.terrain.rendering_counts()
	scene.terrain.reference_triangles = true
	await frames(3)
	var triangles := await capture(scene.view, "matched-triangles")
	var triangle_timing := await timing(scene.view)
	var triangle_counts := scene.terrain.rendering_counts()
	scene.terrain.reference_triangles = false
	scene.terrain.projected_lod = true
	await frames(3)
	var a := carriers.get_data()
	var b := triangles.get_data()
	var difference := 0
	for i in a.size():
		difference += absi(int(a[i])-int(b[i]))
	return {"carriers":carrier_timing, "triangles":triangle_timing, "carrier_counts":carrier_counts,
		"triangle_counts":triangle_counts, "mean_rgb_difference":float(difference)/a.size()}


func verify_off_camera(scene: Scene) -> Dictionary:
	scene.camera.fov = 17
	aim(scene, Vector3(5.4,3,7.5), Vector3(5.4,0,0))
	aim_sun(scene, WEST_SUN)
	scene.sun.shadow_caster_mask = TERRAIN_LAYER
	scene.terrain.preserve_shadow_casters = true
	var retained := await capture(scene.view, "off-camera-casters")
	var counts := scene.terrain.rendering_counts()
	scene.terrain.preserve_shadow_casters = false
	var culled := await capture(scene.view, "off-camera-casters-culled")
	var capabilities := scene.terrain.lighting_diagnostics(scene.sun)
	var masks := await mask_capture(scene, "", SCENE_LAYERS)
	var contributed := darkened(culled, retained, masks, 1)
	check(counts.get("shadow_only_patches",0)>0, "adaptive plan retains off-camera casters")
	check(contributed>20, "off-camera terrain casts a visible shadow")
	check(capabilities.diagnostics.has("off_camera_terrain_casters_culled"), "diagnoses camera-only shadow policy")
	scene.view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return {"retained":counts, "culled":scene.terrain.rendering_counts(), "receiving_pixels":contributed,
		"capabilities_without_retention":capabilities}


func verify_dry_mirror() -> Dictionary:
	var scene := make_scene(Vector2i(400,300))
	aim(scene, MAIN_POSE.bounce(Vector3.BACK), TARGET)
	var marker := BoxMesh.new()
	marker.size = Vector3.ONE
	var submerged := mesh(marker, Color.MAGENTA, DRY_EXCLUDED_LAYER, true)
	submerged.position = Vector3(7.6,DRY_WATER_DATUM-0.6,-1.7)
	check(submerged.position.y + marker.size.y*0.5 < DRY_WATER_DATUM, "submerged marker is below the dry datum")
	var hidden := mesh(marker, Color.YELLOW, PROP_LAYER, true)
	hidden.position = Vector3(3.5,3.1,-2.5)
	scene.view.add_child(hidden)
	scene.view.add_child(submerged)
	hidden.hide()
	var dry := await capture(scene.view, "dry-mirror")
	var measure := await timing(scene.view)
	hidden.show()
	scene.camera.cull_mask |= DRY_EXCLUDED_LAYER
	var control := await capture(scene.view, "dry-mirror-visibility-control")
	var dry_markers := markers(dry)
	var control_markers := markers(control)
	check(dry_markers.submerged==0 and dry_markers.hidden==0, "dry mirror excludes both ineligible objects")
	check(control_markers.submerged>10 and control_markers.hidden>10, "dry mirror markers are visible in positive control")
	scene.view.free()
	return {"dry_markers":dry_markers, "control_markers":control_markers, "timing":measure, "framebuffer":[400,300]}


func mask_capture(scene: Scene, name: String, layers: int) -> Image:
	var saved_layers := scene.camera.cull_mask
	var saved_environment := scene.camera.environment
	var prop_material := scene.prop.material_override
	var character_material := scene.character_mesh.material_override
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	scene.camera.environment = environment
	scene.camera.cull_mask = layers
	scene.terrain._batches.diagnostics(true, false, false, true)
	scene.prop.material_override = material(Color.RED, true)
	scene.character_mesh.material_override = material(Color.GREEN, true)
	var image := await capture(scene.view, name)
	scene.camera.cull_mask = saved_layers
	scene.camera.environment = saved_environment
	scene.terrain._batches.diagnostics(true, false)
	scene.prop.material_override = prop_material
	scene.character_mesh.material_override = character_material
	return image


func occlusion(combined: Image, ground: Image, actors: Image) -> Dictionary:
	var result := {"prop":{"mesh_front":0,"terrain_front":0}, "character":{"mesh_front":0,"terrain_front":0}}
	var whole := combined.get_data()
	var terrain := ground.get_data()
	var mesh_pixels := actors.get_data()
	for i in range(0, whole.size(), 3):
		if group(terrain, i) != 1:
			continue
		var actor := group(mesh_pixels, i)
		if actor != 2 and actor != 3:
			continue
		var counts: Dictionary = result.prop if actor==2 else result.character
		var winner := group(whole, i)
		counts.mesh_front += int(winner==actor)
		counts.terrain_front += int(winner==1)
	return result


func group(data: PackedByteArray, i: int) -> int:
	if data[i]>180 and data[i+1]>180 and data[i+2]>180:
		return 1
	if data[i]>180 and data[i+1]<45 and data[i+2]<45:
		return 2
	if data[i]<45 and data[i+1]>180 and data[i+2]<45:
		return 3
	return 0


func darkened(clear: Image, shaded: Image, mask: Image, role: int) -> int:
	var a := clear.get_data()
	var b := shaded.get_data()
	var colors := mask.get_data()
	var count := 0
	for i in range(0, a.size(), 3):
		if group(colors, i)==role:
			count += int(int(a[i])+int(a[i+1])+int(a[i+2])-int(b[i])-int(b[i+1])-int(b[i+2])>30)
	return count


func changed(before: Image, after: Image, mask: Image) -> Dictionary:
	var a := before.get_data()
	var b := after.get_data()
	var colors := mask.get_data()
	var counts := PackedInt32Array([0,0,0,0])
	for i in range(0, a.size(), 3):
		if absi(int(a[i])-int(b[i]))+absi(int(a[i+1])-int(b[i+1]))+absi(int(a[i+2])-int(b[i+2]))>24:
			counts[group(colors, i)] += 1
	return {"background":counts[0], "terrain":counts[1], "prop":counts[2], "character":counts[3]}


func markers(image: Image) -> Dictionary:
	var data := image.get_data()
	var counts := {"submerged":0, "hidden":0}
	for i in range(0, data.size(), 3):
		counts.submerged += int(data[i]>190 and data[i+1]<40 and data[i+2]>190)
		counts.hidden += int(data[i]>190 and data[i+1]>190 and data[i+2]<40)
	return counts


func timing(view: SubViewport) -> Dictionary:
	await frames(10)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var start := Time.get_ticks_usec()
	for i in 12:
		await frames(1)
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(view.get_viewport_rid()))
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid()))
	var elapsed := Time.get_ticks_usec() - start
	cpu.sort()
	gpu.sort()
	return {"cpu_ms":(cpu[5]+cpu[6])*0.5, "gpu_ms":(gpu[5]+gpu[6])*0.5,
		"cpu_p90_ms":cpu[10], "gpu_p90_ms":gpu[10], "post_draw_hz":12000000.0/elapsed,
		"visible_draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"shadow_draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}


func capture(view: SubViewport, name: String) -> Image:
	await frames(3)
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	if not name.is_empty():
		image.save_png(output.path_join(name + ".png"))
	return image


func frames(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
