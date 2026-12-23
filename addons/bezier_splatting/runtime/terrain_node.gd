@tool
class_name BezierTerrain3D
extends Node3D
## A scene-owned terrain instance. Geometry consumers subscribe to terrain_changed.

const Asset = preload("res://addons/bezier_splatting/runtime/terrain_asset.gd")
const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Queries = preload("res://addons/bezier_splatting/geometry/terrain_queries.gd")
const Collider = preload("res://addons/bezier_splatting/physics/terrain_collider.gd")

signal terrain_changed
signal material_changed(revision: int)

enum Quality { FIXED, BALANCED, PERFORMANCE }

var terrain_revision: int:
	get: return _terrain_revision
var material_revision: int:
	get: return _material_revision

var _terrain_revision: int
var _material_revision: int
var _published_material: Array = []
var _asset: Asset
var _placement_id: String
var _source_path: String
var _source_object: String
var _query_grid: Grid
var _collision: Collider
var _collision_pending: bool

@export var asset: Asset:
	get: return _asset
	set(value):
		if _asset == value:
			return
		_source_path = ""
		_source_object = ""
		_bind_asset(value, _placement_id)

@export var placement_id: String:
	get: return _placement_id
	set(value):
		_bind_asset(_asset, value)

@export var material_override: Material:
	set(value):
		if material_override == value:
			return
		material_override = value
		_schedule_rebuild()
		_publish_material_change()


## Process-local identity. Source scene, object and placement IDs live on the asset.
func runtime_instance_id() -> int:
	return get_instance_id()


## Install a validated snapshot, including native resources and completed worker results.
func install_terrain(snapshot: Asset, placement: String = "", expected_revision: int = -1) -> Error:
	if expected_revision != -1 and expected_revision != terrain_revision:
		return ERR_BUSY
	if snapshot == null or not snapshot.has_placement(placement):
		return ERR_INVALID_DATA
	_source_path = ""
	_source_object = ""
	_bind_asset(snapshot, placement)
	return OK


## Read a portable or legacy file on the caller. Keep the previous terrain on failure.
func load_terrain(path: String, object_id: String = "", placement: String = "",
		expected_revision: int = -1) -> Import.Result:
	if expected_revision != -1 and expected_revision != terrain_revision:
		return Import.Result.failure("stale_revision", "/", "The terrain revision has changed.")
	var result := Import.read_file(path, object_id)
	if not result.ok():
		return result
	if not result.asset.has_placement(placement):
		return Import.Result.failure("placement", "/scene/instances", "The terrain placement is absent.")
	_source_path = path
	_source_object = result.asset.metadata().objectId
	_bind_asset(result.asset, placement)
	return result


func reload_terrain(expected_revision: int = -1) -> Import.Result:
	if _source_path.is_empty():
		return Import.Result.failure("no_source", "/", "This instance has no file source to reload.")
	return load_terrain(_source_path, _source_object, _placement_id, expected_revision)


func clear_terrain(expected_revision: int = -1) -> Error:
	if expected_revision != -1 and expected_revision != terrain_revision:
		return ERR_BUSY
	_source_path = ""
	_source_object = ""
	_bind_asset(null, "")
	return OK


## Replace all listed patches atomically. Use both patch IDs when editing a shared edge.
func apply_patch_edits(changes: Dictionary[String, PackedFloat64Array],
		expected_revision: int = -1) -> Error:
	if expected_revision != -1 and expected_revision != terrain_revision:
		return ERR_BUSY
	if not is_configured():
		return ERR_UNCONFIGURED
	var edited := _asset.with_patch_edits(changes)
	if edited == null:
		return ERR_INVALID_DATA
	_bind_asset(edited, _placement_id)
	return OK


## Set the visual controls as a group. Collision settings and masks are independent.
func apply_quality(tier: Quality) -> Error:
	match tier:
		Quality.FIXED:
			adaptive_lod = false
			density = 16
			minimum_density = 16
			pixel_error = 0.35
		Quality.BALANCED:
			adaptive_lod = true
			density = 32
			minimum_density = 4
			pixel_error = 0.35
		Quality.PERFORMANCE:
			adaptive_lod = true
			density = 16
			minimum_density = 2
			pixel_error = 0.8
		_:
			return ERR_INVALID_PARAMETER
	reference_triangles = false
	surface_mode = 0
	projected_lod = adaptive_lod
	view_culling = adaptive_lod
	batch_submissions = true
	return OK


