class_name BezierProjectedLight3D
extends Node3D
## A water/sun/heightfield projection. All map coordinates are terrain source X/Z.
const Trace := preload("res://addons/bezier_splatting/rendering/projected_light.gdshader")
const Grid := preload("res://addons/bezier_splatting/rendering/projected_receiver_grid.gd")
const Binding := preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")
const WorldExplorer := preload("res://addons/bezier_splatting/rendering/v9_light/projected_pass.gd")
const MeshCasters := preload("res://addons/bezier_splatting/rendering/v9_light/mesh_casters.gd")
const PACKED_GAIN := 4.0
const VIEW_FOCUS := &"bezier_view_focus"

@export var water: BezierWater3D
@export var sun: DirectionalLight3D
@export var enabled := true
## Publish the additive diagnostic on the native terrain. Water visibility is independent.
@export var inspect_ground := false
## Modulate native direct lighting in both water-visible and inspection views.
@export var filter_receivers := false
## When enabled, hiding water suspends projection unless inspection is requested.
@export var suspend_hidden_water := false
## Explicit map consumers can keep the diagnostic irradiance even with all effects off.
@export var skip_unused_projection := false
@export var receiver_tint := true
@export var concentration := true
@export var depletion := true
@export var sunlight_absorption := Vector3(0.40, 0.15, 0.09)
@export var mesh_receivers: Array[BezierWetReceiverMaterial] = []
## Ordinary rigid opaque meshes that cast into the optional reference light space.
@export var reference_shadow_casters: Array[MeshInstance3D] = []
@export_range(0.0, 1.0) var strength := 0.22
@export_range(8, 320) var rays_per_axis := 64
## Use the compact radial footprint and contained light window from World Explorer v9.
@export var radial_kernel := false
@export_range(32, 512) var map_resolution := 256
@export_range(17, 257) var receiver_resolution := 129
@export_range(1.0, 256.0) var coverage_radius := 12.0
@export_range(0.5, 64.0) var trace_distance := 14.0
@export var entry_shadows := true
@export var packed_receiver := false
@export var packed_irradiance := false

var _view: SubViewport
var _draw: MultiMeshInstance2D
var _material: ShaderMaterial
var _grid := Grid.new()
var _binding := Binding.new()
var _receiver_phase := NAN
var _terrain: BezierTerrain3D
var _receiver_key: Array = []
var _draw_key: Array = []
var _frame_key: Array = []
var _stats: Dictionary = {}
var _updates: int
var _last_update_frame: int = -1
var _builds: int
var _bound_meshes: Dictionary[BezierWetReceiverMaterial, bool] = {}
var _receiver_state: Array = []
var _resume_pending: bool
var _reference_light: WorldExplorer
var _reference_key: Array = []
var _reference_frame: Array = []
var _reference_failure_key: Array = []
var _reference_failure: String
var _ordered_terrain: BezierTerrain3D
var _mesh_casters := MeshCasters.new()

## Supply the authored orbit target and dolly distance for the v9 light window.
## A free camera can omit them and use its view ray's water-plane intersection.
static func set_view_focus(camera: Camera3D, focus: Vector3, distance: float) -> void:
	if focus.is_finite() and is_finite(distance) and distance > 0.0:
		camera.set_meta(VIEW_FOCUS, Vector4(focus.x, focus.y, focus.z, distance))

func _ready() -> void:
	process_priority = 70

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		_resume_pending = true

func _exit_tree() -> void:
	_release_receiver()
	_release_reference_light()
	_frame_key.clear()

func _release_receiver() -> void:
	for material: BezierWetReceiverMaterial in _bound_meshes:
		material.release_projector(self)
	_bound_meshes.clear()
	_receiver_state.clear()
	if is_instance_valid(_terrain):
		_terrain.publish_projected_light(self, null)
	_terrain = null

func irradiance_texture() -> Texture2D:
	if _reference_light != null and _reference_light.stats().status == "active":
		return _reference_light.texture
	return _view.get_texture() if _stats.get("status") == "active" and is_instance_valid(_view) else null

func projection_stats() -> Dictionary:
	var result := _stats.duplicate()
	if _stats.get("status") == "active" and is_instance_valid(_view):
		var rid := _view.get_viewport_rid()
		result["viewport_cpu_ms"] = RenderingServer.viewport_get_measured_render_time_cpu(rid)
		result["viewport_gpu_ms"] = RenderingServer.viewport_get_measured_render_time_gpu(rid)
		result["splat_batches"] = 1
		result["scheduled_this_frame"] = _last_update_frame == Engine.get_process_frames()
	return result

