extends Node3D
## One plan per viewport camera. Native geometry handles final per-pass culling.
const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const WorldExplorer = preload("res://addons/bezier_splatting/rendering/world_explorer_plan.gd")
const WorldExplorerShader = preload("res://addons/bezier_splatting/rendering/terrain_v9.gdshader")
const WorldExplorerReflection = preload("res://addons/bezier_splatting/rendering/terrain_v9_reflection.gdshader")
const OrderedDraw = preload("res://addons/bezier_splatting/rendering/ordered_terrain/draw_effect.gd")
const LightSpace = preload("res://addons/bezier_splatting/rendering/v9_light/projected_pass.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const Source = preload("res://addons/bezier_splatting/rendering/terrain_surface.gdshader")
const NativeScene = preload("res://addons/bezier_splatting/rendering/native_scene.gd")
const MaterialBinding = preload("res://addons/bezier_splatting/rendering/terrain_material_binding.gd")
const LightBinding = preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")
const Grouped = preload("res://addons/bezier_splatting/rendering/terrain_groups.gd")
const GroupedShader = preload("res://addons/bezier_splatting/rendering/terrain_grouped.gdshader")
const ReflectionShader = preload("res://addons/bezier_splatting/rendering/terrain_reflection.gdshader")
const GroupedReflectionShader = preload("res://addons/bezier_splatting/rendering/terrain_grouped_reflection.gdshader")
const CHUNK_SIZE: int = Grouped.CHUNK_SIZE

var minimum: int=4
var maximum: int=32
var pixel_error: float=0.35
var adaptive: bool=true
var cull: bool=true
var shadow_casters: bool=false
var render_layers: int = 1
var cast_shadows: bool = true
var budget: int=Plan.MAX_CELLS
var batch_submissions: bool = false
var _plan:=Plan.new()
var _records: Array[Grouped.Patch] = []
var _grouped := Grouped.new()
var _active: Dictionary={}
var _resolutions: Dictionary={}
var _edge_densities: Dictionary = {}
var _quad:=QuadMesh.new()
var _meshes: Dictionary = {}
var _step: float
var _origin: Vector2
var _dimensions: Vector2i
var _color: Color
var _roughness: float
var _metallic: float
var _exact: bool=true
var _cells: bool
var _normal_view: bool
var _coverage: bool
var _surface_mode: int
var _seam_diagnostic: int
var _material_binding: MaterialBinding
var _projected_light: LightBinding
var _reflection_plane: Vector4
var _last_view: Array=[]
var _stats: Dictionary={}
var _reference_carrier_bytes: int
var _pending_reference_coefficients: int
var _view_updates: int
var reference_port: bool
var reference_order_gpu: bool
var ordered_light: LightSpace
var mirror_source: Camera3D
var _ordered_camera: Camera3D
var _ordered_effect: OrderedDraw
var _reference_plan := WorldExplorer.new()
var _reference_visible := Grouped.new()
var _reference_shadows := Grouped.new()
var _reference_ready: bool
var _reference_status := "disabled"
var _shadow_density_limit: int
var _shadow_selection: PackedInt32Array
var _shadow_cells: int
var _reference_replay := OS.get_cmdline_user_args().has("--performance-v9-replay")

func configure(grid: Grid,origin: Vector2,step: float,dimensions: Vector2i,color: Color,
		roughness: float,metallic: float) -> bool:
	if grid==null or dimensions.x<1 or dimensions.y<1 or step<=0:
		return false
	_step=step
	_origin = origin
	_dimensions = dimensions
	_color=color
	_roughness=roughness
	_metallic=metallic
	for z in dimensions.y:
		for x in dimensions.x:
			var patch:=grid.patch_at(z*dimensions.x+x)
			if patch==null:
				return false
			var record := Grouped.Patch.new()
			record.origin=Vector3(origin.x+x*step,0,origin.y+z*step)
			record.material_offset = Vector2(x * step, z * step)
			record.chart = Plan.Chart.new()
			record.chart.index = z*dimensions.x+x
			_set_controls(record, patch, patch.controls())
			_records.append(record)
	# Coordinate only represented continuous edges. Preserve authored discontinuities.
	for index in _records.size():
		_link_edge(grid, index, 1, 0, "u1", "u0")
		_link_edge(grid, index, 3, 2, "v1", "v0")
	for z in range(0,dimensions.y,CHUNK_SIZE):
		for x in range(0,dimensions.x,CHUNK_SIZE):
			var chunk:=Plan.Chunk.new()
			var members := PackedInt32Array()
			for j in range(z,mini(z+CHUNK_SIZE,dimensions.y)):
				for i in range(x,mini(x+CHUNK_SIZE,dimensions.x)):
					var index: int=j*dimensions.x+i
					var record:=_records[index]
					record.chunk = _plan.chunks.size()
					record.slot = (j-z)*CHUNK_SIZE+i-x
					chunk.charts.append(record.chart)
					members.append(index)
			_plan.chunks.append(chunk)
			_grouped.chunk_members.append(members)
	_plan.chart_count=_records.size()
	_grouped.patches = _records
	return true

func _set_controls(record: Grouped.Patch, patch: Scalar, h: PackedFloat64Array) -> void:
	record.controls = h
	record.power = patch.power()
	record.matrix = Projection(Vector4(h[0],h[1],h[2],h[3]),Vector4(h[4],h[5],h[6],h[7]),
		Vector4(h[8],h[9],h[10],h[11]),Vector4(h[12],h[13],h[14],h[15]))
	var heights := patch.bounds()
	record.hull = AABB(Vector3(0,heights[0],0),Vector3(_step,heights[1]-heights[0],_step))
	record.second = patch.second_bounds()
	record.chart.error = Scalar.tangent_error(record.second,0.8,0.8)
	record.chart.midpoint_height = patch.height(0.5, 0.5)
	record.chart.curvature = Scalar.tangent_error(record.second, 1.0, 1.0)
	record.chart.bounds = record.hull
	record.chart.bounds.position += record.origin

func replace_grid(grid: Grid, origin: Vector2, step: float, dimensions: Vector2i,
		color: Color, roughness: float, metallic: float) -> bool:
	if (grid == null or grid.dimensions() != dimensions or origin != _origin or step != _step or dimensions != _dimensions
			or color != _color or roughness != _roughness or metallic != _metallic):
		return false
	var changed: Array[int] = []
	for index in _records.size():
		var patch := grid.patch_at(index)
		var h := patch.controls()
		var record := _records[index]
		if h != record.controls:
			_set_controls(record, patch, h)
			_grouped.invalidate(record.chunk)
			changed.append(index)
	for index in changed:
		_link_edge(grid, index, 1, 0, "u1", "u0")
		_link_edge(grid, index, 3, 2, "v1", "v0")
		_link_edge(grid, grid.neighbor(index, "u0"), 1, 0, "u1", "u0")
		_link_edge(grid, grid.neighbor(index, "v0"), 3, 2, "v1", "v0")
		if _active.has(index):
			var instance: MultiMeshInstance3D = _active[index]
			instance.material_override.set_shader_parameter("heights", _records[index].matrix)
			instance.custom_aabb = _bounds(index, _resolutions[index])
			_pending_reference_coefficients += 64
	if not changed.is_empty():
		_plan.invalidate_bounds()
		_reference_ready = false
		_last_view.clear()
	return true

func _link_edge(grid: Grid, index: int, side: int, opposite: int, edge: String, other_edge: String) -> void:
	var neighbor := grid.neighbor(index, edge)
	if neighbor >= 0:
		var continuous := grid.patch_at(index).edge(edge) == grid.patch_at(neighbor).edge(other_edge)
		if (_records[index].neighbors[side] >= 0) != continuous:
			_grouped.invalidate_seams(_records[index].chunk)
			_grouped.invalidate_seams(_records[neighbor].chunk)
		_records[index].neighbors[side] = neighbor if continuous else -1
		_records[neighbor].neighbors[opposite] = index if continuous else -1

func _process(_delta: float) -> void:
	sync_view()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_detach_ordered()
		_last_view.clear()

func _exit_tree() -> void:
	_detach_ordered()

func sync_view() -> void:
	var camera:=get_viewport().get_camera_3d()
	if camera==null or not is_visible_in_tree():
		_detach_ordered()
		return
	var size:=get_viewport().get_visible_rect().size*get_viewport().scaling_3d_scale
	var status: String = _ordered_effect.stats().status if _ordered_effect != null else "inactive"
	var attached := _ordered_effect != null and camera.compositor != null and camera.compositor.compositor_effects.has(_ordered_effect)
	var signature: Array=[camera.get_instance_id(),camera.global_transform,camera.projection,camera.fov,camera.size,
		camera.near,camera.far,camera.keep_aspect,camera.frustum_offset,camera.h_offset,camera.v_offset,
		global_transform,size,minimum,maximum,pixel_error,adaptive,cull,shadow_casters,cast_shadows,render_layers,budget,
		batch_submissions,_surface_mode,reference_port,reference_order_gpu,ordered_light,mirror_source,status,attached,
		camera.cull_mask]
	if signature==_last_view:
		return
	_last_view=signature
	update_view(camera,size)

func update_view(camera: Camera3D,size: Vector2) -> void:
	_view_updates += 1
	var start:=Time.get_ticks_usec()
	var grouped := batch_submissions and _surface_mode == 0 and RenderingServer.get_current_rendering_method() in ["forward_plus","gl_compatibility"]
	_reference_status = "unsupported native grouping" if reference_port else "disabled"
	if reference_port and grouped:
		if not _reference_ready:
			_prepare_reference_groups()
		var numeric_started := Time.get_ticks_usec()
		var candidate := _reference_plan.plan(camera, global_transform, size, maximum,
			maxf(pixel_error, 0.01), adaptive, cull, _reflection_plane, mirror_source if reference_order_gpu else null)
		var numeric_usec := Time.get_ticks_usec() - numeric_started
		_reference_status = candidate.status
		var publish_started := Time.get_ticks_usec()
		var ordered := _reference_status == "active" and _publish_ordered(camera, candidate)
		var publish_usec := Time.get_ticks_usec() - publish_started
		if ordered:
			_reference_visible.clear_groups()
			_reference_shadows.clear_groups()
		if _reference_status == "active" and (ordered or _sync_reference_shadows()):
			_grouped.clear_groups()
			for instance: MultiMeshInstance3D in _active.values():
				instance.free()
			_active.clear()
			_resolutions.clear()
			_edge_densities.clear()
			var planner_usec := Time.get_ticks_usec()-start
			var submission := {"grouped":false, "batch_submissions":0, "native_visible_batches":0} if ordered else \
				_reference_visible.sync(self, candidate.selection, 0, render_layers, false, _v9_material, candidate.order)
			_stats = candidate.stats
			_stats.merge(submission)
			_stats.merge({"planner":"world-explorer-v9", "planning_usec":planner_usec,
				"numeric_plan_usec":numeric_usec,"ordered_publish_usec":publish_usec,
				"update_usec":Time.get_ticks_usec()-start, "view_updates":_view_updates,
				"shadow_cells":_shadow_cells if cast_shadows and not ordered else 0,
				"shadow_batch_submissions":_reference_shadows.groups.size(),
				"splats":_stats.cells,"carrier_triangles":_stats.cells*2,
				"coefficients":_records.size()*16,"patch_submissions":_stats.submitted_patches})
			if _reference_replay:
				var replay: Array[Vector2i] = []
				for index: int in candidate.order:
					replay.append(Vector2i(index, candidate.selection[index]))
				_stats["replay"] = replay
			return
	_detach_ordered()
	_reference_visible.clear_groups()
	_reference_shadows.clear_groups()
	var plan:=_plan.plan(camera,global_transform,size,clampi(minimum,1,64),clampi(maximum,minimum,64),
		maxf(pixel_error,0.01),adaptive,cull,cast_shadows and shadow_casters,budget,grouped)
	var planned_usec:=Time.get_ticks_usec()-start
	var submission: Dictionary
	if grouped:
		for instance: MultiMeshInstance3D in _active.values():
			instance.free()
		_active.clear()
		_resolutions.clear()
		_edge_densities.clear()
		_meshes.clear()
		_reference_carrier_bytes = 0
		_pending_reference_coefficients = 0
		submission = _grouped.sync(self, plan.selection, plan.stats.submitted_patches - plan.stats.visible_patches,
			render_layers, cast_shadows, _group_material)
		submission["resized_batches"] = plan.stats.changed_lod
	else:
		_grouped.clear_groups()
		var wanted: Dictionary = {}
		for candidate: Plan.Candidate in plan.candidates:
			wanted[candidate.chart.index] = candidate.resolution
		submission = _submit_reference(plan.candidates, wanted)
	_stats=plan.stats
	_stats["reference_port_status"] = _reference_status
	_stats.merge(submission)
	_stats.merge({"planning_usec":planned_usec,"update_usec":Time.get_ticks_usec()-start,
		"view_updates":_view_updates,
		"splats":_stats.cells,"carrier_triangles":_stats.cells*2,"coefficients":_records.size()*16,
		"patch_submissions":_stats.submitted_patches})

func _publish_ordered(camera: Camera3D, candidate: Dictionary) -> bool:
	var grain := _material_binding.reference_grain() if _material_binding != null else null
	var viewport := get_viewport()
	var environment := camera.environment if camera.environment != null else camera.get_world_3d().environment
	var screen_effects := environment != null and (environment.ssao_enabled or environment.ssil_enabled or
		environment.ssr_enabled or environment.sdfgi_enabled or environment.volumetric_fog_enabled)
	if not reference_order_gpu or ordered_light == null or grain == null or _normal_view or _cells or _coverage \
			or _exact or screen_effects or viewport.msaa_3d != Viewport.MSAA_DISABLED or viewport.use_taa or viewport.use_xr \
			or RenderingServer.get_current_rendering_method() != "forward_plus":
		_detach_ordered()
		return false
	if _ordered_camera != camera or camera.compositor == null or not camera.compositor.compositor_effects.has(_ordered_effect):
		_detach_ordered()
		_ordered_camera = camera
		_ordered_effect = OrderedDraw.new()
		BezierCameraCompositor.attach(camera, _ordered_effect)
	var status: String = _ordered_effect.stats().status
	var draw := status in ["ready", "active"]
	var correction := Vector2.ONE
	if is_instance_valid(mirror_source):
		var source_projection := mirror_source.get_camera_projection()
		var native_projection := camera.get_camera_projection()
		correction = Vector2(source_projection.x.x / native_projection.x.x, source_projection.y.y / native_projection.y.y)
	var chart_order: Array[int] = []
	if (camera.cull_mask & render_layers) != 0:
		chart_order = candidate.order
	var payload := OrderedDraw.ordered_payload(chart_order, candidate.selection)
	payload.merge({"cells": candidate.stats.cells,
		"light": ordered_light, "grain": grain.get_rid(), "clip": _reflection_plane,
		"transform": global_transform, "aspect_correction": correction, "draw": draw})
	_ordered_effect.publish(payload)
	return draw

func _detach_ordered() -> void:
	if _ordered_effect == null:
		return
	BezierCameraCompositor.detach(_ordered_camera, _ordered_effect)
	_ordered_effect.release()
	_ordered_effect = null
	_ordered_camera = null

func _prepare_reference_groups() -> void:
	_reference_plan.rebuild(_plan.chunks, _records.size())
	for groups: Grouped in [_reference_visible, _reference_shadows]:
		groups.clear_groups()
		groups.tangent_carriers = true
		groups.chunk_members = _grouped.chunk_members
		groups.patches.clear()
		for source: Grouped.Patch in _records:
			var patch := Grouped.Patch.new()
			patch.origin = source.origin
			patch.hull = source.hull
			patch.chart = source.chart
			patch.power = source.power
			patch.chunk = source.chunk
			patch.slot = source.slot
			groups.patches.append(patch)
	_shadow_density_limit = 0
	_reference_ready = true

func _sync_reference_shadows() -> bool:
	if not cast_shadows:
		_reference_shadows.clear_groups()
		return true
	if _shadow_density_limit != maximum:
		_shadow_density_limit = maximum
		_shadow_selection.resize(_records.size())
		_shadow_cells = 0
		var world_width := maxf(_dimensions.x, _dimensions.y) * _step
		var texels := 1536 if world_width <= 96.0 else 2048
		for patch: Grouped.Patch in _records:
			# v9 sizes its light-space carriers without reference to the view.
			var density := maxi(maximum, 24) if world_width <= 24.0 else clampi(
				ceili(sqrt(patch.chart.curvature * texels / (2.0 * world_width)) * 0.5) * 4,
				WorldExplorer.MINIMUM, maximum)
			_shadow_selection[patch.chart.index] = -density
			_shadow_cells += density * density
	if _shadow_cells > WorldExplorer.MAX_SUBMITTED_CELLS:
		_reference_status = "exceptional reference shadow cell limit"
		return false
	_reference_shadows.sync(self, _shadow_selection, _shadow_selection.size(), render_layers,
		true, _v9_shadow_material)
	return true

func _v9_material(n: int, atlas: Texture2D) -> ShaderMaterial:
	var material := _make_material(n, WorldExplorerShader if _reflection_plane == Vector4.ZERO else WorldExplorerReflection)
	material.set_shader_parameter("chart_columns", _dimensions.x)
	material.set_shader_parameter("chart_coefficients", atlas)
	return material

func _v9_shadow_material(n: int, atlas: Texture2D) -> ShaderMaterial:
	var material := _make_material(n, WorldExplorerShader)
	material.set_shader_parameter("chart_columns", _dimensions.x)
	material.set_shader_parameter("chart_coefficients", atlas)
	return material

func _submit_reference(candidates: Array[Plan.Candidate], wanted: Dictionary) -> Dictionary:
	var created: int=0
	var resized: int=0
	var coordinated_edges: int = 0
	var shadow_only: int = 0
	var removed: int = 0
	var carrier_before := _reference_carrier_bytes
	for index: int in _active.keys():
		if not wanted.has(index):
			_active[index].free()
			_active.erase(index)
			_resolutions.erase(index)
			_edge_densities.erase(index)
			removed += 1
	for candidate: Plan.Candidate in candidates:
		var index:=candidate.chart.index
		if not _active.has(index):
			_active[index]=_create(index,candidate.resolution)
			_resolutions[index]=candidate.resolution
			created+=1
		elif _resolutions[index]!=candidate.resolution:
			_resize(_active[index],index,candidate.resolution)
			_resolutions[index]=candidate.resolution
			resized+=1
		var instance: MultiMeshInstance3D=_active[index]
		var edge_density := Grouped.edge_densities(_records[index], candidate.resolution, wanted)
		coordinated_edges += int(edge_density.y > 0) + int(edge_density.w > 0)
		if _edge_densities.get(index, Vector4i.ZERO) != edge_density:
			instance.material_override.set_shader_parameter("edge_density", edge_density)
			_edge_densities[index] = edge_density
		var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if cast_shadows:
			shadow_mode = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if not candidate.camera_visible:
				shadow_mode = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				shadow_only += 1
		NativeScene.apply_geometry(instance, render_layers, shadow_mode)
	var coefficient_bytes := created*64 + _pending_reference_coefficients
	_pending_reference_coefficients = 0
	return {"grouped":false, "batch_submissions":_active.size(), "created_batches":created,
		"resized_batches":resized, "removed_batches":removed, "mixed_density_edges":coordinated_edges,
		"shadow_only_patches":shadow_only, "coefficient_upload_bytes":coefficient_bytes,
		"coefficient_payload_bytes":_active.size()*64, "instance_upload_bytes":0,
		"carrier_creation_bytes":_reference_carrier_bytes-carrier_before,"carrier_payload_bytes":_reference_carrier_bytes}

func scene_options(layers: int, enabled: bool) -> void:
	render_layers = layers
	cast_shadows = enabled

func _create(index: int,n: int) -> MultiMeshInstance3D:
	var material := _make_material(n, Source if _reflection_plane == Vector4.ZERO else ReflectionShader)
	material.set_shader_parameter("heights",_records[index].matrix)
	material.set_shader_parameter("material_patch_offset", _records[index].material_offset)
	var instance:=MultiMeshInstance3D.new()
	instance.multimesh=_carrier(n)
	instance.position=_records[index].origin
	instance.material_override=material
	instance.custom_aabb=_bounds(index,n)
	add_child(instance)
	return instance

func _group_material(n: int, atlas: Texture2D) -> ShaderMaterial:
	var material := _make_material(n, GroupedShader if _reflection_plane == Vector4.ZERO else GroupedReflectionShader)
	material.set_shader_parameter("chart_coefficients", atlas)
	material.set_shader_parameter("chart_columns", _dimensions.x)
	return material

func _make_material(n: int, shader: Shader) -> ShaderMaterial:
	var material:=ShaderMaterial.new()
	material.shader=shader
	if _reflection_plane != Vector4.ZERO:
		material.set_shader_parameter("reflection_clip_plane", _reflection_plane)
	material.set_shader_parameter("width",_step)
	material.set_shader_parameter("terrain_color",_color)
	material.set_shader_parameter("roughness",_roughness)
	material.set_shader_parameter("metallic",_metallic)
	material.set_shader_parameter("surface_mode", _surface_mode)
	material.set_shader_parameter("seam_diagnostic", _seam_diagnostic)
	material.set_shader_parameter("resolution",n)
	_apply_diagnostics(material)
	if _material_binding != null:
		_material_binding.apply(material)
	if _projected_light != null:
		_projected_light.apply_terrain(material)
	return material

func _resize(instance: MultiMeshInstance3D,index: int,n: int) -> void:
	instance.multimesh=_carrier(n)
	instance.custom_aabb=_bounds(index,n)
	instance.material_override.set_shader_parameter("resolution",n)

func _carrier(n: int) -> MultiMesh:
	# Identical carrier IDs and transforms can be shared across charts at this density.
	# Each instance overrides the shared mesh AABB with its own displaced hull.
	if not _meshes.has(n):
		_meshes[n]=Batches.carrier_mesh(_quad,n*n,AABB(Vector3(-1,-1,-1),Vector3(2,2,2)))
		_reference_carrier_bytes += n*n*48
	return _meshes[n]


func _bounds(index: int,n: int) -> AABB:
	var record:=_records[index]
	return record.hull.grow(Scalar.tangent_error(record.second,0.8/n,0.8/n)+0.0001)

func diagnostics(exact: bool,cells: bool,normals: bool=false,coverage: bool=false) -> void:
	_exact=exact
	_cells=cells
	_normal_view=normals
	_coverage=coverage
	for instance: MultiMeshInstance3D in get_children():
		_apply_diagnostics(instance.material_override)

func _apply_diagnostics(material: ShaderMaterial) -> void:
	material.set_shader_parameter("exact_normals",_exact)
	material.set_shader_parameter("cell_boundaries",_cells)
	material.set_shader_parameter("normal_view",_normal_view)
	material.set_shader_parameter("coverage_view",_coverage)

func surface_options(mode: int, seam_diagnostic: int) -> void:
	_surface_mode = mode
	_seam_diagnostic = seam_diagnostic
	for instance: MultiMeshInstance3D in get_children():
		instance.material_override.set_shader_parameter("surface_mode", mode)
		instance.material_override.set_shader_parameter("seam_diagnostic", seam_diagnostic)

func material_options(binding: MaterialBinding) -> void:
	if _material_binding != null or binding.enabled():
		for instance: MultiMeshInstance3D in get_children():
			binding.apply(instance.material_override)
	_material_binding = binding if binding.enabled() else null

func counts() -> Dictionary:
	var result := _stats.duplicate()
	if reference_order_gpu:
		result["ordered_gpu"] = _ordered_effect.stats() if _ordered_effect != null else {"status": "fallback"}
	return result

func reflection_clip(plane: Vector4) -> void:
	_reflection_plane = plane
	_plan.reflection_plane = plane
	_last_view.clear()
	for instance: MultiMeshInstance3D in get_children():
		instance.material_override.set_shader_parameter("reflection_clip_plane", plane)

func projected_light_options(binding: LightBinding) -> void:
	_projected_light = binding if binding.texture != null or binding.direct else null
	for instance: MultiMeshInstance3D in get_children():
		binding.apply_terrain(instance.material_override)

func projected_light_phase(phase: float) -> void:
	for instance: MultiMeshInstance3D in get_children():
		(instance.material_override as ShaderMaterial).set_shader_parameter("wave_time", phase)