func _enter_tree() -> void:
	_schedule_rebuild()
	set_notify_transform(true)
	_schedule_collision()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_schedule_collision()

func is_configured() -> bool:
	return asset != null and asset.has_placement(placement_id)


func geometry_to_world() -> Transform3D:
	return global_transform * asset.geometry_to_local(placement_id) if is_configured() else global_transform


func _get_configuration_warnings() -> PackedStringArray:
	if asset == null:
		return PackedStringArray(["Assign an imported Bézier terrain resource."])
	if not asset.is_valid():
		return PackedStringArray(["The terrain resource is empty or has an unsupported storage version."])
	if not asset.has_placement(placement_id):
		return PackedStringArray(["The selected placement is absent from the imported object."])
	return PackedStringArray()


func _bind_asset(snapshot: Asset, placement: String) -> void:
	if snapshot == _asset and placement == _placement_id:
		return
	if snapshot != _asset:
		if _asset != null:
			_asset.changed.disconnect(_invalidate)
		_asset = snapshot
		if _asset != null:
			_asset.changed.connect(_invalidate)
	_placement_id = placement
	_invalidate()


func _invalidate() -> void:
	_query_grid = null
	_terrain_revision += 1
	var source := _portable_material_source(asset.metadata()) if is_configured() else []
	var material_updated := source != _published_material
	if material_updated:
		_published_material = source
		_material_revision += 1
	var published_revision := _material_revision
	update_configuration_warnings()
	_schedule_rebuild()
	_schedule_collision()
	terrain_changed.emit()
	if material_updated and published_revision == _material_revision:
		material_changed.emit(published_revision)


@export_group("Terrain Collision")
@export var collision_enabled: bool = false:
	set(value):
		collision_enabled = value
		_schedule_collision()

## Maximum interval along either transformed chart-plane axis, in metres.
@export_range(0.025, 128.0, 0.025) var collision_spacing: float = 0.5:
	set(value):
		collision_spacing = value
		_schedule_collision()

@export_flags_3d_physics var collision_layer: int = 1:
	set(value):
		collision_layer = value
		_schedule_collision()

@export_flags_3d_physics var collision_mask: int = 1:
	set(value):
		collision_mask = value
		_schedule_collision()

@export_group("")

func _schedule_collision() -> void:
	if (not is_inside_tree() or Engine.is_editor_hint() or _collision_pending
			or (not collision_enabled and not is_instance_valid(_collision))):
		return
	_collision_pending = true
	_request_collision.call_deferred()


func _request_collision() -> void:
	_collision_pending = false
	if not is_inside_tree():
		return
	if not is_instance_valid(_collision):
		if not collision_enabled:
			return
		_collision = Collider.new()
		_collision.name = "TerrainCollision"
		add_child(_collision)
	var grid := _evaluator() if collision_enabled else null
	_collision.request(grid, geometry_to_world(), collision_spacing, collision_layer, collision_mask)


func collision_stats() -> Dictionary:
	return _collision.stats() if is_instance_valid(_collision) else {"status":"disabled", "chunks":0, "revision":0}


func _evaluator() -> Grid:
	if not is_configured():
		return null
	if _query_grid == null:
		_query_grid = asset.create_evaluator()
	return _query_grid


## Membership in the closed X/Z domain in authored source units.
func contains_geometry(x: float, z: float) -> bool:
	if not is_configured() or not is_finite(x) or not is_finite(z):
		return false
	var bounds := asset.bounds_in_source_units()
	return x >= bounds[0] and x <= bounds[3] and z >= bounds[2] and z <= bounds[5]


## Sample authored X/Z, returning a world position and inverse-transpose normal.
func sample_geometry(x: float, z: float) -> Queries.Hit:
	if not is_inside_tree() or not contains_geometry(x, z):
		return null
	return Queries.point(_evaluator(), geometry_to_world(), x, z)


## Project a world point along terrain-local Y onto the authored surface.
func sample_world(world_point: Vector3) -> Queries.Hit:
	if not is_inside_tree() or not is_configured() or not world_point.is_finite():
		return null
	var transform := geometry_to_world()
	if not Queries.transform_supported(transform):
		return null
	var local := transform.affine_inverse() * world_point
	return Queries.point(_evaluator(), transform, local.x, local.z)