func _process(_delta: float) -> void:
	var started := Time.get_ticks_usec()
	if _resume_pending:
		_resume_pending = false
		invalidate_render_targets()
	var terrain := water.terrain if is_instance_valid(water) else null
	var camera := get_viewport().get_camera_3d()
	var ordered := is_instance_valid(terrain) and terrain.reference_order_gpu and water.reference_port
	if (not enabled and not ordered) or not _supported(terrain, camera):
		_suspend("disabled" if not enabled else "requires colocated water, scalar terrain, camera and directional light")
		return
	var hidden := suspend_hidden_water and not inspect_ground and not water.is_visible_in_tree()
	var dry := suspend_hidden_water and water.entirely_dry() and mesh_receivers.is_empty()
	if not ordered and hidden:
		_suspend("hidden water")
		return
	if not ordered and dry:
		_suspend("entirely dry water")
		return
	if sun.light_energy <= 0.0 or (sun.light_cull_mask & terrain.render_layers) == 0:
		_suspend("sun does not illuminate receiver")
		return
	var sun_direction := (water.global_basis.inverse()*sun.global_basis.z).normalized()
	if not sun_direction.is_finite() or sun_direction.y <= 0.04:
		_suspend("sun below projection elevation")
		return
	if _terrain != terrain:
		_release_receiver()
	var per_pixel := not bool(ProjectSettings.get_setting_with_override("rendering/shading/overrides/force_vertex_shading"))
	var direct := filter_receivers and per_pixel
	var gain := clampf(strength,0.0,1.0) if is_finite(strength) else 0.0
	var unused := skip_unused_projection and ((not concentration and not depletion) or gain == 0.0)
	if not ordered and filter_receivers and (not direct or unused):
		if is_instance_valid(_view):
			_release_receiver()
		_release_target()
		if direct and receiver_tint:
			_publish_receiver(terrain, water.extent, 0.0, 1.0, true)
			_stats = {"status":"tint only","receiver_mode":"direct","ground_bound":_terrain == terrain,
				"mesh_receivers":_bound_meshes.size(),"updates":_updates,"rays":0}
		else:
			_suspend("receiver effects disabled" if direct else "vertex shading fallback")
		return
	var reference_status := "disabled"
	if water.reference_port:
		var project := enabled and not hidden and not dry and not unused
		reference_status = _update_reference_light(terrain, camera, sun_direction, gain, direct, started, project)
		if reference_status == "active" or reference_status == "pending":
			return
	_release_reference_light()
	if not enabled or hidden or dry:
		_suspend("projection disabled or hidden")
		return
	var receiver_side := clampi(receiver_resolution, 17, 257)
	var receiver_key := [terrain.get_instance_id(), terrain.terrain_revision, receiver_side, packed_receiver]
	if receiver_key != _receiver_key:
		_receiver_key = receiver_key
		_grid.build(terrain.asset, receiver_side, packed_receiver)
		_builds += 1
		_frame_key.clear()
	var wet_domain := _grid.region.intersection(water.extent)
	if not wet_domain.has_area():
		_suspend("water outside receiver")
		return
	var radius := clampf(coverage_radius,1.0,256.0) if is_finite(coverage_radius) else 12.0
	var travel := clampf(trace_distance,0.5,64.0) if is_finite(trace_distance) else 14.0
	var region := _region(camera, wet_domain, radius)
	var launch := (region if radial_kernel else region.grow(travel)).intersection(wet_domain)
	var resolution := clampi(map_resolution,32,512)
	var rays := clampi(rays_per_axis,8,320)
	var packed := packed_irradiance or RenderingServer.get_current_rendering_method() == "gl_compatibility"
	_prepare_draw(resolution, rays, packed)
	var frame_key := [region, launch, sun_direction, water.wave_time, water.effective_amplitude(),
		water.level, water.extent, travel, entry_shadows]
	if frame_key != _frame_key:
		_frame_key = frame_key
		bind_trace_state(_material, sun_direction, travel)
		_material.set_shader_parameter("target_rect", _rect_uniform(region))
		_material.set_shader_parameter("launch_rect", _rect_uniform(launch))
		_view.render_target_update_mode = SubViewport.UPDATE_ONCE
		_updates += 1
		_last_update_frame = Engine.get_process_frames()
	if direct or (inspect_ground and not filter_receivers and gain > 0.0):
		_publish_receiver(terrain, region, gain, PACKED_GAIN if packed else 1.0, direct)
	else:
		_release_receiver()
	_stats = {"status":"active","reference_port_status":reference_status,"rays":rays*rays,"carrier_triangles":2*rays*rays,
		"map_resolution":resolution,"receiver_resolution":receiver_side,"receiver_builds":_builds,
		"receiver_bytes":receiver_side*receiver_side*(2 if packed_receiver else 4),
		"target_bytes":resolution*resolution*(4 if packed else 8),
		"packed_irradiance":packed,"packed_receiver":packed_receiver,
		"decode_scale":PACKED_GAIN if packed else 1.0,
		"region":[region.position.x,region.position.y,region.size.x,region.size.y],
		"updates":_updates,"ground_bound":_terrain == terrain,
		"receiver_mode":"direct" if direct else ("vertex shading fallback" if filter_receivers else "map or inspection"),
		"mesh_receivers":_bound_meshes.size(),
		"cpu_update_usec":Time.get_ticks_usec()-started}

