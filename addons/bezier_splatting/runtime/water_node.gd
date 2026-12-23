class_name BezierWater3D
extends Node3D
## One bounded analytical water body. Coordinates are local source units.
const Wave = preload("res://addons/bezier_splatting/runtime/water_wave.gd")
const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const Surface = preload("res://addons/bezier_splatting/rendering/water_surface.gdshader")
const DepthSurface = preload("res://addons/bezier_splatting/rendering/water_depth.gdshader")
const ResolvedSurface = preload("res://addons/bezier_splatting/rendering/water_resolved.gdshader")
const DirectSurface = preload("res://addons/bezier_splatting/rendering/water_direct.gdshader")
const ReflectionView = preload("res://addons/bezier_splatting/rendering/planar_reflection.gd")
const GPUResolve = preload("res://addons/bezier_splatting/rendering/direct_water/resolve_effect.gd")
const WorldExplorer = preload("res://addons/bezier_splatting/rendering/world_explorer_plan.gd")
const MAX_CHARTS := 4096
enum OpticalMode { OPAQUE, DIRECT, RESOLVED, GPU_RESOLVED }
const DEPTH_PRIORITY := -100
const OPTICAL_PRIORITY := -99
const INSTANCE_FLOATS := 16

@export var body_id: String = "water"
@export var material_id: String = "water-color"
@export var extent := Rect2(-4, -4, 8, 8)
@export var level: float = 0.15
@export_range(0, 1000) var amplitude: float = 1.0
@export var flat: bool = false
@export var animated: bool = true
@export var wave_time: float = 0.0
@export var color: Color = Color(0.05, 0.35, 0.55)
@export_range(0, 1) var roughness: float = 0.25
@export var geometry_only: bool = false
@export_group("Water Optics")
@export var optical_mode: OpticalMode = OpticalMode.RESOLVED
@export var reference_port: bool = false
@export_range(0.0, 3.0) var refraction_amount: float = 1.0
@export var tint_enabled: bool = true
@export var absorption := Vector3(0.20, 0.07, 0.045)
@export var reflection_fallback := Color(0.59, 0.75, 0.79)
@export var optical_sun: DirectionalLight3D
@export_group("Planar Reflection")
@export var reflection_enabled: bool = false
@export var reflection_cache: bool = true
## Minimum frame interval for camera-motion or forced refreshes of the mirror.
## Scene, projection and size changes always refresh immediately.
@export_range(1, 120) var reflection_interval_frames: int = 1
@export_range(0.1, 1.0) var reflection_scale: float = 0.5
@export_range(1.0, 2048.0) var reflection_distance: float = 128.0
@export_range(0.0, 3.0) var reflection_distortion: float = 1.0
## Bump for procedural or in-place inputs that do not emit Resource.changed.
@export var reflection_scene_revision: int
@export var reflection_meshes: Array[MeshInstance3D] = []
@export var reflection_lights: Array[Light3D] = []
@export_group("")
@export var terrain: BezierTerrain3D
@export var grid := Vector2i(8, 8)
@export_range(1, 64) var minimum_density: int = 8
@export_range(1, 64) var maximum_density: int = 40
@export_range(0.01, 8) var pixel_error: float = 1.25
@export var adaptive: bool = true
@export var reference_triangles: bool = false
@export var dry_culling: bool = true
@export var view_culling: bool = true
@export_range(1, Plan.MAX_CELLS) var cell_budget: int = Plan.MAX_CELLS

var _plan := Plan.new()
var _active: Dictionary[int, GeometryInstance3D] = {}
var _densities: Dictionary[int, int] = {}
var _reference_meshes: Dictionary[int, ArrayMesh] = {}
var _group_members: Dictionary[int, PackedInt32Array] = {}
var _quad_corners: PackedVector2Array
var _submitted: int
var _stats: Dictionary = {}
var _configuration: Array = []
var _view: Array = []
var _chart_size: Vector2
var _dry: int
var _render_grid := Vector2i.ZERO
var _valid: bool
var _follow_terrain: bool
var _material_signature: Array = []
var _effective_mode: OpticalMode = OpticalMode.OPAQUE
var _reflection: ReflectionView
var _reflection_state: Array = []
var _reflection_status := "disabled"
var _resume_pending: bool
var _gpu: GPUResolve
var _gpu_camera: Camera3D
var _gpu_compositor: Compositor
var _previous_compositor: Compositor
var _gpu_charts: PackedInt32Array
var _gpu_draws: Array[Vector3i]
var _gpu_fault: String
var _world_explorer := WorldExplorer.new()
var _v9_water_active: bool
var _reference_replay := OS.get_cmdline_user_args().has("--performance-v9-replay")