## The topmost intersection of a world-Y column, including tilted placements.
func sample_world_column(x: float, z: float) -> Queries.Hit:
	if not is_inside_tree() or not is_configured() or not is_finite(x) or not is_finite(z):
		return null
	var transform := geometry_to_world()
	if not Queries.transform_supported(transform):
		return null
	var bounds := asset.bounds_in_source_units()
	var lo := Vector3(bounds[0], bounds[1], bounds[2])
	var hi := Vector3(bounds[3], bounds[4], bounds[5])
	var hull := transform * AABB(lo, hi-lo)
	var margin := maxf(1.0, hull.size.y * 1e-5)
	return intersect_segment(Vector3(x, hull.end.y+margin, z), Vector3(x, hull.position.y-margin, z))


func intersect_segment(start: Vector3, end: Vector3) -> Queries.Hit:
	if not is_inside_tree() or not is_configured():
		return null
	return Queries.segment(_evaluator(), geometry_to_world(), start, end)


func intersect_ray(origin: Vector3, direction: Vector3, max_distance: float) -> Queries.Hit:
	if not direction.is_finite() or direction.is_zero_approx() or not is_finite(max_distance) or max_distance <= 0:
		return null
	return intersect_segment(origin, origin+direction.normalized()*max_distance)


const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const Adaptive = preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const ViewPlan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const NativeScene = preload("res://addons/bezier_splatting/rendering/native_scene.gd")
const MaterialBinding = preload("res://addons/bezier_splatting/rendering/terrain_material_binding.gd")
const LightBinding = preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")
var _batches: Node3D
var _rebuild_pending: bool
var _material_binding: MaterialBinding
var _flat_color: Color
var _flat_roughness: float
var _flat_metallic: float
var _material_source: Array = []
var _reflection_plane := Vector4.ZERO
var _projected_light_owner: Node
var _projected_light: LightBinding
var cached_shadow_owner: Node
var ordered_light: RefCounted:
	set(value):
		ordered_light = value
		if _batches is Adaptive:
			_batches.ordered_light = value
var ordered_mirror_source: Camera3D:
	set(value):
		ordered_mirror_source = value
		if _batches is Adaptive:
			_batches.mirror_source = value

## One inspection projector owns this receiver. Dry reflection clones never bind it.
func publish_projected_light(owner: Node, binding: LightBinding) -> bool:
	if is_instance_valid(_projected_light_owner) and _projected_light_owner != owner:
		return false
	_projected_light_owner = owner if binding != null else null
	_projected_light = binding
	if is_instance_valid(_batches) and _reflection_plane == Vector4.ZERO:
		_batches.projected_light_options(binding if binding != null else LightBinding.new())
	return true

func update_projected_light_phase(owner: Node, phase: float) -> void:
	if _projected_light_owner == owner and is_instance_valid(_batches) and _reflection_plane == Vector4.ZERO:
		_batches.projected_light_phase(phase)

## Clips the mirrored view in world space.
func set_reflection_clip(plane: Vector4) -> void:
	var changed_variant := (_reflection_plane == Vector4.ZERO) != (plane == Vector4.ZERO)
	_reflection_plane = plane
	if changed_variant:
		if _batches is Adaptive:
			_clear_renderer()
		_schedule_rebuild()
	elif is_instance_valid(_batches) and plane != Vector4.ZERO:
		_batches.reflection_clip(plane)

func sync_render_view() -> void:
	# The mirror renders on demand. Its cache must include pending geometry
	# even when the reflected camera never moves after installation.
	if _rebuild_pending:
		_rebuild()
	if _batches is Adaptive and is_visible_in_tree():
		_batches.sync_view()

@export var terrain_material: BezierTerrainMaterial:
	set(value):
		terrain_material = value
		refresh_surface_material()

## Explicit Godot resource bindings for portable texture dependency IDs.
@export var texture_bindings: Dictionary[String, Texture2D]:
	set(value):
		texture_bindings = value.duplicate()
		refresh_surface_material()


## Publish independent material settings. Texture resource handles are shared read-only.
func apply_terrain_material(stack: BezierTerrainMaterial, expected_revision: int = -1) -> Error:
	if expected_revision != -1 and expected_revision != material_revision:
		return ERR_BUSY
	terrain_material = stack.copy_settings() if stack != null else null
	return OK


## Install a fresh texture so editing one instance cannot update another instance's mask.
func replace_paint_mask(image: Image, expected_revision: int = -1) -> Error:
	if expected_revision != -1 and expected_revision != material_revision:
		return ERR_BUSY
	if terrain_material == null:
		return ERR_UNCONFIGURED
	if (image == null or image.is_empty() or image.is_compressed()
			or image.get_width() > MaterialBinding.MAX_TEXTURE_SIDE
			or image.get_height() > MaterialBinding.MAX_TEXTURE_SIDE):
		return ERR_INVALID_DATA
	var snapshot := terrain_material.copy_settings()
	snapshot.paint_mask = ImageTexture.create_from_image(image)
	if snapshot.paint_mask == null:
		return ERR_CANT_CREATE
	terrain_material = snapshot
	return OK