func _update_reference_light(terrain: BezierTerrain3D, camera: Camera3D, direction: Vector3,
		gain: float, direct: bool, started: int, project: bool) -> String:
	if RenderingServer.get_current_rendering_method() != "forward_plus" or not radial_kernel:
		return "reference projection requires Forward+ and the radial kernel"
	var bounds := terrain.asset.bounds_in_source_units()
	var domain := Rect2(bounds[0],bounds[2],bounds[3]-bounds[0],bounds[5]-bounds[2])
	var grid := terrain.asset.grid_dimensions()
	if grid.x != grid.y or not is_equal_approx(domain.size.x,domain.size.y) or not water.extent.is_equal_approx(domain):
		return "reference projection requires a square, fully colocated water domain"
	var inverse := water.global_transform.affine_inverse()
	var casters: Array = []
	if terrain.reference_order_gpu:
		var participants: Array[MeshInstance3D] = reference_shadow_casters + water.reflection_meshes
		var mesh_state := _mesh_casters.collect(participants, sun, inverse)
		if mesh_state.status != "active":
			return mesh_state.status
		casters = mesh_state.casters
	var rays := clampi(rays_per_axis,8,320)
	var resolution := clampi(map_resolution,32,512)
	var key := [terrain.get_instance_id(), terrain.terrain_revision, terrain.density, rays, resolution]
	if key == _reference_failure_key:
		return _reference_failure
	if key != _reference_key:
		_release_receiver()
		_release_target()
		_reference_key = key
		_reference_light = WorldExplorer.new()
		_reference_light.prepare(WorldExplorer.geometry(terrain.asset, terrain.density), resolution, rays)
	var stats := _reference_light.stats()
	if stats.status != "pending" and stats.status != "active":
		_reference_failure_key = key
		_reference_failure = stats.status
		return stats.status
	var pose := camera.get_camera_transform()
	var eye := inverse * pose.origin
	var target: Vector4 = camera.get_meta(VIEW_FOCUS, Vector4(0, 0, 0, -1))
	var has_focus := target.w > 0.0
	var focus: Vector3
	var distance: float
	if has_focus:
		focus = inverse * Vector3(target.x, target.y, target.z)
		distance = target.w * inverse.basis.x.length()
	else:
		var intersection: Variant = Plane(Vector3.UP, water.level).intersects_ray(eye, inverse.basis * -pose.basis.z)
		focus = intersection if intersection != null else eye
		distance = eye.distance_to(focus)
	var radius := minf(domain.size.x * 0.5, maxf(12.0, distance * 0.72))
	var half := Vector2.ONE * radius
	var center := Vector2(focus.x, focus.z).clamp(domain.position + half, domain.end - half)
	var region := Rect2(center - half, half * 2.0)
	var wave := Vector3(water.level, water.effective_amplitude(), water.wave_time)
	var style := PackedFloat32Array()
	if terrain.reference_order_gpu:
		var irradiance := sun.light_color.srgb_to_linear() * sun.light_energy
		style = PackedFloat32Array([float(enabled and (water.is_visible_in_tree() or inspect_ground) and (direct or inspect_ground)),
			float(project and concentration), float(project and depletion),
			float(enabled and receiver_tint), sunlight_absorption.x, sunlight_absorption.y, sunlight_absorption.z, gain,
			irradiance.r, irradiance.g, irradiance.b, float(sun.shadow_enabled)])
	if stats.status == "active" and terrain.reference_order_gpu:
		terrain.ordered_light = _reference_light
		_ordered_terrain = terrain
	var static_casts := terrain.cast_shadows or not terrain.reference_order_gpu
	var frame := [region, direction, wave, entry_shadows, style, casters, project, static_casts]
	if frame != _reference_frame:
		_reference_frame = frame
		_reference_light.schedule(direction, region, wave, entry_shadows, style, casters, project, static_casts)
		_updates += 1
	if stats.status == "active" and (direct or (inspect_ground and gain > 0.0)):
		# v9 normalizes the deposited flux by its flat-water energy, 0.20.
		_publish_receiver(terrain, region, gain, 5.0, direct, project)
	_stats = stats
	_stats.merge({"reference_port_status":stats.status, "rays":rays*rays if project else 0,
		"ground_bound":_terrain == terrain, "map_resolution":resolution,
		"focus_source":"camera orbit" if has_focus else "camera ray",
		"region":[region.position.x,region.position.y,region.size.x,region.size.y],
		"cpu_update_usec":Time.get_ticks_usec()-started})
	return stats.status

