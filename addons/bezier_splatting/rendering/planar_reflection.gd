extends SubViewport
## Native mirror world. Render participants are explicit and share immutable
## geometry/material resources with the source scene where the clip permits.
const ClipMesh = preload("res://addons/bezier_splatting/rendering/reflection_mesh.gdshader")
const MAX_PARTICIPANTS := 128
const PIXEL_LIMIT := 2048

var camera := Camera3D.new()
var _terrain := BezierTerrain3D.new()
var _terrain_key: Array = []
var _terrain_clip := Vector4.ZERO
var _mesh_views: Dictionary[int, MeshInstance3D] = {}
var _light_views: Dictionary[int, Light3D] = {}
var _resources: Dictionary[Resource, bool] = {}
var _property_names: Dictionary[Resource, PackedStringArray] = {}
var _previous: Array = []
var _previous_pose: Transform3D
var _generation: int
var _last_draw_frame: int = -120
var _dirty: bool = true
var _stats: Dictionary = {}

func _ready() -> void:
	own_world_3d = true
	render_target_update_mode = UPDATE_DISABLED
	add_child(camera)
	camera.current = true
	add_child(_terrain)
	RenderingServer.viewport_set_measure_render_time(get_viewport_rid(), true)

func _exit_tree() -> void:
	pause()
	for resource: Resource in _resources:
		resource.changed.disconnect(_invalidate)
	_resources.clear()
	_property_names.clear()

func _invalidate() -> void:
	_dirty = true

func pause() -> void:
	render_target_update_mode = UPDATE_DISABLED
	_previous.clear()

func refresh(source: Camera3D, plane: Plane, framebuffer: Vector2, scale: float, far_limit: float,
		cache: bool, scene_revision: int, terrain: BezierTerrain3D,
		meshes: Array[MeshInstance3D], lights: Array[Light3D], interval: int = 1) -> void:
	var started := Time.get_ticks_usec()
	var camera_pose := source.get_camera_transform()
	var basis := camera_pose.basis.orthonormalized()
	var reflected := Transform3D(Basis(basis.x.bounce(plane.normal), -basis.y.bounce(plane.normal),
		basis.z.bounce(plane.normal)), plane.project(camera_pose.origin)*2.0-camera_pose.origin)
	var frame_scale := minf(scale, float(PIXEL_LIMIT)/maxf(framebuffer.x, framebuffer.y))
	var target := Vector2i((framebuffer*frame_scale).round()).clamp(Vector2i(2,2), Vector2i(PIXEL_LIMIT,PIXEL_LIMIT))
	var far_plane := maxf(source.near + 0.01, minf(far_limit, source.far))
	var environment := source.environment if source.environment != null else source.get_world_3d().environment
	var clip := Vector4(plane.normal.x, plane.normal.y, plane.normal.z, -plane.d)
	var signature: Array = [source.get_instance_id(), source.projection, source.fov, source.size,
		source.frustum_offset, source.keep_aspect, source.near, far_plane, target, source.cull_mask, clip,
		environment, source.attributes, scene_revision]
	var watched: Dictionary[Resource, bool] = {}
	_watch(watched, environment)
	if environment != null:
		_watch(watched, environment.sky)
		if environment.sky != null:
			_watch(watched, environment.sky.sky_material)
	_watch(watched, source.attributes)
	for resource: Resource in watched:
		signature.append(_resource_state(resource))
	_sync_terrain(terrain, source, clip, signature, watched)
	var omissions := _sync_meshes(meshes, source, clip, plane, signature, watched)
	_sync_lights(lights, source, plane, signature)
	_update_watches(watched)
	var frame := Engine.get_process_frames()
	var pose_changed := reflected != _previous_pose
	var redraw := _dirty or signature != _previous or ((pose_changed or not cache) and frame-_last_draw_frame >= interval)
	if redraw:
		if size != target:
			size = target
		camera.global_transform = reflected
		camera.projection = source.projection
		camera.keep_aspect = source.keep_aspect
		camera.fov = source.fov
		camera.size = source.size
		camera.frustum_offset = Vector2(source.frustum_offset.x, -source.frustum_offset.y)
		camera.near = source.near
		camera.far = far_plane
		camera.cull_mask = source.cull_mask
		camera.environment = environment
		camera.attributes = source.attributes
		_terrain.sync_render_view()
		_previous = signature
		_previous_pose = reflected
		_dirty = false
		_generation += 1
		_last_draw_frame = frame
		render_target_update_mode = UPDATE_ONCE
	_stats = {"status":("live" if not cache else "refreshed") if redraw else ("cadence hold" if pose_changed or not cache else "cached"),
		"updates":_generation, "resolution":[target.x,target.y], "omitted_meshes":omissions,
		"cpu_update_usec":Time.get_ticks_usec()-started,"terrain":_terrain.rendering_counts()}