func _ready() -> void:
	add_to_group("bezier_water_bodies")
	process_priority = 50

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		_resume_pending = true

func _exit_tree() -> void:
	_detach_gpu()

## Optional debug readback source. The runtime does not read this texture to CPU.
func reflection_texture() -> ViewportTexture:
	return _reflection.get_texture() if is_instance_valid(_reflection) and _reflection_status == "active" else null

func reflection_stats() -> Dictionary:
	return _reflection.stats() if is_instance_valid(_reflection) and _reflection_status == "active" else {"status":_reflection_status}

func effective_amplitude() -> float:
	return 0.0 if flat else amplitude

func sample(point: Vector2, time: float = NAN) -> Wave.Sample:
	if not _valid_settings() or not point.is_finite() or not (
			point.x >= extent.position.x and point.x <= extent.end.x and
			point.y >= extent.position.y and point.y <= extent.end.y):
		return null
	var seconds := wave_time if is_nan(time) else time
	if not is_finite(seconds):
		return null
	return Wave.sample(point, seconds, effective_amplitude(), level)

func sample_height(point: Vector2, time: float = NAN) -> float:
	var hit := sample(point, time)
	return hit.height if hit != null else NAN

func local_bounds() -> AABB:
	var height := Wave.height_bound(effective_amplitude())
	return AABB(Vector3(extent.position.x, level-height, extent.position.y),
		Vector3(extent.size.x, height*2.0, extent.size.y))

func rendering_counts() -> Dictionary:
	var result := _stats.duplicate()
	if _gpu != null:
		result["gpu_resolve"] = _gpu.stats()
	return result

## Conservative proof for the current water/terrain pair, independent of visibility.
func entirely_dry() -> bool:
	return _valid and _dry == _render_grid.x * _render_grid.y

## Recreate owned targets and chart materials after an explicit renderer reset.
func invalidate_render_targets() -> void:
	_detach_gpu()
	_gpu_fault = ""
	_reflection_state.clear()
	for instance: GeometryInstance3D in _active.values():
		_bind_reflection(instance.material_override as ShaderMaterial)
	if is_instance_valid(_reflection):
		_reflection.free()
		_reflection = null
	_reflection_status = "invalidated"
	_configuration.clear()

## This is the initial single-sample Mobile optical contract from ADR-0002.
## Geometry remains available if that viewport cannot supply resolved opaque depth.
func optical_capabilities() -> Dictionary:
	var viewport := get_viewport() if is_inside_tree() else null
	var backend := RenderingServer.get_current_rendering_method()
	var supported := backend != "mobile" or viewport == null or viewport.msaa_3d == Viewport.MSAA_DISABLED
	if optical_mode == OpticalMode.GPU_RESOLVED and not geometry_only:
		var reason := _gpu_limit(viewport, backend)
		return {"backend":backend, "opaque_depth_available":supported, "requested_mode":optical_mode,
			"effective_mode":OpticalMode.GPU_RESOLVED if reason.is_empty() else (OpticalMode.RESOLVED if supported else OpticalMode.OPAQUE),
			"status":"experimental" if reason.is_empty() else "unsupported", "reason":reason}
	return {"backend":backend, "opaque_depth_available":supported,
		"requested_mode":optical_mode, "effective_mode":_mode_for(supported),
		"status":"disabled" if optical_mode == OpticalMode.OPAQUE or geometry_only else ("supported" if supported else "unsupported"),
		"reason":"" if supported else "Mobile MSAA depth is unavailable; use single sample for water optics."}

func _mode_for(supported: bool) -> OpticalMode:
	return optical_mode if supported and not geometry_only else OpticalMode.OPAQUE

func _gpu_limit(viewport: Viewport, backend: String) -> String:
	if not _gpu_fault.is_empty():
		return _gpu_fault
	if backend != "forward_plus" or RenderingServer.get_rendering_device() == null:
		return "Experimental direct GPU water requires graphical Forward+."
	if viewport == null or viewport.msaa_3d != Viewport.MSAA_DISABLED or viewport.use_xr or reference_triangles:
		return "Experimental direct GPU water requires a single-sample, non-XR splat viewport."
	var camera := viewport.get_camera_3d()
	if camera == null:
		return "Experimental direct GPU water requires an active camera."
	if camera.compositor != null and camera.compositor != _gpu_compositor:
		for effect: CompositorEffect in camera.compositor.compositor_effects:
			if effect is GPUResolve:
				return "The active camera already has an experimental water body."
	return ""

