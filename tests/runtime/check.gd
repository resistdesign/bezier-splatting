extends Node

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Adaptive = preload("res://addons/bezier_splatting/rendering/terrain_lod.gd")
const Collider = preload("res://addons/bezier_splatting/physics/terrain_collider.gd")
const SMALL := "res://small.res"
const LARGE := "res://large.res"
const CYCLES := 10

var _output: String
var _graphical: bool
var _packaged: bool
var _failures: Array[String] = []
var _report: Dictionary = {}
var _terrain_events: Array[int] = []
var _material_events: Array[int] = []


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_output = args[0]
	_packaged = args.has("packaged")
	_graphical = DisplayServer.get_name() != "headless"
	_report.merge({"engine": Engine.get_version_info().string, "graphical": _graphical,
		"packaged": _packaged, "adapter": RenderingServer.get_video_adapter_name(),
		"backend": RenderingServer.get_current_rendering_method()})
	if _packaged:
		_check(not OS.has_feature("editor"), "running from a game export template")
		_check(not ResourceLoader.exists("res://addons/bezier_splatting/editor/terrain_import_plugin.gd")
			and not DirAccess.dir_exists_absolute("res://addons/estragon"), "no addon editor or Estragon in game export")
	await _check_instances()
	await _stress()
	await _prepare_shutdown()
	_report.failures = _failures
	_write(_output.path_join("report.json"), JSON.stringify(_report, "\t"))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check_instances() -> void:
	var left := _viewport(0, Vector3(8, 13, 17), Vector3(-2, 0, 0), 1)
	var right := _viewport(384, Vector3(22, 23, 29), Vector3(0, 2, 0), 2)
	var path := _output.path_join("reload.json")
	_fixture(path, 3, 4.0, 0.0, 1)
	var big := _output.path_join("large.json")
	_fixture(big, 7, 4.0, 2.0, 1)
	var a := _terrain(left, 1)
	a.position.x = -2
	var b := _terrain(right, 2)
	var loaded := a.load_terrain(path)
	var other := b.load_terrain(big)
	_check(loaded.ok() and other.ok(), "load both portable files")
	if not loaded.ok() or not other.ok():
		left.get_parent().free()
		right.get_parent().free()
		return
	var sibling := _terrain(left, 4)
	sibling.position.x = 18.0
	var source := loaded.asset
	_check(sibling.install_terrain(source) == OK, "share authored snapshot between two nodes in one viewport")
	_check(a.runtime_instance_id() != b.runtime_instance_id()
		and a.runtime_instance_id() != sibling.runtime_instance_id(), "unique process-local identities")
	if _packaged:
		var small_resource := load(SMALL) as BezierTerrainAsset
		var large_resource := load(LARGE) as BezierTerrainAsset
		_check(sibling.install_terrain(small_resource) == OK and small_resource.grid_dimensions() == Vector2i(3, 3)
			and large_resource != null and large_resource.grid_dimensions() == Vector2i(7, 7), "load binary resources from game pack")
		_check(sibling.install_terrain(source) == OK, "restore shared snapshot for mutation checks")
	else:
		_check(ResourceSaver.save(source, SMALL) == OK and ResourceSaver.save(other.asset, LARGE) == OK,
			"prepare binary snapshots for game export")
	_check(a.asset.grid_dimensions() == Vector2i(3, 3) and b.asset.grid_dimensions() == Vector2i(7, 7)
		and a.contains_geometry(6.0, 6.0) and not a.contains_geometry(6.5, 6.0)
		and b.contains_geometry(6.5, 6.0), "independent terrain extents")
	var revision := a.terrain_revision
	var material := a.material_revision
	var other_revision := b.terrain_revision
	a.terrain_changed.connect(func() -> void: _terrain_events.append(a.terrain_revision))
	a.material_changed.connect(func(value: int) -> void: _material_events.append(value))
	await _frames(6)
	_check(a.collision_stats().chunks == 1 and b.collision_stats().chunks == 4, "extent-specific collision publication")
	_check(a.rendering_counts().get("batch_submissions", 0) > 0 and b.rendering_counts().get("batch_submissions", 0) > 0,
		"native adaptive renderer in both worlds")
	if _graphical:
		await _captures(left, right)

	var heights := source.patch_heights(4)
	heights[5] += 2.0
	var edits: Dictionary[String, PackedFloat64Array] = {source.patch_id(4): heights}
	var initial_height := _height(a)
	var sibling_height := _height(sibling)
	_check(a.apply_patch_edits(edits, revision) == OK and a.terrain_revision == revision + 1
		and _height(a) > initial_height + 0.1 and _height(sibling) == sibling_height
		and source.patch_heights(4)[5] != heights[5], "copy-on-write edit and immediate evaluator invalidation")
	var invalid: Dictionary[String, PackedFloat64Array] = {source.patch_id(4): heights, "absent": heights}
	_check(a.apply_patch_edits(invalid) == ERR_INVALID_DATA and a.apply_patch_edits(edits, revision) == ERR_BUSY
		and a.terrain_revision == revision + 1 and a.material_revision == material, "invalid and stale batches preserve revisions")
	var stack := BezierTerrainMaterial.grass_and_sand()
	_check(a.apply_terrain_material(stack, material) == OK and b.apply_terrain_material(stack) == OK,
		"install per-instance material settings")
	var original := a.terrain_material.overlays[0].surface.albedo
	stack.overlays[0].surface.albedo = Color.RED
	_check(a.terrain_material.overlays[0].surface.albedo == original
		and b.terrain_material.overlays[0].surface.albedo == original, "nested material settings are detached")
	if _graphical:
		var image := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
		image.fill(Color.RED)
		_check(a.replace_paint_mask(image, a.material_revision) == OK, "upload independent paint texture")
		image.fill(Color.BLUE)
		_check(a.terrain_material.paint_mask.get_image().get_pixel(0, 0) == Color.RED
			and b.terrain_material.paint_mask == null, "paint upload owns its pixels")
	_check(a.apply_terrain_material(null, material) == ERR_BUSY and a.terrain_revision == revision + 1,
		"stale material write and independent material revision")

	var job := BezierTerrainImport.new()
	_check(job.start(path) == OK, "stage a worker import")
	var staged: BezierTerrainImport.Result
	while staged == null:
		await get_tree().process_frame
		staged = job.poll()
	_check(staged.ok(), "worker stages a complete snapshot")
	_check(not a.load_terrain(path, "", "missing").ok(), "reject invalid placement")
	var prior := _height(a)
	_write(path, "{")
	_check(not a.reload_terrain().ok() and _height(a) == prior, "failed reload retains live geometry")
	_fixture(path, 4, 4.0, 3.0, 2)
	_check(a.reload_terrain(revision + 1).ok() and a.asset.grid_dimensions() == Vector2i(4, 4)
		and a.asset.metadata().sourceRevision == 2 and _height(a) > prior + 1.0
		and _height(sibling) == sibling_height and b.terrain_revision == other_revision, "independent resize reload")
	_check(a.install_terrain(staged.asset, "", revision + 1) == ERR_BUSY
		and a.terrain_revision == revision + 2 and _terrain_events == [revision + 1, revision + 2],
		"worker publication guard and one signal per geometry commit")
	_check(a.apply_quality(BezierTerrain3D.Quality.PERFORMANCE) == OK
		and a.terrain_revision == revision + 2 and a.render_layers == 1 and a.collision_layer == 1,
		"quality keeps placement and masks")
	await _frames(5)
	_check(_physics_agrees(a) and _physics_agrees(b), "native physics rays track each analytic surface after reload")
	var renderer: WeakRef = weakref(a._batches)
	var unchanged_height := _height(b)
	_fixture(path, 4, 4.0, 5.0, 3)
	_check(a.reload_terrain(revision + 2).ok(), "same-layout reload")
	await _frames(5)
	_check(renderer.get_ref() == a._batches and _height(a) > 5.0 and _physics_agrees(a)
		and _height(b) == unchanged_height, "reuse same-layout renderer and refresh coefficients, queries and proxy")
	_report.instances = {"small_grid_before": 3, "small_grid_after": 4, "large_grid": 7,
		"terrain_events": _terrain_events, "material_events": _material_events,
		"small_render": a.rendering_counts(), "large_render": b.rendering_counts()}
	_check(a.clear_terrain(revision + 3) == OK and a.sample_geometry(0, 0) == null
		and not a.reload_terrain().ok(), "clear drops evaluator and reload descriptor")
	await _frames(5)
	_check(a.rendering_counts().is_empty() and a.collision_stats().chunks == 0,
		"clear releases renderer and physics proxy")
	left.get_parent().free()
	right.get_parent().free()


