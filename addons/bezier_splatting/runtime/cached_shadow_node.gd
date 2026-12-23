class_name BezierCachedShadow3D
extends Node3D
## Retained v9 light-space depth for one scalar terrain and directional light.
## The optional projector borrows this same resource for ray entry.
const Pass = preload("res://addons/bezier_splatting/rendering/v9_light/projected_pass.gd")
const MeshCasters = preload("res://addons/bezier_splatting/rendering/v9_light/mesh_casters.gd")

@export var terrain: BezierTerrain3D
@export var sun: DirectionalLight3D
@export var enabled := true
@export var casters: Array[MeshInstance3D] = []
@export var receivers: Array[BezierWetReceiverMaterial] = []
var light_pass: Pass
var scheduled_updates: int
var _key: Array = []
var _frame: Array = []
var _last_request := -1
var _bound_terrain: BezierTerrain3D
var _bound_receivers: Array[BezierWetReceiverMaterial] = []
var _projector: Node
var _projected_receivers: Array[BezierWetReceiverMaterial] = []
var _mesh_casters := MeshCasters.new()
var _status := "inactive"
var _resume_pending: bool

func _ready() -> void:
	process_priority = 80

func _process(_delta: float) -> void:
	if _last_request != Engine.get_process_frames():
		var no_casters: Array[MeshInstance3D] = []
		update_light(Rect2(Vector2.ZERO, Vector2.ONE), Vector3.ZERO, false, PackedFloat32Array(), no_casters, false, 32, 8)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		_resume_pending = true

func _exit_tree() -> void:
	invalidate()

func set_projector_receivers(projector: Node, materials: Array[BezierWetReceiverMaterial]) -> bool:
	if is_instance_valid(_projector) and _projector != projector:
		return false
	_projector = projector
	_projected_receivers = materials
	return true

func release_projector(projector: Node) -> void:
	if _projector == projector:
		_projector = null
		_projected_receivers = []

func stats() -> Dictionary:
	return light_pass.stats() if light_pass != null else {"status": _status}

func invalidate() -> void:
	for receiver in _bound_receivers:
		receiver.release_shadow(self)
	_bound_receivers.clear()
	if is_instance_valid(_bound_terrain) and _bound_terrain.cached_shadow_owner == self:
		_bound_terrain.cached_shadow_owner = null
		if _bound_terrain.ordered_light == light_pass:
			_bound_terrain.ordered_light = null
	_bound_terrain = null
	if light_pass != null:
		light_pass.release()
		light_pass = null
	_key.clear()
	_frame.clear()
	_status = "inactive"

func update_light(region: Rect2, wave: Vector3, entry_shadows: bool,
		style: PackedFloat32Array, extra_casters: Array[MeshInstance3D],
		project: bool, resolution: int, rays: int) -> String:
	_last_request = Engine.get_process_frames()
	if _resume_pending:
		_resume_pending = false
		invalidate()
	if not enabled or not is_visible_in_tree() or not is_instance_valid(terrain) or not is_instance_valid(sun) \
			or not terrain.is_configured() or not terrain.is_inside_tree() or not sun.is_inside_tree() \
			or not sun.is_visible_in_tree() or sun.light_energy <= 0.0 \
			or terrain.get_world_3d() != get_world_3d() or sun.get_world_3d() != get_world_3d() \
			or (sun.light_cull_mask & terrain.render_layers) == 0 \
			or RenderingServer.get_current_rendering_method() != "forward_plus":
		invalidate()
		_status = "inactive or unsupported terrain/light/backend"
		return _status
	if not terrain.reference_order_gpu and not project:
		invalidate()
		_status = "requires ordered terrain"
		return _status
	var transform := terrain.geometry_to_world()
	var bounds := terrain.asset.bounds_in_source_units()
	var grid := terrain.asset.grid_dimensions()
	if not transform.is_finite() or not transform.basis.is_conformal() or transform.basis.determinant() <= 1e-9 \
			or grid.x != grid.y or not is_equal_approx(bounds[3]-bounds[0], bounds[5]-bounds[2]):
		invalidate()
		_status = "requires square terrain and conformal transform"
		return _status
	var inverse := transform.affine_inverse()
	var direction := (inverse.basis * sun.global_basis.z).normalized()
	if not direction.is_finite() or direction.y <= 0.04:
		invalidate()
		_status = "sun below supported elevation"
		return _status
	if is_instance_valid(terrain.cached_shadow_owner) and terrain.cached_shadow_owner != self:
		invalidate()
		_status = "terrain already has a light provider"
		return _status
	var moving: Array = []
	if terrain.reference_order_gpu:
		var collected := _mesh_casters.collect(casters + extra_casters, sun, inverse)
		if collected.status != "active":
			invalidate()
			_status = collected.status
			return _status
		moving = collected.casters
	var key := [terrain.get_instance_id(), terrain.terrain_revision, terrain.density]
	if key != _key:
		invalidate()
		_key = key
		terrain.cached_shadow_owner = self
		_bound_terrain = terrain
		light_pass = Pass.new()
		light_pass.prepare(Pass.geometry(terrain.asset, terrain.density))
	var status: String = light_pass.stats().status
	if status != "active" and status != "pending":
		if terrain.ordered_light == light_pass:
			terrain.ordered_light = null
		for receiver in _bound_receivers:
			receiver.release_shadow(self)
		_bound_receivers.clear()
		return status
	if style.is_empty():
		var irradiance := sun.light_color.srgb_to_linear() * sun.light_energy
		style = PackedFloat32Array([0, 0, 0, 0, 0.40, 0.15, 0.09, 0.0,
			irradiance.r, irradiance.g, irradiance.b, float(sun.shadow_enabled)])
	if status == "active" and terrain.reference_order_gpu and terrain.ordered_light != light_pass:
		terrain.ordered_light = light_pass
	var static_casts := not terrain.reference_order_gpu or (terrain.cast_shadows \
		and (sun.shadow_caster_mask & terrain.render_layers) != 0)
	var frame := [region, direction, wave, entry_shadows, style, moving, project, static_casts, resolution if project else 0, rays if project else 0]
	if frame != _frame:
		_frame = frame
		scheduled_updates += 1
		light_pass.schedule(direction, region, wave, entry_shadows, style, moving, project, static_casts, resolution, rays)
	var shadow := {}
	if (not receivers.is_empty() or not _projected_receivers.is_empty()) \
			and status == "active" and sun.shadow_enabled and terrain.reference_order_gpu \
			and terrain.rendering_counts().get("ordered_gpu", {}).get("status") == "active":
		shadow = light_pass.shadow_binding()
		if not shadow.is_empty():
			shadow["to_source"] = inverse
			shadow["sun_direction"] = sun.global_basis.z.normalized()
	var bound: Array[BezierWetReceiverMaterial] = []
	var participants := receivers + _projected_receivers
	for index in mini(participants.size(), 128):
		var receiver := participants[index]
		if receiver != null and not bound.has(receiver) and receiver.bind_shadow(self, shadow, sun):
			bound.append(receiver)
	for receiver in _bound_receivers:
		if not bound.has(receiver):
			receiver.release_shadow(self)
	_bound_receivers = bound
	return status