func _valid_settings() -> bool:
	return (not body_id.is_empty() and not material_id.is_empty() and extent.position.is_finite() and extent.size.is_finite()
		and extent.end.is_finite() and extent.size.x > 0 and extent.size.y > 0
		and extent.position.abs().x <= 1e6 and extent.position.abs().y <= 1e6
		and extent.end.abs().x <= 1e6 and extent.end.abs().y <= 1e6
		and is_finite(level) and absf(level) <= 1e6 and is_finite(amplitude)
		and amplitude >= 0 and amplitude <= 1000 and grid.x > 0 and grid.y > 0
		and int(grid.x) * int(grid.y) <= MAX_CHARTS and is_finite(pixel_error)
		and is_finite(wave_time))

func _overlaps() -> bool:
	# Same world, projected bounds. Reject later bodies deterministically, including duplicate IDs.
	var hull := global_transform * local_bounds()
	var footprint := Rect2(Vector2(hull.position.x, hull.position.z), Vector2(hull.size.x, hull.size.z))
	for other: Node in get_tree().get_nodes_in_group("bezier_water_bodies"):
		if other == self or not other is BezierWater3D or other.get_instance_id() > get_instance_id():
			continue
		var body := other as BezierWater3D
		if body.get_world_3d() != get_world_3d() or not body._valid_settings() or not body.global_transform.is_finite():
			continue
		var bounds := body.global_transform * body.local_bounds()
		if body.body_id == body_id or footprint.intersects(Rect2(Vector2(bounds.position.x, bounds.position.z),
				Vector2(bounds.size.x, bounds.size.z))):
			return true
	return false

func _process(delta: float) -> void:
	var start := Time.get_ticks_usec()
	if _resume_pending:
		_resume_pending = false
		invalidate_render_targets()
	if animated:
		wave_time += delta
	var camera := get_viewport().get_camera_3d()
	var terrain_revision := terrain.terrain_revision if is_instance_valid(terrain) else -1
	var terrain_transform := terrain.geometry_to_world() if is_instance_valid(terrain) and terrain.is_inside_tree() else Transform3D.IDENTITY
	var source_ready := not _follow_terrain or (is_instance_valid(terrain) and terrain.is_inside_tree() and terrain.is_configured())
	if _follow_terrain and source_ready and global_transform != terrain_transform:
		global_transform = terrain_transform
	var valid := source_ready and _valid_settings() and global_transform.is_finite() and absf(global_transform.basis.determinant()) > 1e-12 and not _overlaps()
	var can_dry := dry_culling and _terrain_can_cull(camera)
	if optical_mode != OpticalMode.GPU_RESOLVED:
		_gpu_fault = ""
	elif _gpu != null:
		var status: String = _gpu.stats().status
		if status != "active" and status != "pending":
			_gpu_fault = "Experimental direct GPU water: " + status + "."
	_effective_mode = optical_capabilities().effective_mode
	var signature := [valid, body_id, extent, grid, level, amplitude, flat, dry_culling, reference_triangles,
		global_transform, terrain, terrain_revision, terrain_transform, can_dry, _effective_mode, reference_port]
	if signature != _configuration:
		_configuration = signature
		_rebuild(valid, can_dry)
	if not is_visible_in_tree():
		_detach_gpu()
		if not _active.is_empty():
			_rebuild(valid, can_dry)
		_view.clear()
		_stats = {"status":"hidden","splats":0,"batch_submissions":0,"depth_submissions":0,"optical_submissions":0}
		_update_reflection(null, Vector2.ZERO)
		return
	if not _valid or camera == null:
		_detach_gpu()
		_update_reflection(null, Vector2.ZERO)
		return
	var framebuffer := get_viewport().get_visible_rect().size * get_viewport().scaling_3d_scale
	var view := [camera.get_instance_id(), camera.get_camera_transform(), camera.projection,
		camera.fov, camera.size, camera.near, camera.far, camera.keep_aspect, camera.frustum_offset,
		framebuffer, minimum_density, maximum_density, pixel_error, adaptive, view_culling, cell_budget]
	if view != _view:
		_view = view
		_submit(camera, framebuffer)
	_update_reflection(camera, framebuffer)
	var solar := _optical_sun_direction()
	if _effective_mode == OpticalMode.GPU_RESOLVED and _submitted > 0:
		_publish_gpu(camera, solar)
	else:
		_detach_gpu()
	var material_signature := [wave_time, color, roughness, geometry_only, refraction_amount,
		tint_enabled, absorption, reflection_fallback, solar]
	if material_signature != _material_signature:
		_material_signature = material_signature
		for instance: GeometryInstance3D in _active.values():
			_apply_material_parameters(instance.material_override as ShaderMaterial)
	_stats["cpu_update_usec"] = Time.get_ticks_usec()-start