func _stress() -> void:
	var paths: PackedStringArray = [_output.path_join("a.json"), _output.path_join("b.json")]
	_fixture(paths[0], 3, 4.0, 0.0, 1)
	_fixture(paths[1], 7, 4.0, 2.0, 1)
	var settled: Array[Dictionary] = []
	var live_peak := 0
	for cycle in CYCLES:
		var scene := _viewport(0, Vector3(19, 25, 29), Vector3.ZERO, 3)
		var a := _terrain(scene, 1)
		var b := _terrain(scene, 2)
		b.position.x = 4.0
		_check(a.load_terrain(paths[0]).ok() and b.load_terrain(paths[1]).ok(), "stress pair loads")
		await _frames(4)
		var old_a := _owned(a)
		var old_b := _owned(b)
		for index in 2:
			var terrain := a if index == 0 else b
			var size := 3 if index == 0 else 7
			_fixture(paths[index], size + 1, 4.0, 3.0, 2)
			_check(terrain.reload_terrain().ok() and terrain.asset.grid_dimensions() == Vector2i(size + 1, size + 1),
				"stress resize reload")
			_fixture(paths[index], size, 4.0, 1.0, 1)
		await _frames(4)
		_check(_released(old_a) and _released(old_b), "reload releases replaced state and native resources")
		var owned := _owned(a)
		owned.append_array(_owned(b))
		owned.append_array([weakref(a), weakref(b), weakref(scene)])
		live_peak = maxi(live_peak, int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)))
		# Alternate instance deletion and whole-scene transitions.
		if cycle % 2 == 0:
			a.queue_free()
			b.queue_free()
			await _frames(2)
		scene.get_parent().queue_free()
		await _frames(6)
		_check(_released(owned), "scene teardown releases terrain, caches, native buffers and shapes")
		settled.append(_counts())
	var baseline: Dictionary = settled[1]
	for index in range(2, settled.size()):
		_check(settled[index].nodes == baseline.nodes and settled[index].resources <= baseline.resources,
			"settled node and resource counts remain bounded")
	_report.lifecycle = {"cycles": CYCLES, "settled": settled, "live_video_bytes_peak": live_peak}


