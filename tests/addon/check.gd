extends SceneTree

const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Asset = preload("res://addons/bezier_splatting/runtime/terrain_asset.gd")
const TerrainNode = preload("res://addons/bezier_splatting/runtime/terrain_node.gd")
const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")

const LEGACY: String = "res://fixtures/legacy.bterrain"
const COURT: String = "res://fixtures/courtyard.bterrain"
const SCENE: String = "res://terrain-scene.tscn"
var _failures: Array[String] = []
var _invalidations: int


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures.append(message)
		push_error(message)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	match args[0]:
		"prepare":
			await _prepare()
		"reopen":
			_reopen(float(args[1]))
		"modeler":
			_modeler()
	if _failures.is_empty():
		print("PASS addon " + args[0])
	quit(0 if _failures.is_empty() else 1)


func _prepare() -> void:
	var legacy := ResourceLoader.load(LEGACY) as Asset
	var court := ResourceLoader.load(COURT) as Asset
	var runtime := ResourceLoader.load("res://fixtures/runtime.bterrain") as Asset
	_check(legacy != null and court != null and runtime != null, "imported asset resources must load")
	if legacy == null or court == null or runtime == null:
		return
	_verify_controls(legacy, LEGACY)
	_verify_controls(court, COURT)
	_verify_controls(runtime, "res://fixtures/runtime.bterrain")
	var frozen_path: String = "res://fixtures/original-basin.bterrain"
	if FileAccess.file_exists(frozen_path):
		_verify_controls(ResourceLoader.load(frozen_path) as Asset, frozen_path)
	_check(court.metadata().objectId == "plateau" and court.patch_count() == 2, "stable selected data")
	_check(court.get("patch_grid") == Vector2i(2, 1), "read-only grid metadata")
	var extent: PackedFloat64Array = court.get("extent_source_units")
	var expected_extent: Array[float] = [-4.0, 0.0, -2.0, 4.0, 0.5, 2.0]
	_check(extent.size() == expected_extent.size(), "inspect extent arity")
	for axis in mini(extent.size(), expected_extent.size()):
		_check(extent[axis] == expected_extent[axis], "inspect exact extent")
	_check(not court.metadata().has("editor") and not court.metadata().has("derived"), "editor and derived data excluded")
	_check(legacy.metadata().legacy.settings.seed == 312 and legacy.metadata().water[0].level == 0.15,
		"legacy provenance and water metadata")
	_check(court.create_evaluator().query(0.0, 0.0).height == 0.25, "shared evaluator consumes resource")

	var node: TerrainNode = preload("res://fixtures/packaged_smoke.gd").new()
	node.name = "Terrain"
	node.asset = court
	node.placement_id = "courtyard-ground"
	node.position = Vector3(10, 2, -4)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.DARK_ORANGE
	node.material_override = material
	var other := TerrainNode.new()
	other.name = "Legacy"
	other.asset = legacy
	node.add_child(other)
	other.owner = node
	root.add_child(node)
	await process_frame
	_check(node.rendering_counts().get("splats", 0) == 2048, "imported node creates fixed-density batches")
	node.render_layers = 8
	node.cast_shadows = false
	var fixed_instance: GeometryInstance3D = node._batches.get_child(0)
	_check(fixed_instance.layers == 8 and fixed_instance.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"fixed terrain applies native render and caster settings")
	node.cast_shadows = true
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(12,10,9)
	camera.look_at(Vector3(10,2,-4))
	camera.current = true
	node.adaptive_lod = true
	await process_frame
	await process_frame
	_check(node.rendering_counts().get("visible_patches",0) > 0, "imported node adaptive camera plan")
	var adaptive_batch: MultiMeshInstance3D = node._batches.get_child(0)
	_check(adaptive_batch.layers == 8 and adaptive_batch.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
		"adaptive terrain preserves layers and visible shadow casting")
	var capabilities := node.lighting_diagnostics()
	_check(capabilities.terrain_layers == 8 and capabilities.diagnostics.has("off_camera_terrain_casters_culled"),
		"adaptive terrain diagnoses partial caster visibility")
	node.render_layers = 1
	_check(adaptive_batch.material_override.get_shader_parameter("surface_mode") == 0,
		"imported node uses joined carriers")
	node.surface_mode = 1
	node.seam_diagnostic = 3
	_check(adaptive_batch.material_override.get_shader_parameter("surface_mode") == 1
		and adaptive_batch.material_override.get_shader_parameter("seam_diagnostic") == 3,
		"imported node forwards live seam controls")
	node.surface_mode = 0
	node.seam_diagnostic = 0
	node.projected_lod = false
	node.view_culling = false
	node.cell_budget = 8
	await process_frame
	await process_frame
	_check(node.rendering_counts().get("cells",0) == 8, "imported node applies cell budget and live controls")
	var renderer := node._batches
	var edited := court.duplicate() as BezierTerrainAsset
	var storage := court._storage.duplicate(true)
	storage.heights[5] += 0.01
	edited._storage = storage
	_check(edited.patch_heights(0)[5] != court.patch_heights(0)[5], "coefficient fixture edits the asset copy")
	node.asset = edited
	await process_frame
	await process_frame
	var edit_counts := node.rendering_counts()
	_check(node._batches == renderer, "same-layout asset swap retains the adaptive renderer")
	if edit_counts.get("grouped",false):
		_check(edit_counts.get("coefficient_upload_bytes",0) == 2304
			and edit_counts.get("instance_upload_bytes",-1) == 0, "asset swap uploads only its coefficient chunk")
	node.asset = court
	node.adaptive_lod = false
	await process_frame
	camera.free()
	var transform := node.geometry_to_world()
	_check(transform.origin.is_equal_approx(Vector3(11, 2.5, -5)), "translation is normalized to meters")
	_check(transform.basis.x.is_equal_approx(Vector3(0.0, 0.0, -0.25))
		and transform.basis.y.is_equal_approx(Vector3(0.0, 0.5, 0.0))
		and transform.basis.z.is_equal_approx(Vector3(0.25, 0.0, 0.0)), "row-major placement and unit scaling")
	var packed := PackedScene.new()
	_check(packed.pack(node) == OK and ResourceSaver.save(packed, SCENE) == OK, "save ordinary scene")
	node.free()

	_check_invalid()
	await _check_async()