func _detach_gpu() -> void:
	if _gpu == null:
		return
	if is_instance_valid(_gpu_camera) and _gpu_camera.compositor == _gpu_compositor:
		_gpu_camera.compositor = _previous_compositor
	_gpu.release()
	_gpu = null
	_gpu_camera = null
	_gpu_compositor = null
	_previous_compositor = null

func _publish_gpu(camera: Camera3D, solar: Vector3) -> void:
	if _gpu_camera != camera or camera.compositor != _gpu_compositor:
		_detach_gpu()
		_gpu = GPUResolve.new()
		_gpu_camera = camera
		_previous_compositor = camera.compositor
		_gpu_compositor = Compositor.new()
		var effects: Array[CompositorEffect] = []
		if _previous_compositor != null:
			effects.assign(_previous_compositor.compositor_effects)
		effects.append(_gpu)
		_gpu_compositor.compositor_effects = effects
		camera.compositor = _gpu_compositor
	var reflect := not _reflection_state.is_empty()
	var base := color.srgb_to_linear()
	var sky := reflection_fallback.srgb_to_linear()
	var absorb := absorption.clamp(Vector3.ZERO, Vector3.ONE * 10.0) if absorption.is_finite() else Vector3.ZERO
	var refract_amount := clampf(refraction_amount, 0.0, 3.0) if is_finite(refraction_amount) else 0.0
	_gpu.publish({"charts": _gpu_charts, "draws": _gpu_draws, "transform": global_transform,
		"tangent_water": _v9_water_active,
		"reflection_texture": (_reflection_state[0] as ViewportTexture).get_rid() if reflect else RID(),
		"reflection_projection": _reflection_state[1] if reflect else Projection.IDENTITY,
		"parameters": PackedFloat32Array([
			level, effective_amplitude(), wave_time, _render_grid.x,
			extent.position.x, extent.position.y, _chart_size.x, _chart_size.y,
			extent.position.x, extent.position.y, extent.end.x, extent.end.y,
			base.r, base.g, base.b, base.a, sky.r, sky.g, sky.b, sky.a,
			absorb.x, absorb.y, absorb.z, refract_amount, solar.x, solar.y, solar.z, float(tint_enabled),
			_reflection_state[3] if reflect else 0.0, float(reflect),
			float(camera.projection == Camera3D.PROJECTION_ORTHOGONAL), float(_v9_water_active)])})

func _update_reflection(camera: Camera3D, framebuffer: Vector2) -> void:
	var reason := "disabled"
	var state: Array = []
	if reflection_enabled:
		reason = "no visible optical water"
		if camera != null and is_visible_in_tree() and _submitted > 0 and _effective_mode != OpticalMode.OPAQUE:
			var up := (global_transform.basis.inverse().transposed()*Vector3.UP).normalized()
			var plane := Plane(up, global_transform*Vector3(0.0,level,0.0))
			var eye := camera.get_camera_transform().origin
			var bounds := global_transform*local_bounds()
			var distance := eye.distance_to(eye.clamp(bounds.position,bounds.end))
			var limit := clampf(reflection_distance, 1.0, 2048.0) if is_finite(reflection_distance) else 1.0
			reason = "below mean plane or out of range"
			if plane.distance_to(eye)>0.001 and distance<limit:
				reason = "active"
				if not is_instance_valid(_reflection):
					_reflection = ReflectionView.new()
					_reflection.name = "PlanarReflection"
					add_child(_reflection)
				var scale := clampf(reflection_scale,0.1,1.0) if is_finite(reflection_scale) else 0.5
				_reflection.refresh(camera, plane, framebuffer, scale, camera.far if reference_port else limit, reflection_cache,
					reflection_scene_revision, terrain, reflection_meshes, reflection_lights,
					clampi(reflection_interval_frames,1,120))
				var distortion := clampf(reflection_distortion,0.0,3.0) if is_finite(reflection_distortion) else 0.0
				state = [_reflection.get_texture(), _reflection.projection_from_world(), global_transform, distortion]
	if reason != "active" and is_instance_valid(_reflection):
		_reflection.pause()
		_reflection.free()
		_reflection = null
	_reflection_status = reason
	if state != _reflection_state:
		_reflection_state = state
		for instance: GeometryInstance3D in _active.values():
			_bind_reflection(instance.material_override as ShaderMaterial)