func _owned(terrain: BezierTerrain3D) -> Array[WeakRef]:
	var refs: Array[WeakRef] = [weakref(terrain.asset), weakref(terrain._query_grid)]
	var renderer := terrain._batches as Adaptive
	var collider := terrain._collision as Collider
	_check(renderer != null and not renderer._grouped.groups.is_empty(), "stress allocated native renderer groups")
	_check(collider != null and not collider._chunks.is_empty(), "stress allocated native collision chunks")
	if renderer != null:
		refs.append(weakref(renderer))
		for group in renderer._grouped.groups.values():
			refs.append_array([weakref(group.instance.multimesh), weakref(group.instance.multimesh.mesh),
				weakref(group.instance.material_override)])
		for atlas in renderer._grouped._atlases.values():
			refs.append(weakref(atlas))
	if collider != null:
		for chunk in collider._chunks.values():
			refs.append(weakref(chunk.collider.shape))
	return refs


func _released(refs: Array[WeakRef]) -> bool:
	for reference in refs:
		if reference.get_ref() != null:
			return false
	return true


func _counts() -> Dictionary:
	return {"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"video_bytes": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))}


func _prepare_shutdown() -> void:
	var view := _viewport(0, Vector3(13, 17, 21), Vector3.ZERO, 1)
	var terrain := _terrain(view, 1)
	var path := _output.path_join("a.json")
	_check(terrain.load_terrain(path).ok(), "shutdown terrain load")
	await _frames(4)
	_check(terrain.rendering_counts().get("batch_submissions", 0) > 0
		and terrain.collision_stats().chunks > 0, "shutdown with live renderer and collision")
	_check(terrain.reload_terrain().ok(), "queue reload immediately before shutdown")
	_report.shutdown_with_live_terrain = true


func _viewport(offset: int, eye: Vector3, target: Vector3, layers: int) -> SubViewport:
	var container := SubViewportContainer.new()
	container.position.x = offset
	add_child(container)
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(384, 272)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(view)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.06, 0.10, 0.16)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color.WHITE
	environment.ambient_light_energy = 0.65
	var camera := Camera3D.new()
	view.add_child(camera)
	camera.environment = environment
	camera.position = eye
	camera.look_at(target)
	camera.cull_mask = layers
	camera.current = true
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	view.add_child(light)
	return view