func projection_from_world() -> Projection:
	return camera.get_camera_projection() * Projection(camera.global_transform.affine_inverse())

func stats() -> Dictionary:
	var result := _stats.duplicate()
	# The compositor submits after refresh() snapshots the viewport state.
	# Read live terrain counters so replay describes this completed mirror draw.
	if result.has("terrain") and is_instance_valid(_terrain):
		result["terrain"] = _terrain.rendering_counts()
	var rid := get_viewport_rid()
	result["viewport_cpu_ms"] = RenderingServer.viewport_get_measured_render_time_cpu(rid)
	result["viewport_gpu_ms"] = RenderingServer.viewport_get_measured_render_time_gpu(rid)
	result["draw_calls"] = get_render_info(RENDER_INFO_TYPE_VISIBLE, RENDER_INFO_DRAW_CALLS_IN_FRAME)
	result["primitives"] = get_render_info(RENDER_INFO_TYPE_VISIBLE, RENDER_INFO_PRIMITIVES_IN_FRAME)
	result["scheduled_this_frame"] = _last_draw_frame == Engine.get_process_frames()
	return result

func _sync_terrain(source: BezierTerrain3D, main: Camera3D, clip: Vector4,
		signature: Array, watched: Dictionary[Resource, bool]) -> void:
	var show_source := is_instance_valid(source) and source.is_inside_tree() and source.is_configured() \
		and source.is_visible_in_tree() and source.get_world_3d() == main.get_world_3d()
	if _terrain.visible != show_source:
		_terrain.visible = show_source
	if not show_source:
		if _terrain.is_configured():
			_terrain.clear_terrain()
		_terrain_key.clear()
		return
	var dimensions := source.asset.grid_dimensions()
	var limit := maxi(1, floori(sqrt(1048576.0 / (dimensions.x*dimensions.y))))
	var density := source.density if source.reference_port else mini(source.density, mini(limit, 16))
	var layout := [source.get_instance_id(), source.terrain_revision, source.material_revision, density,
		source.material_override, source.terrain_material, source.texture_bindings, source.exact_normals,
		source.adaptive_lod, source.projected_lod, source.minimum_density, source.pixel_error,
		source.preserve_shadow_casters, source.cell_budget, source.reference_port, source.reference_order_gpu]
	signature.append_array(layout)
	signature.append_array([source.global_transform, source.render_layers, source.cast_shadows, source.ordered_light])
	_watch(watched, source.material_override)
	if source.terrain_material != null:
		_watch(watched, source.terrain_material)
		_watch(watched, source.terrain_material.base)
		for overlay: BezierTerrainLayer in source.terrain_material.overlays:
			if overlay != null:
				_watch(watched, overlay)
				_watch(watched, overlay.surface)
	if _terrain.global_transform != source.global_transform:
		_terrain.global_transform = source.global_transform
	if _terrain.render_layers != source.render_layers:
		_terrain.render_layers = source.render_layers
	if _terrain.cast_shadows != source.cast_shadows:
		_terrain.cast_shadows = source.cast_shadows
	if _terrain.ordered_light != source.ordered_light:
		_terrain.ordered_light = source.ordered_light
	if source.reference_order_gpu and source.ordered_light != null:
		var ordered_status: Dictionary = _terrain.rendering_counts().get("ordered_gpu", {})
		var shadows: Dictionary = source.ordered_light.stats()
		signature.append_array([ordered_status.get("status"), shadows.get("shadow_updates"), shadows.get("moving_shadow_updates")])
	_terrain.ordered_mirror_source = main if source.reference_order_gpu else null
	if layout != _terrain_key or _dirty:
		_terrain_key = layout
		_terrain.adaptive_lod = source.adaptive_lod
		_terrain.reference_port = source.reference_port
		_terrain.reference_order_gpu = source.reference_order_gpu
		_terrain.projected_lod = source.projected_lod
		_terrain.minimum_density = source.minimum_density
		_terrain.pixel_error = source.pixel_error
		_terrain.preserve_shadow_casters = source.preserve_shadow_casters
		_terrain.cell_budget = source.cell_budget
		_terrain.density = density
		_terrain.exact_normals = source.exact_normals
		_terrain.material_override = source.material_override
		_terrain.terrain_material = source.terrain_material
		_terrain.texture_bindings = source.texture_bindings
		_terrain.install_terrain(source.asset, source.placement_id)
		_terrain.refresh_surface_material()
	if _terrain_clip != clip:
		_terrain_clip = clip
		_terrain.set_reflection_clip(clip)