func _bind_reflection(material: ShaderMaterial) -> void:
	if material.shader == Surface:
		return
	var optical := material.next_pass as ShaderMaterial if material.next_pass != null else material
	optical.set_shader_parameter("reflection_available", not _reflection_state.is_empty())
	if _reflection_state.is_empty():
		optical.set_shader_parameter("planar_reflection", null)
		return
	optical.set_shader_parameter("planar_reflection", _reflection_state[0])
	optical.set_shader_parameter("reflection_from_world", _reflection_state[1])
	optical.set_shader_parameter("water_to_world", _reflection_state[2])
	optical.set_shader_parameter("reflection_distortion", _reflection_state[3])

func _rebuild(valid: bool, can_dry: bool) -> void:
	for instance: GeometryInstance3D in _active.values():
		instance.free()
	_active.clear()
	_densities.clear()
	_reference_meshes.clear()
	_group_members.clear()
	_submitted = 0
	_view.clear()
	_plan = Plan.new()
	_dry = 0
	_valid = valid
	_stats = {"status": "invalid or overlapping water body"}
	if not valid:
		return
	var v9 := reference_port and _effective_mode == OpticalMode.GPU_RESOLVED
	_render_grid = Vector2i((extent.size / 4.0).ceil()).clamp(Vector2i(6, 6), Vector2i(48, 48)) if v9 else grid
	_chart_size = extent.size / Vector2(_render_grid)
	var displacement := Wave.height_bound(effective_amplitude())
	var curvature := Wave.curvature_bound(effective_amplitude())
	var chunk := Plan.Chunk.new()
	for z in _render_grid.y:
		for x in _render_grid.x:
			var origin := extent.position + Vector2(x, z) * _chart_size
			if can_dry and _dry_chart(Rect2(origin, _chart_size), level + displacement + (0.06 if v9 else 0.0),
					Vector2i(x, z) if v9 else Vector2i(-1, -1)):
				_dry += 1
				continue
			var chart := Plan.Chart.new()
			chart.index = z * _render_grid.x + x
			chart.bounds = AABB(Vector3(origin.x, level-displacement, origin.y),
				Vector3(_chart_size.x, 2*displacement, _chart_size.y))
			chart.error = curvature * _chart_size.length_squared() * 0.5
			chart.curvature = chart.error
			chart.midpoint_height = level
			chunk.charts.append(chart)
			_plan.chart_count += 1
			if chunk.charts.size() == 36:
				_plan.chunks.append(chunk)
				chunk = Plan.Chunk.new()
	if not chunk.charts.is_empty():
		_plan.chunks.append(chunk)
	if v9:
		_world_explorer.water_tiles = true
		_world_explorer.rebuild(_plan.chunks, _render_grid.x * _render_grid.y)

func _dry_chart(rect: Rect2, maximum_height: float, v9_tile: Vector2i) -> bool:
	# Only prove dryness when the terrain and water share the exact source frame.
	# Otherwise rely on native depth. Every intersected terrain control hull must be dry.
	var asset := terrain.asset
	var bounds := asset.bounds_in_source_units()
	var origin := Vector2(bounds[0], bounds[2])
	var domain := Rect2(origin, Vector2(bounds[3]-bounds[0], bounds[5]-bounds[2]))
	if not domain.encloses(rect):
		return false
	var step := asset.patch_size_in_source_units()
	var dimensions := asset.grid_dimensions()
	var first := Vector2i(((rect.position-origin)/step).floor()).clamp(Vector2i.ZERO, dimensions-Vector2i.ONE)
	var upper := (rect.end-origin)/step
	var last := Vector2i(upper.floor()).clamp(Vector2i.ZERO, dimensions-Vector2i.ONE)
	var tolerance := 0.0001
	if v9_tile.x >= 0 and domain == extent:
		# Half-open overlap in integer grid space, as in the frozen water tile list.
		@warning_ignore("integer_division")
		first = (v9_tile * dimensions) / _render_grid
		@warning_ignore("integer_division")
		last = ((v9_tile + Vector2i.ONE) * dimensions + _render_grid - Vector2i.ONE) / _render_grid - Vector2i.ONE
		tolerance = 0.0
	for z in range(first.y, last.y+1):
		for x in range(first.x, last.x+1):
			for height: float in asset.patch_heights(z*dimensions.x+x):
				if height <= maximum_height + tolerance:
					return false
	return true