func _release_reference_light() -> void:
	if is_instance_valid(_ordered_terrain):
		_ordered_terrain.ordered_light = null
		_ordered_terrain = null
	if _reference_light != null:
		_reference_light.release()
		_reference_light = null
	_reference_key.clear()
	_reference_frame.clear()

func _publish_receiver(terrain: BezierTerrain3D, region: Rect2, gain: float, decode: float,
		direct: bool, project: bool = true) -> void:
	var transform := water.global_transform.affine_inverse()
	var solar := sun.global_basis.z.normalized()
	var absorption := sunlight_absorption.clamp(Vector3.ZERO,Vector3.ONE*10.0) \
		if sunlight_absorption.is_finite() else Vector3.ZERO
	var target: Texture2D = _view.get_texture() if is_instance_valid(_view) else null
	if _reference_light != null:
		target = _reference_light.texture if project else null
	var state := [target, region, decode, direct, gain, transform, solar, receiver_tint, concentration, depletion,
		absorption, water, water.level, water.effective_amplitude(), water.extent, enabled]
	var settings_changed := _terrain != terrain or state != _receiver_state
	var phase_changed := _receiver_phase != water.wave_time
	_receiver_phase = water.wave_time
	if settings_changed:
		_receiver_state = state
		_binding.texture = target
		_binding.region = region
		_binding.extent = water.extent
		_binding.to_source = transform
		_binding.decode_scale = decode
		_binding.strength = gain
		_binding.water = water
		_binding.direct = direct
		_binding.sun_direction = solar
		_binding.world_scale = water.global_basis.y.length()
		_binding.tint = enabled and receiver_tint
		_binding.concentration = concentration and target != null
		_binding.depletion = depletion and target != null
		_binding.absorption = absorption
		if terrain.publish_projected_light(self, _binding):
			_terrain = terrain
	elif phase_changed:
		terrain.update_projected_light_phase(self, _receiver_phase)
	var bound: Dictionary[BezierWetReceiverMaterial, bool] = {}
	if direct and _terrain == terrain:
		var shadow := {}
		if _reference_light != null and terrain.reference_order_gpu and sun.shadow_enabled \
				and terrain.rendering_counts().get("ordered_gpu", {}).get("status") == "active":
			shadow = _reference_light.shadow_binding()
		for index in mini(mesh_receivers.size(), 128):
			var material := mesh_receivers[index]
			if material != null and not bound.has(material) and material.bind_projector(self, _binding, settings_changed or phase_changed):
				material.bind_reference_shadow(shadow)
				bound[material] = true
	for material: BezierWetReceiverMaterial in _bound_meshes:
		if not bound.has(material):
			material.release_projector(self)
	_bound_meshes = bound

