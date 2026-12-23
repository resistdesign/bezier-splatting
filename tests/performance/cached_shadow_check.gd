extends "res://performance/ordered_terrain_check.gd"
## The shared native preview assembled with just terrain, sun and compatible meshes.

func _run() -> void:
	_out = OS.get_cmdline_user_args()[0]
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.size = Vector2i(640, 420)
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_view)
	var direction := Vector3(0.92, 0.23, 0.29).normalized()
	_scene = _create_dry_scene(_view, direction)
	var terrain := _scene.get_node("Patches") as BezierTerrain3D
	var camera := _scene.get_node("Camera") as Camera3D
	var provider := _scene.get_node("CachedShadow") as BezierCachedShadow3D
	var point := _find_point(terrain, direction, true)
	_check(point.is_finite(), "Dry fixture needs a terrain-occluded receiver point")
	if not point.is_finite():
		_write({})
		return
	Reference.camera_pose(camera, point, 0.0, 0.55, 6.0, 12.0)
	var surface := BezierSurfaceMaterial.new()
	surface.albedo = Color(0.85, 0.85, 0.85)
	surface.texture_mapping = 1
	surface.roughness = 0.78
	var texel := GradientTexture2D.new()
	texel.gradient = Gradient.new()
	surface.albedo_texture = texel
	var material_asset := BezierMeshMaterialAssignment.new()
	material_asset.surface = surface
	material_asset.receives_wet_light = false
	var tile := _box(null, point, Vector3(0.48, 0.06, 0.48))
	tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := material_asset.assign(tile)
	var copy := material_asset.duplicate() as BezierMeshMaterialAssignment
	copy.receives_cached_shadow = false
	var tile_two := _box(null, point + Vector3.RIGHT, Vector3(0.48, 0.06, 0.48))
	var material_two := copy.assign(tile_two)
	_check(material != material_two and material_two.authored_surface == surface and material.authored_surface == surface,
		"Assignment must generate isolated materials while preserving shared authored identity")
	provider.receivers.assign([material, material_two])
	await _frames()
	var initial := provider.stats()
	var ordered := _draw_stats()
	var pixel := Vector2i(camera.unproject_position(point + Vector3.UP * 0.031))
	var shaded := _luma(_capture("dry-static-depth"), pixel)
	_check(initial.get("status") == "active" and initial.get("trajectories") == 0 and
		initial.get("deposit_draws") == 0 and initial.get("height_resolution") == 0 and
		initial.get("shadow_resource") == ordered.get("shadow_resource"),
		"Dry terrain and compatible mesh must share a real shadow pass without projection")
	_check(terrain.rendering_counts().get("shadow_batch_submissions") == 0 and initial.get("static_draws", 0) > 0,
		"Dry terrain must emit one set of static draws")
	_check(material.get_shader_parameter("reference_shadow_enabled") == true and
		material_two.get_shader_parameter("reference_shadow_enabled") != true,
		"Independent receiver options were overwritten")

	material.receives_cached_shadow = false
	await _frames()
	var unbound := _luma(_capture("dry-receiver-disabled"), pixel)
	_check(unbound - shaded > 0.035 and provider.stats().get("shadow_updates") == 1,
		"Receiver toggle should remove the static contribution without rebuilding depth")
	material.receives_cached_shadow = true
	terrain.cast_shadows = false
	await _frames()
	var cleared := _luma(_capture("dry-static-cleared"), pixel)
	var clear_stats := provider.stats()
	_check(absf(cleared - unbound) <= 1.0 / 255.0 and clear_stats.get("shadow_updates") == 2 and
		clear_stats.get("static_draws") == initial.get("static_draws"),
		"Clearing terrain depth should remove the shadow without another draw")
	terrain.cast_shadows = true
	await _frames()
	var rebuilt := provider.stats()
	_check(rebuilt.get("shadow_resource") == initial.get("shadow_resource") and rebuilt.get("shadow_updates") == 3,
		"Re-enabling terrain depth should rebuild the same texture")
	terrain.position += Vector3.RIGHT * 2.0
	tile.position += Vector3.RIGHT * 2.0
	camera.position += Vector3.RIGHT * 2.0
	await _frames()
	var translated := provider.stats()
	_check(translated.get("shadow_updates") == 3 and absf(_luma(_capture("dry-translated"), pixel) - shaded) <= 2.0 / 255.0,
		"Matching translation should update binding without rebuilding source-space depth")
	var other_sun := DirectionalLight3D.new()
	other_sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	other_sun.light_energy = 0.45
	_scene.add_child(other_sun)
	other_sun.look_at_from_position(Vector3(-0.2, 0.95, 0.1), Vector3.ZERO)
	await _frames()
	var other_light_delta := _luma(_capture("dry-secondary-light"), pixel) - shaded
	_check(other_light_delta > 0.02, "A directional light with a different direction must illuminate the receiver")
	other_sun.free()
	terrain.cast_shadows = false
	var caster := _box(StandardMaterial3D.new(), tile.position - direction * 2.0, Vector3.ONE * 0.7)
	await _frames()
	var native_clear := _luma(_capture("dry-native-mesh-clear"), pixel)
	caster.position = tile.position + direction * 2.0
	await _frames()
	var native_shadow_delta := native_clear - _luma(_capture("dry-native-mesh-shadow"), pixel)
	_check(native_shadow_delta > 0.02 and provider.stats().get("moving_casters") == 0,
		"An unregistered native caster must still shadow the compatible mesh")
	caster.free()
	terrain.cast_shadows = true
	var copied_surface := surface.duplicate() as BezierSurfaceMaterial
	copy.surface = copied_surface
	copy.surface.albedo = Color.SKY_BLUE
	copy.surface.metallic = 0.25
	copy.surface.paper = 0.35
	var updated := copy.assign(tile_two)
	provider.receivers.assign([material, updated])
	await _frames()
	_check(is_equal_approx(updated.get_shader_parameter("mesh_paper"), 0.35) and surface.paper == 0.0 and
		updated.authored_surface.albedo_texture == surface.albedo_texture and tile_two.mesh is BoxMesh,
		"Independent finish edit changed shared texture or geometry")
	var independent := SubViewport.new()
	independent.own_world_3d = true
	independent.size = Vector2i(320, 210)
	independent.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(independent)
	var another := _create_dry_scene(independent, direction)
	var other_provider := another.get_node("CachedShadow") as BezierCachedShadow3D
	var other_mesh := another.get_node("Prop") as MeshInstance3D
	var other_material := material_asset.assign(other_mesh)
	other_provider.receivers.assign([other_material])
	await _frames()
	var other_stats: Dictionary = other_provider.stats()
	_check(other_stats.get("status") == "active" and
		other_stats.get("shadow_resource") != initial.get("shadow_resource") and
		other_material.authored_surface == material.authored_surface and
		other_material.get_shader_parameter("reference_shadow_depth") != material.get_shader_parameter("reference_shadow_depth"),
		"Independent worlds must use their own provider and runtime bindings")
	independent.free()
	var path := _out.path_join("assignment.tres")
	_check(ResourceSaver.save(material_asset, path) == OK, "Cannot save the authored assignment")
	var reopened := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as BezierMeshMaterialAssignment
	_check(reopened != null and reopened.surface.albedo == surface.albedo and
		reopened.surface.albedo_texture != null and not reopened.receives_wet_light,
		"Reopened assignment changed authored inputs")
	if reopened != null:
		var reloaded := reopened.assign(tile)
		provider.receivers.assign([reloaded, updated])
		await _frames()
		_check(reloaded.get_shader_parameter("reference_shadow_enabled") == true and
			material.get_shader_parameter("reference_shadow_enabled") == false,
			"Rebinding must retire old instance uniforms")
	updated.receives_cached_shadow = true
	await _frames()
	_check(updated.get_shader_parameter("reference_shadow_enabled") == true, "Second receiver can opt in independently")
	tile_two.free()
	await _frames()
	_check(updated.get_shader_parameter("reference_shadow_enabled") == false,
		"Removing an assigned mesh must clear its retained receiver binding")
	provider.free()
	await _frames()
	_check(terrain.ordered_light == null and tile.material_override.get_shader_parameter("reference_shadow_enabled") == false,
		"Disposal must clear the provider and mesh bindings")
	_write({"initial": initial, "ordered": ordered, "clear": clear_stats, "rebuild": rebuilt,
		"translated": translated, "other_light_delta": other_light_delta, "native_mesh_shadow_delta": native_shadow_delta, "independent_world": other_stats, "receiver_luma_delta": unbound - shaded, "cleared_luma": cleared})