func _submit(camera: Camera3D, framebuffer: Vector2) -> void:
	var started := Time.get_ticks_usec()
	var maximum := clampi(maximum_density, 1, 64)
	var reference := {"status":"disabled"}
	if reference_port and _effective_mode == OpticalMode.GPU_RESOLVED:
		reference = _world_explorer.plan(camera, global_transform, framebuffer, maximum,
			maxf(pixel_error, 0.01), true, view_culling, Vector4.ZERO)
	_v9_water_active = reference.status == "active"
	var planned: Dictionary
	var candidates: Array[Plan.Candidate] = []
	var wanted: Dictionary[int, int] = {}
	if _v9_water_active:
		planned = reference
		for index: int in reference.order:
			wanted[index] = reference.selection[index]
	else:
		planned = _plan.plan(camera, global_transform, framebuffer, clampi(minimum_density, 1, maximum),
			maximum, maxf(pixel_error, 0.01), adaptive, view_culling, false, cell_budget)
		candidates = planned.candidates
		for candidate in candidates:
			wanted[candidate.chart.index] = candidate.resolution
	var planning_usec := Time.get_ticks_usec() - started
	var mesh_stats: Dictionary
	if _effective_mode == OpticalMode.GPU_RESOLVED:
		var bins := _group_payloads(wanted, reference.order if _v9_water_active else [])
		_gpu_charts = PackedInt32Array()
		_gpu_draws = []
		for density: int in bins:
			var payload := PackedInt32Array(bins[density])
			@warning_ignore("integer_division")
			var draw := Vector3i(density, _gpu_charts.size() / 4, payload.size() / 4)
			_gpu_draws.append(draw)
			_gpu_charts.append_array(payload)
		_submitted = _gpu_draws.size()
	elif reference_triangles:
		_submit_reference(candidates, wanted)
		_submitted = _active.size()
	else:
		mesh_stats = _submit_groups(wanted)
	_stats = planned.stats
	if _v9_water_active and _reference_replay:
		var ordered: Array[Vector2i] = []
		for index: int in reference.order:
			ordered.append(Vector2i(index, wanted[index]))
		_stats["replay"] = ordered
	_stats.merge({"status":"ready", "patches":_render_grid.x*_render_grid.y, "dry_patches":_dry,
		"reference_port_status":reference.status,
		"frustum_culled_patches":_stats.get("culled_patches", _plan.chart_count-_stats.visible_patches), "splats":0 if reference_triangles else _stats.cells,
		"carrier_triangles":0 if reference_triangles else _stats.cells*2,
		"reference_triangles":_stats.cells*2 if reference_triangles else 0, "batch_submissions":_submitted}, true)
	var gpu := _effective_mode == OpticalMode.GPU_RESOLVED
	var depth_draws := _submitted if gpu or _effective_mode == OpticalMode.RESOLVED else 0
	var optical_draws := int(_submitted > 0) if gpu else (_submitted if _effective_mode != OpticalMode.OPAQUE else 0)
	_stats.merge({"optical_mode":_effective_mode, "depth_submissions":depth_draws,
		"optical_submissions":optical_draws,
		"total_submissions":_submitted+depth_draws if not gpu else depth_draws+optical_draws*2,
		"total_raster_triangles":_stats.cells*2*(2 if depth_draws > 0 and not gpu else 1)+int(gpu)*optical_draws*2,
		"planning_usec":planning_usec, "submission_usec":Time.get_ticks_usec()-started-planning_usec})
	_stats.merge(mesh_stats)

func _edge_densities(index: int, n: int, wanted: Dictionary[int, int]) -> Vector4i:
	var x := index % _render_grid.x
	return Vector4i(mini(n, wanted.get(index-1, n)) if x > 0 else n,
		mini(n, wanted.get(index+1, n)) if x < _render_grid.x-1 else n,
		mini(n, wanted.get(index-_render_grid.x, n)), mini(n, wanted.get(index+_render_grid.x, n)))

