extends Node
## Exercises the workbench and shared terrain through their normal editing and file actions.
const Net = preload("res://workbench/control_net.gd")
const Navigation = preload("res://workbench/camera_navigation.gd")
const Doc = preload("res://document/document.gd")
const Terrain = preload("res://addons/bezier_splatting/preview/terrain.gd")
const Edits = preload("res://addons/bezier_splatting/geometry/heightfield_edits.gd")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")

var _failures: Array[String] = []
var _report: Dictionary
var _output: String
var _graphical := false

func run(host: Control, destination: String) -> void:
	_output = destination
	_graphical = DisplayServer.get_name() != "headless"
	_report = {"adapter": RenderingServer.get_video_adapter_name(),
		"backend": RenderingServer.get_current_rendering_method(), "packaged": not OS.has_feature("editor"),
		"graphical": _graphical}
	await _frames(10)
	var scene := host.get("scene") as Terrain
	var nav := host.get("nav") as Navigation
	var net := host.get("control_net") as Net
	var view := host.get("viewport") as SubViewport
	_report.framebuffer = [view.size.x, view.size.y]
	_report.scale = host.get_window().content_scale_factor
	_capture(host.get_window(), "01-original")
	if OS.get_cmdline_user_args().has("--control-net-large"):
		await _large(host, scene, net, nav, view)
	else:
		await _small(host, scene, net, nav, view)
	_report.failures = _failures
	var report_file := FileAccess.open(destination.path_join("report.json"), FileAccess.WRITE)
	if report_file != null:
		report_file.store_string(JSON.stringify(_report, "\t"))
		report_file.close()
	else:
		_check(false, "write evidence")
	if _failures.is_empty():
		print("PASS terrain control net")
	get_tree().quit(0 if _failures.is_empty() else 1)