func _reopen(expected: float) -> void:
	var packed := ResourceLoader.load(SCENE) as PackedScene
	_check(packed != null, "reopen ordinary scene")
	if packed == null:
		return
	var node := packed.instantiate() as TerrainNode
	_check(node.asset != null and node.asset.patch_heights(0)[5] == expected, "reopen sees exact imported controls")
	if node.asset != null:
		_verify_controls(node.asset, COURT)
	var other := node.get_node("Legacy") as TerrainNode
	_verify_controls(other.asset, LEGACY)
	_check(node.position == Vector3(10, 2, -4) and node.placement_id == "courtyard-ground"
		and node.material_override.albedo_color == Color.DARK_ORANGE, "scene overrides survive reimport")
	_check(node.asset != other.asset, "two resources coexist")
	node.free()


func _modeler() -> void:
	var scene := ResourceLoader.load("res://workbench/workbench.tscn") as PackedScene
	var workbench := scene.instantiate()
	root.add_child(workbench)
	var node := TerrainNode.new()
	node.asset = ResourceLoader.load(COURT) as Asset
	workbench.get_node("Preview/Viewport").add_child(node)
	_check(node.is_configured() and node.asset.patch_count() == 2, "standalone preview hosts ordinary terrain instance")
	if node.is_configured():
		_verify_controls(node.asset, COURT)
	workbench.free()


func _verify_controls(asset: Asset, source: String) -> void:
	if asset == null:
		_check(false, "missing resource for " + source)
		return
	var parsed := Contract.new().read_file(source)
	_check(parsed.ok(), "source fixture validates " + source)
	if not parsed.ok():
		return
	var expected: Array = parsed.data.patches if parsed.data.format == "bezier-terrain-v1" else parsed.data.scene.objects[0].geometry.patches
	_check(asset.patch_count() == expected.size(), "patch count " + source)
	if asset.patch_count() != expected.size():
		return
	for index in expected.size():
		var source_bits := PackedFloat64Array(expected[index].heights).to_byte_array()
		if asset.patch_heights(index).to_byte_array() != source_bits:
			_check(false, "binary64 coefficient mismatch at patch %d in %s" % [index, source])
			return


func _check_invalid() -> void:
	for pair: Array in [["missing.json", "io"], ["corrupt.json", "json"], ["future.json", "unsupported_version"],
			["oversize.json", "size"], ["xyz-only.json", "unsupported_geometry"], ["multi.json", "selection"]]:
		var result := Import.read_file("res://fixtures/" + pair[0])
		_check(result.asset == null and result.code == pair[1] and not result.diagnostic().is_empty(), pair[0])
	var native := Import.read_file("res://fixtures/multi.json", "plateau-two")
	_check(native.ok() and native.asset.metadata().objectId == "plateau-two", "explicit object selection")


func _check_async() -> void:
	var job := Import.new()
	var started: int = Time.get_ticks_usec()
	_check(job.start("res://fixtures/large.json") == OK, "start worker")
	var submitted: int = Time.get_ticks_usec() - started
	_check(job.start(LEGACY) == ERR_BUSY, "one request per job")
	var ticks: int = 0
	var result := job.poll()
	while result == null and Time.get_ticks_usec() - started < 60_000_000:
		await process_frame
		ticks += 1
		result = job.poll()
	_check(result != null and result.ok() and ticks > 0, "large worker returns while scene frames advance")
	if result == null or not result.ok():
		return
	print("IMPORT_METRICS ", JSON.stringify({"start_usec": submitted,
		"elapsed_usec": Time.get_ticks_usec() - started, "scene_frames": ticks,
		"patches": result.asset.patch_count(), "input_bytes": FileAccess.get_size("res://fixtures/large.json")}))
	_verify_controls(result.asset, "res://fixtures/large.json")
	var target: String = "res://fixtures/worker-snapshot.res"
	_check(ResourceSaver.save(result.asset, target, ResourceSaver.FLAG_COMPRESS) == OK, "save worker result as native resource")
	var snapshot := ResourceLoader.load(target, "", ResourceLoader.CACHE_MODE_IGNORE) as Asset
	var last: int = result.asset.patch_count() - 1
	_check(snapshot != null and snapshot.patch_count() == result.asset.patch_count()
		and snapshot.patch_heights(last).to_byte_array() == result.asset.patch_heights(last).to_byte_array(),
		"reload worker resource with exact controls")
	var node := TerrainNode.new()
	root.add_child(node)
	node.terrain_changed.connect(func() -> void: _invalidations += 1)
	node.asset = result.asset
	var old: WeakRef = weakref(result.asset)
	result = null
	node.asset = ResourceLoader.load(LEGACY) as Asset
	_check(old.get_ref() == null, "replaced resource is released")
	node.asset.emit_changed()
	_check(_invalidations == 3, "asset swap and resource change invalidate once")
	node.free()
	var abandoned := Import.new()
	_check(abandoned.start(LEGACY) == OK, "start shutdown import")
	var abandoned_ref: WeakRef = weakref(abandoned)
	abandoned = null
	_check(abandoned_ref.get_ref() == null, "shutdown joins the worker without a retained job")
