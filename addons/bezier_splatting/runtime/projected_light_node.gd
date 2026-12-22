class_name BezierProjectedLight3D
extends Node3D
## A water/sun/heightfield projection. All map coordinates are terrain source X/Z.
const Trace := preload("res://addons/bezier_splatting/rendering/projected_light.gdshader")
const Grid := preload("res://addons/bezier_splatting/rendering/projected_receiver_grid.gd")
const Binding := preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")
const PACKED_GAIN := 4.0

@export var water: BezierWater3D
@export var sun: DirectionalLight3D
@export var enabled := true
## Publish the additive diagnostic on the native terrain. Water visibility is independent.
@export var inspect_ground := false
@export_range(0.0, 1.0) var strength := 0.22
@export_range(8, 160) var rays_per_axis := 64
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
var _terrain: BezierTerrain3D
var _receiver_key: Array = []
var _draw_key: Array = []
var _frame_key: Array = []
var _stats: Dictionary = {}
var _updates: int
var _builds: int

func _ready() -> void:
	process_priority = 70

func _exit_tree() -> void:
	_release_receiver()
	_frame_key.clear()

func _release_receiver() -> void:
	if is_instance_valid(_terrain):
		_terrain.publish_projected_light(self, null)
	_terrain = null

func irradiance_texture() -> ViewportTexture:
	return _view.get_texture() if _stats.get("status") == "active" else null

func projection_stats() -> Dictionary:
	var result := _stats.duplicate()
	if _stats.get("status") == "active":
		var rid := _view.get_viewport_rid()
		result["viewport_cpu_ms"] = RenderingServer.viewport_get_measured_render_time_cpu(rid)
		result["viewport_gpu_ms"] = RenderingServer.viewport_get_measured_render_time_gpu(rid)
		result["splat_batches"] = 1
	return result

func _process(_delta: float) -> void:
	var started := Time.get_ticks_usec()
	var terrain := water.terrain if is_instance_valid(water) else null
	var camera := get_viewport().get_camera_3d()
	if not enabled or not _supported(terrain, camera):
		_suspend("disabled" if not enabled else "requires colocated water, scalar terrain, camera and directional light")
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
	var launch := region.grow(travel).intersection(wet_domain)
	var resolution := clampi(map_resolution,32,512)
	var rays := clampi(rays_per_axis,8,160)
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
	var gain := clampf(strength,0.0,1.0) if is_finite(strength) else 0.0
	var display_changed := _binding.strength != gain or _binding.to_source != water.global_transform.affine_inverse()
	if inspect_ground and gain > 0.0:
		var binding_update := _terrain != terrain or display_changed or _binding.revision != _updates
		if binding_update:
			_binding.texture = _view.get_texture()
			_binding.region = region
			_binding.extent = water.extent
			_binding.to_source = water.global_transform.affine_inverse()
			_binding.decode_scale = PACKED_GAIN if packed else 1.0
			_binding.strength = gain
			_binding.water = water
			_binding.revision = _updates
			if terrain.publish_projected_light(self, _binding):
				_terrain = terrain
	else:
		_release_receiver()
	_stats = {"status":"active","rays":rays*rays,"carrier_triangles":2*rays*rays,
		"map_resolution":resolution,"receiver_resolution":receiver_side,"receiver_builds":_builds,
		"receiver_bytes":receiver_side*receiver_side*(2 if packed_receiver else 4),
		"target_bytes":resolution*resolution*(4 if packed else 8),
		"packed_irradiance":packed,"packed_receiver":packed_receiver,
		"decode_scale":PACKED_GAIN if packed else 1.0,
		"region":[region.position.x,region.position.y,region.size.x,region.size.y],
		"updates":_updates,"ground_bound":_terrain == terrain,
		"cpu_update_usec":Time.get_ticks_usec()-started}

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
	if is_instance_valid(_view):
		_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_frame_key.clear()
	_stats = {"status":reason}

func _region(camera: Camera3D, domain: Rect2, radius: float) -> Rect2:
	var inverse := water.global_transform.affine_inverse()
	var pose := camera.get_camera_transform()
	var eye := inverse * pose.origin
	var forward := inverse.basis * -pose.basis.z
	var target: Variant = Plane(Vector3.UP,water.level).intersects_ray(eye,forward)
	var aim: Vector3 = target if target != null else eye
	var span := Vector2.ONE*radius*2.0
	var center := Vector2(aim.x,aim.z).snapped(Vector2.ONE*radius/8.0)
	# A small body keeps a stable centered target. Larger bodies follow the view.
	var margin := (domain.size*0.5-span*0.32).max(Vector2.ZERO)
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
	var key := [resolution,rays,packed]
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