func _create_dry_scene(view: SubViewport, direction: Vector3) -> Node3D:
	var scene := Preview.instantiate() as Node3D
	# Reuse the native scene's nodes without its optional wet composition script.
	scene.set_script(null)
	view.add_child(scene)
	var terrain := scene.get_node("Patches") as BezierTerrain3D
	var sun := scene.get_node("Sun") as DirectionalLight3D
	var camera := scene.get_node("Camera") as Camera3D
	var prop := scene.get_node("Prop") as MeshInstance3D
	prop.hide()
	var imported := terrain.load_terrain("res://addons/bezier_splatting/preview/fixtures/original-basin.json")
	_check(imported.ok(), "Dry reference terrain must load")
	terrain.apply_quality(BezierTerrain3D.Quality.BALANCED)
	terrain.minimum_density = 8
	terrain.preserve_shadow_casters = true
	terrain.terrain_material = BezierTerrainMaterial.world_explorer(0.15)
	terrain.reference_port = true
	terrain.reference_order_gpu = true
	terrain.exact_normals = false
	sun.look_at_from_position(direction, Vector3.ZERO)
	sun.light_energy = 0.78
	sun.directional_shadow_max_distance = 130.0
	Reference.camera_pose(camera, Vector3.ZERO, 0.8, 0.57, 37.0, 12.0)
	var provider := BezierCachedShadow3D.new()
	provider.name = "CachedShadow"
	provider.terrain = terrain
	provider.sun = sun
	scene.add_child(provider)
	return scene

func _draw_stats() -> Dictionary:
	var terrain := _scene.get_node("Patches") as BezierTerrain3D
	return terrain.rendering_counts().get("ordered_gpu", {})