func _sync_meshes(meshes: Array[MeshInstance3D], main: Camera3D, clip: Vector4, plane: Plane,
		signature: Array, watched: Dictionary[Resource, bool]) -> int:
	var retained: Dictionary[int, bool] = {}
	var omitted := maxi(0, meshes.size()-MAX_PARTICIPANTS)
	for index in mini(meshes.size(), MAX_PARTICIPANTS):
		var source := meshes[index]
		if not is_instance_valid(source) or not source.is_inside_tree() or not source.is_visible_in_tree() \
				or source.get_world_3d() != main.get_world_3d() or source.mesh == null or (source.layers & main.cull_mask) == 0:
			continue
		var id := source.get_instance_id()
		if retained.has(id):
			continue
		var bounds := source.global_transform * source.get_aabb()
		var distance := plane.distance_to(bounds.get_center())
		var radius := plane.normal.abs().dot(bounds.size*0.5)
		if distance + radius < 0.0 or source.skin != null or source.material_overlay != null:
			omitted += 1
			continue
		var crossing := distance - radius < 0.0
		var materials: Array[Material] = []
		var supported := source.mesh.get_surface_count() <= 32
		for surface in mini(source.mesh.get_surface_count(), 32):
			var material := source.get_active_material(surface)
			if material is BezierWetReceiverMaterial and (crossing or not _terrain.reference_order_gpu):
				material = material.dry_material
			if (crossing and material != null and not material is StandardMaterial3D) \
					or (material is BaseMaterial3D and material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED):
				supported = false
			materials.append(material)
			_watch(watched, material)
			if material is ShaderMaterial:
				_watch(watched, material.shader)
		if not supported:
			omitted += 1
			continue
		_watch(watched, source.mesh)
		var inputs: Array = []
		for material: Material in materials:
			inputs.append(_resource_state(material))
		var key := [source.mesh, materials, inputs, crossing, clip if crossing else Vector4.ZERO]
		signature.append_array([id, key, source.global_transform, source.layers, source.cast_shadow])
		retained[id] = true
		if not _mesh_views.has(id):
			var proxy := MeshInstance3D.new()
			add_child(proxy)
			_mesh_views[id] = proxy
		var proxy := _mesh_views[id]
		if proxy.global_transform != source.global_transform:
			proxy.global_transform = source.global_transform
		if proxy.layers != source.layers:
			proxy.layers = source.layers
		if proxy.cast_shadow != source.cast_shadow:
			proxy.cast_shadow = source.cast_shadow
		if proxy.get_meta("inputs", []) != key or _dirty:
			proxy.mesh = source.mesh
			for surface in materials.size():
				var material := materials[surface]
				proxy.set_surface_override_material(surface, _clipped_mesh(material as StandardMaterial3D, clip) if crossing else material)
			proxy.set_meta("inputs", key)
	for id: int in _mesh_views.keys():
		if not retained.has(id):
			_mesh_views[id].free()
			_mesh_views.erase(id)
	return omitted