func _group_payloads(wanted: Dictionary[int, int], near_order: Array = []) -> Dictionary[int, Array]:
	var bins: Dictionary[int, Array] = {}
	var indices := wanted.keys() if near_order.is_empty() else near_order
	if near_order.is_empty():
		indices.sort()
	for index in indices:
		var density := wanted[index]
		if not bins.has(density):
			bins[density] = []
		var payload := bins[density]
		# The v9 water density is monotonic by distance since all tiles have the
		# same curvature. Binning adjacent densities retains the source order.
		var edges := Vector4i.ZERO if _v9_water_active else _edge_densities(index, density, wanted)
		for side in 4:
			payload.append(((index >> (side*4)) & 15)*128 + edges[side])
	return bins

func _submit_groups(wanted: Dictionary[int, int]) -> Dictionary:
	var bins := _group_payloads(wanted)
	for density in _active:
		if not bins.has(density):
			(_active[density] as MultiMeshInstance3D).visible = false
	_submitted = bins.size()
	var allocated := 0
	var uploaded := 0
	for density in bins:
		if not _active.has(density):
			_active[density] = _create_group(density)
		var instance := _active[density] as MultiMeshInstance3D
		instance.visible = true
		var payload := PackedInt32Array(bins[density])
		if _group_members.get(density) == payload:
			continue
		var batch := instance.multimesh
		@warning_ignore("integer_division")
		var count := payload.size()/4
		if batch.instance_count < count:
			batch.instance_count = nearest_po2(count)
			allocated += batch.instance_count * INSTANCE_FLOATS * 4
		var buffer := PackedFloat32Array()
		buffer.resize(batch.instance_count * INSTANCE_FLOATS)
		for i in count:
			var column := i * INSTANCE_FLOATS
			buffer[column] = 1.0
			buffer[column + 5] = 1.0
			buffer[column + 10] = 1.0
			for side in 4:
				buffer[column + 12 + side] = payload[i*4 + side]
		batch.buffer = buffer
		batch.visible_instance_count = count
		uploaded += buffer.size() * 4
		_group_members[density] = payload
	return {"instance_upload_bytes": uploaded, "instance_allocation_bytes": allocated}

func _create_group(density: int) -> MultiMeshInstance3D:
	if _quad_corners.is_empty():
		_quad_corners = Batches.quad_corners()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = Batches._reference_grid(density, _quad_corners)
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = batch
	instance.custom_aabb = local_bounds().grow(0.0001)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.material_override = _make_chart_material(extent.position, density, _render_grid.x)
	add_child(instance)
	return instance

func _submit_reference(candidates: Array[Plan.Candidate], wanted: Dictionary[int, int]) -> void:
	for index: int in _active.keys():
		if not wanted.has(index):
			_active[index].free()
			_active.erase(index)
			_densities.erase(index)
	for candidate in candidates:
		var chart := candidate.chart
		var index := chart.index
		var n := candidate.resolution
		if not _active.has(index) or _densities[index] != n:
			if _active.has(index):
				_active[index].free()
			var hull := chart.bounds.grow(0.0001)
			var instance := MeshInstance3D.new()
			if not _reference_meshes.has(n):
				_reference_meshes[n] = Batches._reference_grid(n)
			instance.mesh = _reference_meshes[n]
			instance.custom_aabb = hull
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var material := _make_chart_material(Vector2(chart.bounds.position.x, chart.bounds.position.z), n, 0)
			instance.material_override = material
			add_child(instance)
			_active[index] = instance
			_densities[index] = n
		var edges := _edge_densities(index, n, wanted)
		var material := _active[index].material_override as ShaderMaterial
		material.set_shader_parameter("edge_density", edges)
		if material.next_pass != null:
			(material.next_pass as ShaderMaterial).set_shader_parameter("edge_density", edges)

