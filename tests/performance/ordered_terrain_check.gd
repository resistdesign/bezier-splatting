extends SceneTree
## Physical Forward+ fixture for native depth and two-way shadow interaction.
const Preview = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
const OrderedDraw = preload("res://addons/bezier_splatting/rendering/ordered_terrain/draw_effect.gd")

var _view: SubViewport
var _scene: Node3D
var _out: String
var _failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_out = OS.get_cmdline_user_args()[0]
	_check_packet()
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.size = Vector2i(640, 420)
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_view)
	_scene = Preview.instantiate()
	_view.add_child(_scene)
	var terrain: BezierTerrain3D = _scene.terrain
	var water: BezierWater3D = _scene.water
	var light: BezierProjectedLight3D = _scene.projector
	var camera: Camera3D = _scene.camera
	var sun: DirectionalLight3D = _scene.sun
	var direction := Vector3(0.92, 0.23, 0.29).normalized()
	sun.look_at_from_position(direction, Vector3.ZERO)
	terrain.reference_port = true
	terrain.reference_order_gpu = true
	terrain.exact_normals = false
	water.reference_port = true
	water.animated = false
	water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
	await _frames()
	var main := _draw_stats()
	var mirror: Dictionary = water.reflection_stats().get("terrain", {}).get("ordered_gpu", {})
	var light_start := light.projection_stats()
	_check(main.get("status") == "active" and mirror.get("status") == "active",
		"Both native views must record opaque terrain")
	for stats: Dictionary in [main, mirror]:
		_check(stats.get("upload_bytes", -1) == 0, "A stationary camera reuploaded an unchanged packet")
		if OS.get_cmdline_user_args().has("--performance-v9-direct"):
			_check(stats.get("submission") == "ordered-direct", "Direct override did not select ordered draws")
		_check(stats.get("issued_calls") == (1 if stats.get("submission") == "indexed-indirect" else stats.get("draws")),
			"Reported API calls do not correspond to the submission path")
	_check(main.get("shadow_resource") == mirror.get("shadow_resource") and
		main.get("shadow_resource") == light_start.get("shadow_resource") and light_start.get("shadow_updates") == 1,
		"Both views must sample the retained projected-entry shadow")
	_check(int(terrain.rendering_counts().get("native_visible_batches", -1)) == 0 and
		int(terrain.rendering_counts().get("shadow_batch_submissions", -1)) == 0,
		"Explicit submission must remove duplicate visible and shadow terrain")
	water.wave_time += 0.2
	Reference.camera_pose(camera, Vector3.ZERO, 0.6, 0.5, 31.0, 12.0)
	await _frames()
	var light_view := light.projection_stats()
	_check(light_view.get("shadow_updates") == 1, "Moving the camera or waves invalidated static terrain")
	water.hide()
	light.inspect_ground = true
	var lit_point := _find_point(terrain, direction, false)
	var shaded_point := _find_point(terrain, direction, true)
	_check(lit_point.is_finite() and shaded_point.is_finite(), "Fixture must find both sunlit and occluded positions")
	if not lit_point.is_finite() or not shaded_point.is_finite():
		_write({"initial": main, "mirror": mirror})
		return

	var floor := lit_point - Vector3.UP * 0.28
	Reference.camera_pose(camera, floor, 0.0, 0.55, 6.0, 12.0)
	await _frames()
	var depth_origin := _capture("depth-clear")
	var yellow := StandardMaterial3D.new()
	yellow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	yellow.albedo_color = Color(1.0, 0.85, 0.01)
	var prop := _box(yellow, floor - Vector3.UP, Vector3.ONE * 0.40)
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	await _frames()
	var hidden := _capture("native-opaque-behind")
	prop.position = floor + Vector3.UP * 0.65
	await _frames()
	var front := _capture("native-opaque-front")
	var center := Vector2i(camera.unproject_position(prop.position))
	prop.position = floor - Vector3.UP
	yellow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	yellow.albedo_color.a = 0.8
	await _frames()
	var transparent := _capture("native-transparent-behind")
	_check(depth_origin.get_data() == hidden.get_data() and depth_origin.get_data() == transparent.get_data(),
		"Opaque and transparent objects below terrain must be occluded")
	_check(front.get_pixelv(center).r > 0.90 and depth_origin.get_pixelv(center).r < 0.90,
		"Opaque object in front must survive the ordered terrain pass")
	prop.position = floor + Vector3.UP * 0.65
	await _frames()
	var transparent_front := _capture("native-transparent-front")
	var transparent_delta := transparent_front.get_pixelv(center).r - depth_origin.get_pixelv(center).r
	_check(transparent_delta > 0.15 and transparent_front.get_pixelv(center).r < front.get_pixelv(center).r,
		"Transparent foreground must blend over ordered terrain")
	prop.free()

	var caster_material := StandardMaterial3D.new()
	var caster := _box(caster_material, floor - direction * 2.75, Vector3.ONE * 0.80)
	light.reference_shadow_casters.assign([caster])
	await _frames()
	var ground_lit := _capture("moving-caster-clear")
	var before_move := light.projection_stats()
	caster.position = floor + direction * 2.75
	await _frames()
	var ground_shadow := _capture("moving-caster-shadow")
	var after_move := light.projection_stats()
	var ground_pixel := Vector2i(camera.unproject_position(floor))
	var ground_delta := _luma(ground_lit, ground_pixel) - _luma(ground_shadow, ground_pixel)
	_check(ground_delta > 0.020, "An ordinary moving mesh did not cast onto terrain")
	_check(after_move.get("shadow_updates") == 1 and int(after_move.get("moving_shadow_updates", 0)) ==
		int(before_move.get("moving_shadow_updates", 0)) + 1, "Moving caster updated static terrain or missed its dynamic refresh")
	caster.free()

	Reference.camera_pose(camera, shaded_point, 0.0, 0.55, 6.0, 12.0)
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.85, 0.85, 0.85)
	var tile := _box(white, shaded_point, Vector3(0.48, 0.06, 0.48))
	tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	await _frames()
	var standard := _capture("standard-material-control")
	terrain.cast_shadows = false
	await _frames()
	var standard_without_static := _capture("standard-material-without-static-depth")
	terrain.cast_shadows = true
	await _frames()
	var before_sun := light.projection_stats()
	var bridge := BezierWetReceiverMaterial.from_standard(white)
	tile.material_override = bridge
	await _frames()
	var bridge_control := _capture("unbound-receiver-control")
	light.mesh_receivers.assign([bridge])
	await _frames()
	var receiver := _capture("terrain-shadow-on-mesh")
	var mesh_pixel := Vector2i(camera.unproject_position(shaded_point + Vector3.UP * 0.031))
	var mesh_delta := _luma(bridge_control, mesh_pixel) - _luma(receiver, mesh_pixel)
	_check(mesh_delta > 0.035, "The registered ordinary receiver did not receive the terrain shadow")
	var standard_delta := _luma(standard_without_static, mesh_pixel) - _luma(standard, mesh_pixel)
	_check(absf(standard_delta) <= 1.0 / 255.0, "StandardMaterial3D unexpectedly changed when the addon depth was cleared")

	sun.rotate_y(0.20)
	await _frames()
	var light_changed := light.projection_stats()
	_check(light_changed.get("shadow_updates") == int(before_sun.get("shadow_updates", -2)) + 1,
		"A changed sun direction must refresh static terrain")
	var adjusted := terrain.asset.patch_heights(0)
	adjusted[5] += 0.2
	var edits: Dictionary[String, PackedFloat64Array] = {terrain.asset.patch_id(0): adjusted}
	_check(terrain.apply_patch_edits(edits) == OK, "Fixture terrain control edit failed")
	await _frames()
	var geometry_changed := light.projection_stats()
	_check(geometry_changed.get("shadow_updates") == 1 and geometry_changed.get("shadow_resource") !=
		light_changed.get("shadow_resource"), "Editing controls must replace and repopulate the cached texture")
	light.enabled = false
	await _frames()
	_check(light.projection_stats().get("trajectories") == 0 and _draw_stats().get("status") == "active",
		"Disabling projected illumination must preserve explicit terrain and static shadowing")
	var reloaded := await _reload_terrain(terrain)
	_check(reloaded, "Reloading the edited asset changed ordered terrain at the same pose")
	var mixed := await _compatible_wet(light, water, tile)
	_write({"mixed": mixed, "adapter": RenderingServer.get_video_adapter_name(), "initial": main, "mirror": mirror,
		"shadow_updates": [light_start.get("shadow_updates"), light_view.get("shadow_updates"),
			after_move.get("shadow_updates"), light_changed.get("shadow_updates"), geometry_changed.get("shadow_updates")],
		"moving_updates": [before_move.get("moving_shadow_updates"), after_move.get("moving_shadow_updates")],
		"ground_shadow_luma_delta": ground_delta, "receiver_shadow_luma_delta": mesh_delta,
		"standard_static_toggle_luma_delta": standard_delta,
		"standard_to_unbound_luma_delta": _luma(standard, mesh_pixel) - _luma(bridge_control, mesh_pixel),
		"depth_foreground_red": front.get_pixelv(center).r, "transparent_foreground_red_delta": transparent_delta, "reload_pixels_equal": reloaded})