func _clipped_mesh(source: StandardMaterial3D, clip: Vector4) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = ClipMesh
	material.set_shader_parameter("clip_plane", clip)
	if source != null:
		material.set_shader_parameter("base_color", source.albedo_color)
		material.set_shader_parameter("base_texture", source.albedo_texture)
		material.set_shader_parameter("uv_scale", Vector2(source.uv1_scale.x, source.uv1_scale.y))
		material.set_shader_parameter("uv_offset", Vector2(source.uv1_offset.x, source.uv1_offset.y))
		material.set_shader_parameter("roughness", source.roughness)
		material.set_shader_parameter("metallic", source.metallic)
		material.set_shader_parameter("unshaded_source", source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED)
	return material

func _sync_lights(lights: Array[Light3D], main: Camera3D, plane: Plane, signature: Array) -> void:
	var retained: Dictionary[int, bool] = {}
	for index in mini(lights.size(), MAX_PARTICIPANTS):
		var source := lights[index]
		if not is_instance_valid(source) or not source.is_inside_tree() or not source.is_visible_in_tree() \
				or source.get_world_3d() != main.get_world_3d() or source.editor_only:
			continue
		if not source is DirectionalLight3D and plane.distance_to(source.global_position) < 0.0:
			continue # submerged local illumination is excluded from the dry pass
		var id := source.get_instance_id()
		if retained.has(id):
			continue
		retained[id] = true
		if not _light_views.has(id):
			var created: Light3D
			if source is DirectionalLight3D:
				created = DirectionalLight3D.new()
			elif source is OmniLight3D:
				created = OmniLight3D.new()
			elif source is SpotLight3D:
				created = SpotLight3D.new()
			else:
				continue
			var names := PackedStringArray()
			for property: Dictionary in source.get_property_list():
				var name: String = property.name
				if (int(property.usage) & PROPERTY_USAGE_STORAGE) != 0 and (name.begins_with("light_") \
						or name.begins_with("shadow_") or name.begins_with("directional_shadow_") \
						or name.begins_with("omni_") or name.begins_with("spot_") \
						or name.begins_with("distance_fade_") or name == "sky_mode"):
					names.append(name)
			created.set_meta("inputs", names)
			add_child(created)
			_light_views[id] = created
		var proxy := _light_views[id]
		if proxy.global_transform != source.global_transform:
			proxy.global_transform = source.global_transform
		signature.append_array([id,source.global_transform])
		for name: String in proxy.get_meta("inputs"):
			var value: Variant = source.get(name)
			signature.append(value)
			if proxy.get(name) != value:
				proxy.set(name,value)
	for id: int in _light_views.keys():
		if not retained.has(id):
			_light_views[id].free()
			_light_views.erase(id)

func _watch(watched: Dictionary[Resource, bool], resource: Resource) -> void:
	if resource != null:
		watched[resource] = true

func _update_watches(watched: Dictionary[Resource, bool]) -> void:
	for resource: Resource in _resources:
		if not watched.has(resource):
			resource.changed.disconnect(_invalidate)
			_property_names.erase(resource)
	for resource: Resource in watched:
		if not _resources.has(resource):
			resource.changed.connect(_invalidate)
	_resources = watched

## Some native resource setters don't emit changed. Record serialized values
## for these explicit scene inputs, with property discovery cached per resource.
func _resource_state(resource: Resource) -> Array:
	if resource == null:
		return []
	if not _property_names.has(resource):
		var names := PackedStringArray()
		for property: Dictionary in resource.get_property_list():
			var name: String = property.name
			if (int(property.usage) & PROPERTY_USAGE_STORAGE) != 0 and name not in ["resource_path", "resource_name", "resource_local_to_scene", "script"]:
				names.append(name)
		_property_names[resource] = names
	var values: Array = [resource]
	for name: String in _property_names[resource]:
		values.append(resource.get(name))
	return values