func _supported(terrain: BezierTerrain3D, camera: Camera3D) -> bool:
	return is_instance_valid(water) and water.is_inside_tree() and is_instance_valid(terrain) \
		and terrain.is_inside_tree() and terrain.is_configured() and is_instance_valid(sun) \
		and sun.is_inside_tree() and sun.is_visible_in_tree() and camera != null \
		and terrain.get_world_3d() == get_world_3d() and sun.get_world_3d() == get_world_3d() \
		and water.get_world_3d() == get_world_3d() and water.global_transform.is_finite() \
		and water.global_basis.is_conformal() and water.global_basis.determinant()>1e-9 \
		and water.global_transform == terrain.geometry_to_world() and water.extent.has_area() \
		and water.extent.position.is_finite() and water.extent.end.is_finite() \
		and is_finite(water.level) and is_finite(water.wave_time) \
		and is_finite(water.effective_amplitude()) and water.effective_amplitude() >= 0.0 \
		and water.effective_amplitude() <= 1000.0

func _suspend(reason: String) -> void:
	_release_receiver()
	_release_target()
	_stats = {"status":reason}

func invalidate_render_targets() -> void:
	_suspend("invalidated")

func _release_target() -> void:
	_release_reference_light()
	if is_instance_valid(_view):
		_view.free()
		_view = null
		_draw = null
		_material = null
		_binding.texture = null
		_grid = Grid.new()
		_receiver_key.clear()
		_draw_key.clear()
	_frame_key.clear()

func _region(camera: Camera3D, domain: Rect2, radius: float) -> Rect2:
	var inverse := water.global_transform.affine_inverse()
	var pose := camera.get_camera_transform()
	var eye := inverse * pose.origin
	var forward := inverse.basis * -pose.basis.z
	var target: Variant = Plane(Vector3.UP,water.level).intersects_ray(eye,forward)
	var aim: Vector3 = target if target != null else eye
	var span := Vector2.ONE*radius*2.0
	var center := Vector2(aim.x,aim.z)
	if not radial_kernel:
		center = center.snapped(Vector2.ONE*radius/8.0)
	# A small body keeps a stable centered target. Larger bodies follow the view.
	var margin := (domain.size*0.5-span*(0.5 if radial_kernel else 0.32)).max(Vector2.ZERO)
	center = center.clamp(domain.get_center()-margin, domain.get_center()+margin)
	return Rect2(center - span*0.5,span)

func _prepare_draw(resolution: int, rays: int, packed: bool) -> void:
	if not is_instance_valid(_view):
		_view = SubViewport.new()
		_view.name = "ProjectedIrradiance"
		_view.disable_3d = true
		_view.world_2d = World2D.new()
		_view.transparent_bg = true
		_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(_view)
		RenderingServer.viewport_set_measure_render_time(_view.get_viewport_rid(), true)
		_draw = MultiMeshInstance2D.new()
		_material = ShaderMaterial.new()
		_material.shader = Trace
		_draw.material = _material
		_view.add_child(_draw)
	var key := [resolution,rays,packed,radial_kernel]
	if key == _draw_key:
		return
	_draw_key = key
	_frame_key.clear()
	_view.size = Vector2i.ONE * resolution
	_view.use_hdr_2d = not packed
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_2D
	batch.mesh = mesh
	batch.instance_count = rays*rays
	var data := PackedFloat32Array()
	data.resize(rays*rays*8)
	for index in rays*rays:
		data[index*8] = 1.0
		data[index*8+5] = 1.0
	batch.buffer = data
	batch.custom_aabb = AABB(Vector3.ZERO,Vector3(resolution,resolution,0.01))
	_draw.multimesh = batch
	_material.set_shader_parameter("ray_side",rays)
	_material.set_shader_parameter("target_pixels",float(resolution))
	_material.set_shader_parameter("storage_scale",1.0/PACKED_GAIN if packed else 1.0)
	_material.set_shader_parameter("radial_kernel",radial_kernel)

## Share the trace inputs with diagnostics without reading GPU data in production.
func bind_trace_state(material: ShaderMaterial, toward_sun: Vector3, travel: float) -> void:
	_grid.bind(material, packed_receiver)
	water.bind_wave_state(material)
	material.set_shader_parameter("water_rect", _rect_uniform(water.extent))
	material.set_shader_parameter("toward_sun", toward_sun)
	material.set_shader_parameter("trace_limit", travel)
	material.set_shader_parameter("entry_shadows", entry_shadows)

static func _rect_uniform(rect: Rect2) -> Vector4:
	return Vector4(rect.position.x,rect.position.y,rect.size.x,rect.size.y)