func _compatible_wet(light: BezierProjectedLight3D, water: BezierWater3D,
		tile: MeshInstance3D) -> Dictionary:
	var assignment := BezierMeshMaterialAssignment.new()
	assignment.surface = BezierSurfaceMaterial.new()
	assignment.surface.albedo = Color(0.7, 0.8, 0.88)
	assignment.surface.texture_mapping = 1
	var receiver := assignment.assign(tile)
	var provider := light.shadow_provider
	provider.receivers.assign([receiver])
	light.mesh_receivers.assign([receiver])
	water.reflection_meshes.append(tile)
	light.enabled = true
	light.inspect_ground = false
	water.show()
	await _frames()
	var wet := provider.stats()
	_check(wet.get("trajectories", 0) > 0 and receiver.get_shader_parameter("projected_light_enabled") == true and
		receiver.get_shader_parameter("reference_shadow_enabled") == true,
		"The same authored compatible assignment should bind both wet and static services")
	var mirror: Dictionary = water.reflection_stats().get("terrain", {}).get("ordered_gpu", {})
	_check(mirror.get("shadow_resource") == wet.get("shadow_resource"),
		"The mirror should use the same retained texture as the compatible receiver and ray entry")
	var reflection_meshes := 0
	for child in water.get_children():
		if child is SubViewport:
			for object in child.get_children():
				if object is MeshInstance3D and object.get_surface_override_material(0) == receiver:
					reflection_meshes += 1
	_check(reflection_meshes == 1, "The above-plane compatible receiver should participate in the native mirror")
	light.map_resolution = 128
	light.rays_per_axis = 80
	await _frames()
	var resized := provider.stats()
	_check(resized.get("trajectories") == 6400 and resized.get("shadow_resource") == wet.get("shadow_resource") and
		resized.get("shadow_updates") == wet.get("shadow_updates"),
		"Changing projection resolution or rays must retain the static map")
	light.skip_unused_projection = true
	light.receiver_tint = false
	light.concentration = false
	light.depletion = false
	light.filter_receivers = false
	await _frames()
	var unused := provider.stats()
	_check(unused.get("trajectories") == 0 and unused.get("shadow_resource") == wet.get("shadow_resource") and
		receiver.get_shader_parameter("projected_light_enabled") == false and
		receiver.get_shader_parameter("reference_shadow_enabled") == true,
		"Turning off wet effects must preserve the independent receiver binding")
	return {"wet": wet, "resized": resized, "unused": unused, "compatible_mirror_meshes": reflection_meshes}