func _terrain(view: SubViewport, layers: int) -> BezierTerrain3D:
	var terrain := BezierTerrain3D.new()
	terrain.apply_quality(BezierTerrain3D.Quality.BALANCED)
	terrain.render_layers = layers
	terrain.cast_shadows = false
	terrain.collision_enabled = true
	terrain.collision_spacing = 1.0
	terrain.collision_layer = layers
	view.add_child(terrain)
	return terrain


func _captures(left: SubViewport, right: SubViewport) -> void:
	await RenderingServer.frame_post_draw
	var a := left.get_texture().get_image()
	var b := right.get_texture().get_image()
	_check(a.save_png(_output.path_join("small-viewport.png")) == OK
		and b.save_png(_output.path_join("large-viewport.png")) == OK, "capture actual native viewports")
	left.get_camera_3d().cull_mask = 0
	await _frames(3)
	await RenderingServer.frame_post_draw
	var masked := left.get_texture().get_image()
	var visible := _different_pixels(a, masked)
	_check(visible > 1000 and _different_pixels(b, right.get_texture().get_image()) == 0,
		"one camera mask changes its framebuffer only")
	left.get_camera_3d().cull_mask = 1
	_report.pixels = {"samples": a.get_width() * a.get_height(), "mask_visible_pixels": visible}


func _different_pixels(a: Image, b: Image) -> int:
	var result := 0
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x, y) != b.get_pixel(x, y):
				result += 1
	return result


func _height(terrain: BezierTerrain3D) -> float:
	var hit := terrain.sample_geometry(0.0, 0.0)
	return hit.position.y if hit != null else INF


func _physics_agrees(terrain: BezierTerrain3D) -> bool:
	var hit := terrain.sample_geometry(0, 0)
	if hit == null:
		return false
	var ray := PhysicsRayQueryParameters3D.create(hit.position + Vector3.UP * 8.0,
		hit.position + Vector3.DOWN * 8.0, terrain.collision_layer)
	var collision := terrain.get_world_3d().direct_space_state.intersect_ray(ray)
	return not collision.is_empty() and collision.position.distance_to(hit.position) < 0.08


func _frames(count: int) -> void:
	for index in count:
		await get_tree().physics_frame
		await get_tree().process_frame


func _fixture(path: String, side: int, step: float, height: float, revision: int) -> void:
	var patches: Array[Dictionary] = []
	var edge := -0.5 * side * step
	for z in side:
		for x in side:
			var heights: Array[float] = []
			for j in 4:
				for i in 4:
					var px := x + i / 3.0
					var pz := z + j / 3.0
					heights.append(height + sin(px) * 0.55 + cos(pz) * 0.85)
			patches.append({"origin":[edge + x * step, edge + z * step], "heights":heights})
	var legacy := {"format":"bezier-terrain-v1", "worldSize":side * step, "patchSize":step,
		"origin":[edge, edge], "waterLevel":-2,
		"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch", "patches":patches}
	var portable := Contract.new().from_legacy(legacy)
	_check(portable.ok(), "generate valid portable terrain")
	portable.data.scene.revision = revision
	_write(path, JSON.stringify(portable.data, "", true, true))


func _write(path: String, value: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	_check(file != null, "open " + path)
	if file != null:
		file.store_string(value)


func _check(condition: bool, description: String) -> void:
	if not condition:
		_failures.append(description)
		push_error(description)