func _make_chart_material(origin: Vector2, n: int, columns: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	match _effective_mode:
		OpticalMode.RESOLVED:
			material.shader = DepthSurface
			material.render_priority = DEPTH_PRIORITY
			var optical := ShaderMaterial.new()
			optical.shader = ResolvedSurface
			optical.render_priority = OPTICAL_PRIORITY
			material.next_pass = optical
		OpticalMode.DIRECT:
			material.shader = DirectSurface
			material.render_priority = OPTICAL_PRIORITY
		_:
			material.shader = Surface
	var passes: Array[ShaderMaterial] = [material]
	if material.next_pass != null:
		passes.append(material.next_pass as ShaderMaterial)
	for pass_material in passes:
		bind_wave_state(pass_material)
		pass_material.set_shader_parameter("chart_origin", origin)
		pass_material.set_shader_parameter("chart_columns", columns)
		pass_material.set_shader_parameter("chart_extent", _chart_size)
		pass_material.set_shader_parameter("resolution", n)
		pass_material.set_shader_parameter("splats", false)
		if pass_material.shader == DirectSurface or pass_material.shader == ResolvedSurface:
			pass_material.set_shader_parameter("world_to_water", global_transform.affine_inverse())
			pass_material.set_shader_parameter("water_extent", Vector4(extent.position.x, extent.position.y, extent.end.x, extent.end.y))
	_apply_material_parameters(material)
	_bind_reflection(material)
	return material

func _terrain_can_cull(camera: Camera3D) -> bool:
	return (is_instance_valid(terrain) and terrain.is_inside_tree() and terrain.is_configured()
		and terrain.get_world_3d() == get_world_3d() and terrain.is_visible_in_tree()
		and terrain.geometry_to_world() == global_transform and terrain.surface_mode == 0
		and terrain.rendering_counts().get("patches", 0) > 0
		and camera != null and (camera.cull_mask & terrain.render_layers) != 0)

## Copy a portable water record into this body. The source must have an explicit
## placement selected. Reapply after replacing its authored water definition.
func install_from_terrain(source: BezierTerrain3D, id: String) -> Error:
	if not is_inside_tree() or not is_instance_valid(source) or not source.is_configured() or not source.is_inside_tree():
		return ERR_UNCONFIGURED
	var metadata := source.asset.metadata()
	for record: Dictionary in metadata.water:
		if record.id != id or record.terrainInstanceId != source.placement_id:
			continue
		for material: Dictionary in metadata.materials:
			if material.id != record.materialId:
				continue
			var bounds := source.asset.bounds_in_source_units()
			var channels: Array = material.baseColor
			body_id = id
			material_id = material.id
			extent = Rect2(bounds[0], bounds[2], bounds[3]-bounds[0], bounds[5]-bounds[2])
			level = record.level
			amplitude = record.waveAmplitude
			color = Color(channels[0], channels[1], channels[2], channels[3])
			roughness = material.roughness
			terrain = source
			_follow_terrain = true
			global_transform = source.geometry_to_world()
			return OK
	return ERR_DOES_NOT_EXIST

## Bind the exact body state to another pass using water_wave.gdshaderinc.
## Effects should call this with the same frame's wave_time as the surface.
func bind_wave_state(material: ShaderMaterial) -> void:
	Wave.bind(material)
	material.set_shader_parameter("water_level", level)
	material.set_shader_parameter("wave_amplitude", effective_amplitude())
	# Allow for float rounding when the shader accumulates waves onto a large level.
	material.set_shader_parameter("wave_height_bound", Wave.height_bound(effective_amplitude())
		+ maxf(0.0001, absf(level) * 0.000001))
	material.set_shader_parameter("wave_time", wave_time)

func _optical_sun_direction() -> Vector3:
	return optical_sun.global_basis.z.normalized() if is_instance_valid(optical_sun) \
		and optical_sun.is_inside_tree() and optical_sun.is_visible_in_tree() else Vector3.ZERO

func _apply_material_parameters(material: ShaderMaterial) -> void:
	material.set_shader_parameter("wave_time", wave_time)
	if material.shader == Surface:
		material.set_shader_parameter("water_color", color)
		material.set_shader_parameter("roughness", roughness)
		material.set_shader_parameter("geometry_only", geometry_only)
		return
	var optical := material.next_pass as ShaderMaterial if material.next_pass != null else material
	optical.set_shader_parameter("wave_time", wave_time)
	optical.set_shader_parameter("water_color", color)
	optical.set_shader_parameter("refraction_amount", clampf(refraction_amount, 0.0, 3.0) if is_finite(refraction_amount) else 0.0)
	optical.set_shader_parameter("tint_enabled", tint_enabled)
	optical.set_shader_parameter("absorption", absorption.clamp(Vector3.ZERO, Vector3.ONE*10.0) if absorption.is_finite() else Vector3.ZERO)
	optical.set_shader_parameter("reflection_fallback", reflection_fallback)
	optical.set_shader_parameter("optical_sun", _optical_sun_direction())