func _small(host: Control, scene: Terrain, net: Net, nav: Navigation, view: SubViewport) -> void:
	var terrain := scene.terrain
	var document := host.get("document") as Doc
	var original := document.snapshot()
	var original_asset := terrain.asset
	terrain.collision_enabled = true
	scene.water.animated = false
	scene.water.wave_time = 1.25
	_math(original_asset)
	_press(host, "ControlNet")
	var center := Vector2(view.size) / 2.0
	var hit := terrain.intersect_ray(nav.camera.project_ray_origin(center), nav.camera.project_ray_normal(center), nav.camera.far)
	_click(host, center, true)
	_check(hit != null and net.patch >= 0 and terrain.asset.patch_id(net.patch) == hit.patch_id,
		"analytic viewport pick identifies the stable patch")
	if net.patch < 0:
		return
	host.call("frame_selection")
	await _frames(4)
	_capture(host.get_window(), "02-authored-net")
	net.hide()
	await _frames(4)
	_capture(view, "02-fixed-before")
	var reflection_before := _reflection_image(scene)
	_report.before = _resources(scene, view)
	net.show()
	var address := net.patch * 16 + 5
	var source := net.source_position(address)
	var query_x := source.x + scene.terrain.asset.patch_size_in_source_units() * 0.07
	var sample := terrain.sample_geometry(query_x, source.z)
	var transform := terrain.geometry_to_world()
	var point := nav.camera.unproject_position(transform * source)
	var displaced := nav.camera.unproject_position(transform * (source + Vector3.UP * 1.25))
	_click(host, point, true)
	_check(net.active_gesture() and net.selection.has(address), "perspective height handle starts a gesture")
	var stamp := Time.get_ticks_usec()
	_move(host, displaced)
	await _frames(4)
	_report.preview_usec = net.last_preview_usec
	_check(terrain.asset != original_asset and document.snapshot() == original, "preview changes live terrain only")
	_capture(host.get_window(), "03-live-height")
	var commit_started := Time.get_ticks_usec()
	_click(host, displaced, false)
	_report.commit_usec = Time.get_ticks_usec() - commit_started
	_report.transaction = document.last_terrain_commit
	_report.drag_elapsed_usec = Time.get_ticks_usec() - stamp
	var edited := document.snapshot()
	_check(document.revision() == int(original.scene.revision) + 1 and document.can_undo() and document.dirty(),
		"one revision and undo step per drag")
	_check(absf(net.source_position(address).y - source.y - 1.25) < 0.001, "drag follows authored height")
	var updated := terrain.sample_geometry(query_x, source.z)
	_check(updated != null and sample != null and updated.position.y > sample.position.y and updated.normal != sample.normal,
		"analytic evaluation and normal respond to authoritative controls")
	if updated != null:
		var ray := terrain.intersect_ray(updated.position + Vector3.UP * 10.0, Vector3.DOWN, 20.0)
		_check(ray != null and ray.patch_id == updated.patch_id and ray.position.distance_to(updated.position) < 0.001,
			"analytic ray resolves the edited surface")
	_unchanged(original, edited)
	net.hide()
	await _frames(9)
	_report.after = _resources(scene, view)
	_check(_report.after.collision.get("revision", 0) > _report.before.collision.get("revision", 0)
		and _report.after.collision.get("chunks", 0) == _report.before.collision.get("chunks", -1),
		"collision republishes at the same independent spacing and chunk count")
	_capture(view, "03-fixed-after")
	var reflection_after := _reflection_image(scene)
	if reflection_before != null and reflection_after != null:
		_report.reflection_pixels_changed = reflection_before.get_data() != reflection_after.get_data()
		_check(_report.reflection_pixels_changed, "fixed-pose optical reflection follows the terrain edit")
	if scene.terrain.reference_order_gpu and _graphical:
		var before_shadow: int = _report.before.shadow.get("shadow_resource", 0)
		var after_shadow: int = _report.after.shadow.get("shadow_resource", 0)
		_check(before_shadow != 0 and after_shadow != 0 and before_shadow != after_shadow
			and _report.after.shadow.get("shadow_updates", 0) > 0,
			"cached shadow republishes its texture after coefficient edits")
		_check(_report.after.projection.get("ground_bound", false)
			and _report.after.projection.get("shadow_resource", 0) == after_shadow,
			"projected receiver uses the new shared shadow resource")
	net.show()
	var empty: Dictionary[String, PackedFloat64Array] = {}
	_check(terrain.apply_patch_edits(empty, terrain.terrain_revision - 1) == ERR_BUSY, "runtime rejects stale revision")
	host.call("undo_document")
	_check(document.snapshot() == original and not document.dirty() and not document.can_undo(), "undo restores exact clean snapshot")
	host.call("redo_document")
	_check(document.snapshot() == edited and document.dirty(), "redo restores exact edited snapshot")
	_check(net.selection.has(address), "undo and redo resolve the selected stable control")
	_press(host, "Projection")
	_check(nav.camera.projection == Camera3D.PROJECTION_ORTHOGONAL, "orthographic navigation retained")
	point = nav.camera.unproject_position(transform * net.source_position(address))
	_click(host, point, true)
	_move(host, point + Vector2(0, -24))
	await _frames(4)
	host.get_window().focus_exited.emit()
	_check(not net.active_gesture() and document.snapshot() == edited, "focus loss cancels an installed preview")
	_click(host, point, true)
	_move(host, point + Vector2(0, -12))
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	host.call("_input", escape)
	_check(not net.active_gesture() and document.snapshot() == edited, "Escape cancels the gesture")
	_click(host, point, true)
	_press(host, "PreviewToggle")
	_check(not net.active_gesture() and not net.visible and document.snapshot() == edited, "hidden preview cancels the gesture")
	_press(host, "PreviewToggle")
	if _graphical:
		var extent := host.get_window().size
		host.get_window().size = (Vector2(extent) * 0.87).round()
		await _frames(5)
		_check(net.visible and net.selection.has(address), "resize preserves control selection")
		host.get_window().size = extent
		await _frames(5)
	var before_noop := terrain.terrain_revision
	host.call("submit_control_height", "inf")
	_check(document.snapshot() == edited and terrain.terrain_revision == before_noop, "invalid input is atomic")
	var value := host.find_child("ControlValue", true, false) as LineEdit
	value.text = "0"
	_press(host, "AddHeight")
	_check(document.snapshot() == edited and terrain.terrain_revision == before_noop, "zero delta is a no-op")
	_check(document.save(_output.path_join("edited.document.json"), true) == OK and not document.dirty(), "save authored controls")
	var reopened := Doc.new()
	_check(reopened.open(document.path) == OK and reopened.snapshot() == edited, "saved edit reopens exactly")
	_check(document.export_runtime(_output.path_join("edited.runtime.json"), true) == OK, "export portable authored controls")
	if updated != null:
		_report.roundtrip = {"patch": updated.patch_id, "x": query_x, "z": source.z,
			"height": updated.position.y, "normal": [updated.normal.x, updated.normal.y, updated.normal.z]}
	_press(host, "Generator")
	_check(host.get("generator_open") and not net.visible, "generator isolates the guide canvas")
	host.call("cancel_generation")
	host.call("toggle_generator")
	_check(document.snapshot() == edited, "generator cancel preserves manual controls")
	await _coupled(host, scene, net, nav, view)