@export_range(1,64) var density: int = 32:
	set(value):
		density = clampi(value,1,64)
		if _batches is Adaptive:
			_update_lod_options()
		else:
			_schedule_rebuild()

@export var exact_normals: bool = true:
	set(value):
		exact_normals = value
		_update_diagnostics()

@export var cell_boundaries: bool = false:
	set(value):
		cell_boundaries = value
		_update_diagnostics()

@export var reference_triangles: bool = false:
	set(value):
		reference_triangles = value
		_schedule_rebuild()

@export_enum("Joined cells", "Tangent guard", "Narrow tangent guard") var surface_mode: int = 0:
	set(value):
		surface_mode = clampi(value, 0, 2)
		_update_diagnostics()

@export_enum("Off", "Footprint overlap", "Surface error", "Patch edges") var seam_diagnostic: int = 0:
	set(value):
		seam_diagnostic = clampi(value, 0, 3)
		_update_diagnostics()


@export var adaptive_lod: bool = false:
	set(value):
		adaptive_lod = value
		_schedule_rebuild()

## Native groups for joined adaptive terrain. Disable to compare the patch reference.
@export var batch_submissions: bool = true:
	set(value):
		batch_submissions = value
		_update_lod_options()

## Opt-in port of World Explorer v9. The indexed path remains the baseline.
@export var reference_port: bool = false:
	set(value):
		reference_port = value
		_update_lod_options()

## Experimental explicit Forward+ drawing for the reference material and light.
@export var reference_order_gpu: bool = false:
	set(value):
		reference_order_gpu = value
		_update_lod_options()

@export var projected_lod: bool = true:
	set(value):
		projected_lod = value
		_update_lod_options()

@export var view_culling: bool = true:
	set(value):
		view_culling = value
		_update_lod_options()

@export_range(1,64) var minimum_density: int = 4:
	set(value):
		minimum_density = clampi(value,1,64)
		_update_lod_options()

@export_range(0.01,8.0,0.01) var pixel_error: float = 0.35:
	set(value):
		pixel_error = maxf(value,0.01)
		_update_lod_options()

@export var preserve_shadow_casters: bool = false:
	set(value):
		preserve_shadow_casters = value
		_update_lod_options()

@export_flags_3d_render var render_layers: int = 1:
	set(value):
		render_layers = value & NativeScene.ALL_RENDER_LAYERS
		_update_scene_options()

@export var cast_shadows: bool = true:
	set(value):
		cast_shadows = value
		_update_scene_options()

@export_range(1,ViewPlan.MAX_CELLS) var cell_budget: int = ViewPlan.MAX_CELLS:
	set(value):
		cell_budget = clampi(value,1,ViewPlan.MAX_CELLS)
		_update_lod_options()


func _update_lod_options() -> void:
	if _batches is Adaptive and is_instance_valid(_batches):
		_batches.minimum = mini(minimum_density,density)
		_batches.maximum = density
		_batches.pixel_error = pixel_error
		_batches.cull = view_culling
		_batches.adaptive = projected_lod
		_batches.shadow_casters = preserve_shadow_casters
		_batches.budget = cell_budget
		_batches.batch_submissions = batch_submissions
		_batches.reference_port = reference_port
		_batches.reference_order_gpu = reference_order_gpu
		_batches.ordered_light = ordered_light
		_batches.mirror_source = ordered_mirror_source


func _schedule_rebuild() -> void:
	if is_inside_tree() and not Engine.is_editor_hint() and not _rebuild_pending:
		_rebuild_pending = true
		_rebuild.call_deferred()