func _reload_terrain(terrain: BezierTerrain3D) -> bool:
	var path := _out.path_join("terrain-reload.res")
	if ResourceSaver.save(terrain.asset, path) != OK:
		return false
	var before := _capture("before-asset-reload")
	terrain.asset = null
	await _frames()
	terrain.asset = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as BezierTerrainAsset
	await _frames()
	var after := _capture("after-asset-reload")
	return _draw_stats().get("status") == "active" and before.get_data() == after.get_data()

func _check_packet() -> void:
	var charts: Array[int] = [4, 1, 3, 0, 2]
	var packet := OrderedDraw.ordered_payload(charts, PackedInt32Array([8, 12, 8, 64, 12]))
	_check(packet.runs == [Vector3i(12, 0, 2), Vector3i(64, 2, 1), Vector3i(8, 3, 2)],
		"Packet did not preserve adjacent equal-density runs")
	_check(packet.charts.to_int32_array() == PackedInt32Array(
		[4 | (12 << 24), 1 | (12 << 24), 3 | (64 << 24), 0 | (8 << 24), 2 | (8 << 24)]),
		"Packed charts changed order or density")
	_check(packet.commands.to_int32_array() == PackedInt32Array(
		[864, 2, 0, 0, 0, 24576, 1, 0, 0, 2, 384, 2, 0, 0, 3]),
		"Indexed indirect command words do not match the ordered runs")

func _find_point(terrain: BezierTerrain3D, sun: Vector3, shadowed: bool) -> Vector3:
	for z in range(-8, 9):
		for x in range(-8, 9):
			var surface := terrain.sample_geometry(x, z)
			if surface == null or surface.position.y < 0.42 or (not shadowed and surface.normal.dot(sun) < 0.36):
				continue
			var p := surface.position + Vector3.UP * 0.28
			var hit := false
			for step in range(1, 37):
				var q := p + sun * (step * 0.25)
				var other := terrain.sample_geometry(q.x, q.z)
				if other != null and other.position.y > q.y + 0.13:
					hit = true
					break
			if hit == shadowed:
				return p
	return Vector3.INF

func _box(material: Material, position: Vector3, dimensions: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	node.mesh = mesh
	node.material_override = material
	node.position = position
	_scene.add_child(node)
	return node

func _capture(name: String) -> Image:
	var image := _view.get_texture().get_image()
	image.save_png(_out.path_join(name + ".png"))
	return image

func _luma(image: Image, p: Vector2i) -> float:
	var c := image.get_pixelv(p)
	return Vector3(c.r, c.g, c.b).dot(Vector3(0.2126, 0.7152, 0.0722))

func _draw_stats() -> Dictionary:
	return _scene.terrain.rendering_counts().get("ordered_gpu", {})

func _frames() -> void:
	for i in 8:
		await process_frame
		await RenderingServer.frame_post_draw

func _check(condition: bool, failure: String) -> void:
	if not condition:
		_failures.append(failure)

func _write(report: Dictionary) -> void:
	report["failures"] = _failures
	var file := FileAccess.open(_out.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	_view.free()
	quit(0 if _failures.is_empty() else 1)