func _coupled(host: Control, scene: Terrain, net: Net, nav: Navigation, view: SubViewport) -> void:
	var document := host.get("document") as Doc
	var data := _generated(document.snapshot(), 6)
	data.scene.metersPerUnit = 1.75
	data.scene.instances[0].transform.basis = [1,0,0,0,0.8,-0.6,0,0.6,0.8]
	if not _mount(host, scene, document, data):
		return
	host.call("frame_world")
	_press(host, "ControlNet")
	_pick_center(host, view)
	if net.patch < 0:
		_check(false, "analytic picking on the transformed terrain")
		return
	host.call("frame_selection")
	await _frames(4)
	var asset := scene.terrain.asset
	var grid := asset.grid_dimensions().x
	# Use the lower or upper interior row of the selected patch whichever abuts another patch.
	var address := net.patch * 16 + (10 if net.patch % grid + 1 < grid else 9)
	var transform := scene.terrain.geometry_to_world()
	var start := net.source_position(address)
	var point := nav.camera.unproject_position(transform * start)
	var end := nav.camera.unproject_position(transform * (start + Vector3.UP * 0.75))
	_click(host, point, true)
	_move(host, end)
	await _frames(3)
	_click(host, end, false)
	_check(absf(net.source_position(address).y - start.y - 0.75) < 0.001,
		"tangent drag follows transformed authored Y")
	var corner := net.patch * 16 + (15 if net.patch % grid + 1 < grid else 12)
	var corner_point := nav.camera.unproject_position(transform * net.source_position(corner))
	_click(host, corner_point, true, true)
	_check(net.selection.size() >= 2, "Shift adds another control")
	_click(host, corner_point, true, true)
	_check(net.selection.size() == 1, "repeated Shift-click toggles the logical control")
	_click(host, corner_point, true, true)
	var current := document.revision()
	var value := host.find_child("ControlValue", true, false) as LineEdit
	value.text = "0.2"
	_press(host, "AddHeight")
	_check(document.revision() == current + 1 and scene.terrain.asset.create_evaluator().seam_errors().c1 <= 1e-6,
		"numeric multi-selection preserves C1")
	await _frames(5)
	_capture(host.get_window(), "04-coupled-net")
	var before_stale := document.snapshot()
	var chosen := net.source_position(address)
	var drag := nav.camera.unproject_position(transform * chosen)
	_click(host, drag, true)
	_check(net.active_gesture(), "selected transformed control starts a second gesture")
	var runtime := scene.terrain
	var id := runtime.asset.patch_id(address / 16)
	var unchanged: Dictionary[String, PackedFloat64Array] = {}
	unchanged[id] = runtime.asset.patch_heights(address / 16)
	runtime.install_terrain(runtime.asset.with_patch_edits(unchanged), runtime.placement_id)
	_click(host, drag, false)
	_check(not net.active_gesture() and document.snapshot() == before_stale and net.message.contains("changed"),
		"stale gesture cannot publish")
	_click(host, drag, true)
	var preview := host.get("preview") as SubViewportContainer
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.position = preview.get_global_transform_with_canvas() * Vector2(-4, drag.y - 10)
	host.call("_input", release)
	_check(not net.active_gesture() and document.revision() == int(before_stale.scene.revision) + 1,
		"release outside the viewport commits one gesture")
	host.call("clear_controls")
	net.select_control(address, false)
	host.call("inspect_controls")
	var target := runtime.asset.patch_heights(address / 16)[address % 16] + 0.125
	value.text = "%.9f" % target
	_press(host, "SetHeight")
	_check(absf(runtime.asset.patch_heights(address / 16)[address % 16] - value.text.to_float()) < 1e-9,
		"numeric absolute height is applied to the authoritative coefficient")
	_c1_math(asset)