func _rebuild() -> void:
	if not _rebuild_pending:
		return
	_rebuild_pending = false
	if not is_inside_tree():
		return
	if not is_configured():
		_clear_renderer()
		return
	var dimensions := asset.grid_dimensions()
	if (not adaptive_lod or reference_triangles) and dimensions.x * dimensions.y * density * density > Batches.MAX_CELLS:
		_clear_renderer()
		push_warning("Terrain fixed-density cell budget exceeded. Reduce density.")
		return
	var bounds := asset.bounds_in_source_units()
	var data := asset.metadata()
	var color := Color(0.35,0.48,0.24)
	var roughness: float = 0.95
	var metallic: float = 0.0
	for record: Dictionary in data.materials:
		if record.id == data.materialId:
			var c: Array = record.baseColor
			color = Color(c[0],c[1],c[2],c[3])
			roughness = record.roughness
			metallic = record.metallic
			break
	if material_override is StandardMaterial3D:
		var standard := material_override as StandardMaterial3D
		color = standard.albedo_color
		roughness = standard.roughness
		metallic = standard.metallic
	var batch: Node3D
	var ok: bool
	var evaluator := _evaluator()
	var origin := Vector2(bounds[0],bounds[2])
	var step := asset.patch_size_in_source_units()
	var source := _portable_material_source(data)
	source.append(material_override is StandardMaterial3D)
	if adaptive_lod and not reference_triangles and _batches is Adaptive:
		if _batches.replace_grid(evaluator, origin, step, dimensions, color, roughness, metallic):
			_batches.transform = asset.geometry_to_local(placement_id)
			_update_lod_options()
			if source != _material_source:
				_material_source = source
				_bind_surface_material()
			return
	_clear_renderer()
	if adaptive_lod and not reference_triangles:
		batch = Adaptive.new()
		ok = batch.configure(evaluator,origin,step,dimensions,color,roughness,metallic)
	else:
		batch = Batches.new()
		ok = batch.configure(evaluator,origin,step,dimensions,density,color,roughness,metallic,
			reference_triangles,_reflection_plane != Vector4.ZERO)
	if not ok:
		batch.free()
		return
	batch.transform = asset.geometry_to_local(placement_id)
	add_child(batch)
	_batches = batch
	_flat_color = color
	_flat_roughness = roughness
	_flat_metallic = metallic
	_material_source = source
	_bind_surface_material()
	if _reflection_plane != Vector4.ZERO:
		batch.reflection_clip(_reflection_plane)
	elif _projected_light != null:
		batch.projected_light_options(_projected_light)
	_update_lod_options()
	_update_diagnostics()
	_update_scene_options()

func _clear_renderer() -> void:
	if is_instance_valid(_batches):
		_batches.free()
		_batches = null
	_material_binding = null
	_material_source.clear()


func _update_diagnostics() -> void:
	if is_instance_valid(_batches):
		_batches.diagnostics(exact_normals,cell_boundaries)
		_batches.surface_options(surface_mode, seam_diagnostic)


func rendering_counts() -> Dictionary:
	return _batches.counts() if is_instance_valid(_batches) else {}

## Rebinds edited resources without replacing geometry or emitting terrain_changed.
func refresh_surface_material() -> void:
	if material_override is StandardMaterial3D:
		_schedule_rebuild()
	else:
		_bind_surface_material()
	_publish_material_change()


func _publish_material_change() -> void:
	_material_revision += 1
	material_changed.emit(_material_revision)


func _portable_material_source(data: Dictionary) -> Array:
	return [data.materials, data.get("terrainMaterial"), data.dependencies, data.get("sourceDirectory"),
		data.materialId, data.metersPerUnit]


func _bind_surface_material() -> void:
	if not is_instance_valid(_batches) or not is_configured():
		return
	var dimensions := Vector2(asset.grid_dimensions()) * asset.patch_size_in_source_units()
	_material_binding = MaterialBinding.new()
	_material_binding.prepare(asset.metadata(), texture_bindings, terrain_material,
		not material_override is StandardMaterial3D, asset.meters_per_unit(),
		dimensions, _flat_color, _flat_roughness, _flat_metallic)
	_batches.material_options(_material_binding)


func material_diagnostics() -> PackedStringArray:
	return _material_binding.diagnostics.duplicate() if _material_binding != null else PackedStringArray()


func _update_scene_options() -> void:
	if is_instance_valid(_batches):
		_batches.scene_options(render_layers, cast_shadows)


func lighting_diagnostics(light: Light3D = null) -> Dictionary:
	var result := NativeScene.lighting_capabilities(light)
	result.merge({"terrain_layers":render_layers, "terrain_casts_shadows":cast_shadows,
		"analytic_fragment_normals":exact_normals,
		"retains_off_camera_casters":cast_shadows and (not adaptive_lod or reference_triangles
			or not view_culling or preserve_shadow_casters)})
	if cast_shadows and adaptive_lod and not reference_triangles and view_culling and not preserve_shadow_casters:
		var notes: PackedStringArray = result.diagnostics
		notes.append("off_camera_terrain_casters_culled")
		result.diagnostics = notes
	return result