func _large(host: Control, scene: Terrain, net: Net, nav: Navigation, view: SubViewport) -> void:
	var document := host.get("document") as Doc
	var original := _generated(document.snapshot(), 96)
	if not _mount(host, scene, document, original):
		return
	scene.water.animated = false
	host.call("frame_world")
	await _frames(15)
	_press(host, "ControlNet")
	_pick_center(host, view)
	if net.patch < 0:
		_check(false, "large scene analytic pick")
		return
	host.call("frame_selection")
	await _frames(10)
	_report.before = _resources(scene, view)
	_report.before.completed_render_ms = await _pacing(18)
	var address := net.patch * 16 + 5
	var basis := scene.terrain.geometry_to_world()
	var start := net.source_position(address)
	var point := nav.camera.unproject_position(basis * start)
	var end := nav.camera.unproject_position(basis * (start + Vector3.UP * 1.0))
	_capture(host.get_window(), "05-large-before")
	_click(host, point, true)
	_move(host, end)
	await get_tree().create_timer(0.35).timeout
	await _frames(6)
	_report.preview_usec = net.last_preview_usec
	_capture(host.get_window(), "06-large-preview")
	var stamp := Time.get_ticks_usec()
	_click(host, end, false)
	_report.commit_usec = Time.get_ticks_usec() - stamp
	_report.transaction = document.last_terrain_commit
	_check(document.can_undo() and absf(net.source_position(address).y - start.y - 1.0) < 0.001, "large scene commits the drag")
	await _frames(6)
	_report.after = _resources(scene, view)
	_report.after.completed_render_ms = await _pacing(18)
	_capture(host.get_window(), "07-large-committed")
	if OS.get_cmdline_user_args().has("--control-net-latency-series"):
		await _latency_series(host, scene, net, nav)

func _latency_series(host: Control, scene: Terrain, net: Net, nav: Navigation) -> void:
	var document := host.get("document") as Doc
	var chart := net.patch
	var value := host.find_child("ControlValue", true, false) as LineEdit
	var events: Array[Dictionary] = []
	var peak_bytes := 0.0
	var transform := scene.terrain.geometry_to_world()
	for i in 36:
		net.set_patch(chart, "c1")
		var address: int = chart * 16 + [5, 7, 15][i % 3]
		var sample := net.source_position(address)
		var point := nav.camera.unproject_position(transform * sample)
		var end := nav.camera.unproject_position(transform * (sample + Vector3.UP * 0.03))
		var drag := i % 2 == 0
		if drag:
			_click(host, point, true)
			_check(net.active_gesture(), "drag series starts on an authored handle")
			_move(host, end)
		else:
			net.select_control(address, false)
			host.call("inspect_controls")
			value.text = "-0.025"
		await _frames(1)
		var previous := document.revision()
		var capture := {"usec": 0}
		var published := func() -> void: capture.usec = Time.get_ticks_usec()
		document.changed.connect(published, CONNECT_ONE_SHOT)
		var stamp := Time.get_ticks_usec()
		if drag:
			_click(host, end, false)
		else:
			_press(host, "AddHeight")
		var callback_usec := Time.get_ticks_usec() - stamp
		var stage := document.last_terrain_commit.duplicate()
		if document.changed.is_connected(published):
			document.changed.disconnect(published)
		_check(document.revision() == previous + 1 and capture.usec >= stamp, "one accepted revision per measured gesture")
		await get_tree().process_frame
		var process_usec := Time.get_ticks_usec() - stamp
		if _graphical:
			await RenderingServer.frame_post_draw
		var allocated := Performance.get_monitor(Performance.MEMORY_STATIC)
		peak_bytes = maxf(peak_bytes, allocated)
		events.append({"kind": "drag" if drag else "numeric", "handle": address % 16,
			"publish_usec": capture.usec - stamp, "callback_usec": callback_usec,
			"next_process_usec": process_usec, "next_frame_usec": Time.get_ticks_usec() - stamp, "static_bytes": allocated,
			"history": document.history_metrics(), "stages": stage})
	var accepted := document.snapshot()
	var revision := document.revision()
	var history: Array[Dictionary] = []
	for i in 12:
		await _frames(1)
		var stamp := Time.get_ticks_usec()
		host.call("undo_document" if i < 6 else "redo_document")
		var callback_usec := Time.get_ticks_usec() - stamp
		await get_tree().process_frame
		var process_usec := Time.get_ticks_usec() - stamp
		if _graphical:
			await RenderingServer.frame_post_draw
		history.append({"kind": "undo" if i < 6 else "redo", "callback_usec": callback_usec,
			"next_process_usec": process_usec, "next_frame_usec": Time.get_ticks_usec() - stamp, "revision": document.revision()})
	_check(document.snapshot() == accepted and document.revision() == revision, "undo and redo series returns to exact accepted revision")
	_check(not document.can_redo(), "redo exhausted")
	value.text = "0"
	_press(host, "AddHeight")
	_check(document.revision() == revision, "numeric zero creates no history")
	var point := nav.camera.unproject_position(transform * net.source_position(chart * 16 + 5))
	_click(host, point, true)
	_move(host, point + Vector2(0, -12))
	host.call("cancel_drag")
	_check(document.snapshot() == accepted and not net.active_gesture(), "canceled edit keeps series revision exact")
	_report.series = {"events": events, "history": history, "peak_observed_static_bytes": peak_bytes,
		"retained": document.history_metrics()}

func _math(asset: BezierTerrainAsset) -> void:
	var request: Dictionary[int, float] = {15: 1.0}
	var c0 := Edits.solve(asset, "c0", request)
	_check(c0.error.is_empty() and c0.changes.size() == 4 and asset.with_patch_edits(c0.changes).create_evaluator().seam_errors().c0 <= 1e-9,
		"C0 four-chart corner changes exactly four records")
	var loose := Edits.solve(asset, "unconstrained", request)
	_check(loose.error.is_empty() and loose.changes.size() == 1, "unconstrained seam edits one patch")
	var bad: Dictionary[int, float] = {0: INF}
	_check(not Edits.solve(asset, "unconstrained", bad).error.is_empty(), "nonfinite delta rejected")
	bad = {0: 2000000.0}
	_check(not Edits.solve(asset, "c0", bad).error.is_empty(), "height bound enforced")

func _c1_math(asset: BezierTerrainAsset) -> void:
	var a: Dictionary[int, float] = {15: 1.0, 10: 0.2, 0: 0.5}
	var b: Dictionary[int, float] = {0: 0.5, 10: 0.2, 15: 1.0}
	var result := Edits.solve(asset, "c1", a)
	_check(result.error.is_empty() and result.changes == Edits.solve(asset, "c1", b).changes, "C1 solve independent of selection enumeration")
	var edited := asset.with_patch_edits(result.changes)
	_check(edited != null and edited.create_evaluator().seam_errors().c1 < 1e-6 and result.changes.size() == 4,
		"joint endpoint, tangent and exterior solve preserves all physical slopes in its stencil")
	if edited != null:
		for i in asset.patch_count():
			_check(asset.patch_id(i) == edited.patch_id(i), "stable patch record")
			if not result.changes.has(asset.patch_id(i)):
				_check(asset.patch_heights(i) == edited.patch_heights(i), "outside stencil is exact")
	var conflicting: Dictionary[int, float] = {15: 1.0, 28: 2.0}
	var rejected := Edits.solve(asset, "c1", conflicting)
	_check(not rejected.error.is_empty() and rejected.changes.is_empty(), "conflicting duplicate corner intent is atomic")

func _unchanged(before: Dictionary, after: Dictionary) -> void:
	var a: Dictionary = before.scene
	var b: Dictionary = after.scene
	for key in a:
		if key not in ["revision", "objects"]:
			_check(a[key] == b[key], "preserve scene field " + key)
	var source: Array = a.objects[0].geometry.patches
	var destination: Array = b.objects[0].geometry.patches
	var changed := 0
	for i in source.size():
		if source[i] != destination[i]:
			changed += 1
	_check(changed == 1, "one interior C0 edit changes exactly one patch record")

func _generated(data: Dictionary, grid: int) -> Dictionary:
	var geometry: Dictionary = data.scene.objects[0].geometry
	var job := Job.new(Job.VERSION, {"preset": "hills", "seed": 312, "relief": 1.0,
		"scale": 1.0, "detail": 0.4, "size": 384 if grid == 96 else 24, "grid": grid}, geometry.materialId)
	job.advance(grid * 2 + 3)
	data.scene.objects[0].geometry = job.geometry()
	data.scene.objects[0].geometry["continuity"] = "c1"
	return data

func _mount(host: Control, scene: Terrain, document: Doc, data: Dictionary) -> bool:
	host.call("leave_controls")
	var validated := Codec.new().validate(data)
	if not validated.ok():
		_check(false, "generated fixture " + validated.path + " " + validated.message)
		return false
	if scene.install_composition(data, "") != OK:
		_check(false, "mount generated fixture: " + scene.composition_error)
		return false
	if document.load_data(data) != OK:
		_check(false, "load generated fixture: " + document.diagnostic)
		return false
	host.call("refresh_bounds")
	host.call("select_terrain")
	return true

func _pick_center(host: Control, view: SubViewport) -> void:
	_click(host, Vector2(view.size) / 2.0, true)

func _click(host: Control, point: Vector2, down: bool, additive: bool = false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.shift_pressed = additive
	event.position = point
	host.call("viewport_input", event)

func _move(host: Control, point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	host.call("viewport_input", event)

func _press(host: Control, name: String) -> void:
	var button := host.find_child(name, true, false) as Button
	if button != null:
		button.pressed.emit()

func _frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
		if _graphical:
			await RenderingServer.frame_post_draw

func _resources(scene: Terrain, view: SubViewport) -> Dictionary:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	return {"terrain": scene.terrain.rendering_counts(), "revision": scene.terrain.terrain_revision,
		"water": scene.water.rendering_counts(), "shadow": scene.shadow_provider.stats(),
		"projection": scene.projector.projection_stats(), "reflection": scene.water.reflection_stats(),
		"collision": scene.terrain.collision_stats(),
		"video_bytes": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"viewport_cpu_ms": RenderingServer.viewport_get_measured_render_time_cpu(rid),
		"viewport_gpu_ms": RenderingServer.viewport_get_measured_render_time_gpu(rid)}

func _reflection_image(scene: Terrain) -> Image:
	var texture := scene.water.reflection_texture()
	return texture.get_image() if _graphical and texture != null else null

func _pacing(count: int) -> PackedFloat64Array:
	var intervals := PackedFloat64Array()
	if _graphical:
		var previous := Time.get_ticks_usec()
		for i in count:
			await _frames(1)
			var now := Time.get_ticks_usec()
			intervals.append((now - previous) / 1000.0)
			previous = now
	return intervals

func _capture(view: Viewport, name: String) -> void:
	if _graphical:
		_check(view.get_texture().get_image().save_png(_output.path_join(name + ".png")) == OK, "capture " + name)

func _check(ok: bool, label: String) -> void:
	if not ok:
		_failures.append(label)
		push_error(label)
