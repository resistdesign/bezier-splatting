extends Control
## Native guide canvas in the main preview only. The authored surface remains in World3D.
signal rejected(reason: String)
const Edits = preload("res://addons/bezier_splatting/geometry/heightfield_edits.gd")
const Document = preload("res://document/document.gd")
const Preview = preload("res://addons/bezier_splatting/preview/terrain.gd")
const HANDLE_RADIUS := 8.0
const MAX_CHARTS := 12

var scene: Preview
var camera: Camera3D
var patch := -1
var selection: Dictionary[int, bool] = {}
var continuity := "unconstrained"
var message := ""
var pixel_scale := 1.0
var _source: BezierTerrainAsset
var _owner: Document
var _revision: int
var _document_revision: int
var _placement: String
var _object: Dictionary
var _applied: Dictionary[String, PackedFloat64Array] = {}
var _pending: Dictionary[int, float] = {}
var _dirty_preview := false
var _deadline := 0
var _start := 0.0
var _axis_origin := Vector3.ZERO
var _axis := Vector3.UP
var _view_key: Array
var _selection_asset: BezierTerrainAsset
var last_preview_usec := 0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	hide()

func set_active(active: bool) -> void:
	if not active:
		cancel()
	visible = active
	set_process(active)
	queue_redraw()

func set_patch(index: int, declaration: String, additive: bool = false) -> void:
	if not additive:
		selection.clear()
	patch = index
	continuity = declaration
	_selection_asset = scene.terrain.asset
	queue_redraw()

func reconcile(declaration: String) -> void:
	var asset := scene.terrain.asset
	if patch < 0:
		return
	if declaration != continuity or asset == null or _selection_asset == null or asset.grid_dimensions() != _selection_asset.grid_dimensions() \
			or asset.patch_size_in_source_units() != _selection_asset.patch_size_in_source_units() \
			or asset.metadata().objectId != _selection_asset.metadata().objectId \
			or asset.patch_id(patch) != _selection_asset.patch_id(patch):
		set_patch(-1, declaration)
		return
	for address in selection.keys():
		if asset.patch_id(address / 16) != _selection_asset.patch_id(address / 16):
			selection.erase(address)
	_selection_asset = asset
	queue_redraw()

func active_gesture() -> bool:
	return _source != null

func source_position(address: int) -> Vector3:
	var asset := scene.terrain.asset
	var grid := asset.grid_dimensions()
	var index := address / 16
	var stop := asset.bounds_in_source_units()
	var step := asset.patch_size_in_source_units()
	return Vector3(stop[0] + (index % grid.x + (address % 4) / 3.0) * step,
		asset.patch_heights(index)[address % 16],
		stop[2] + (index / grid.x + ((address % 16) / 4) / 3.0) * step)

func describe() -> String:
	if patch < 0:
		return "Click terrain to select an authored patch."
	var asset := scene.terrain.asset
	var step := asset.patch_size_in_source_units()
	var count := selection.size()
	var lines := PackedStringArray(["Patch " + asset.patch_id(patch),
		"%s · %d %s selected" % [continuity.to_upper(), count, "control" if count == 1 else "controls"],
		"Patch %.4f source units · density ≤ %d" % [step, scene.terrain.density],
		"1 source unit = %.4f m" % asset.meters_per_unit(),
		"Green: shared height · Violet: coupled tangent",
		"Shift-click toggles · Esc cancels or clears"])
	var addresses := selection.keys()
	addresses.sort()
	for address: int in addresses:
		var source := source_position(address)
		lines.append("%s [%d,%d]  (%.4f, %.4f, %.4f)" % [asset.patch_id(address / 16),
			address % 4, (address % 16) / 4, source.x, asset.patch_heights(address / 16)[address % 16], source.z])
		var sample := scene.terrain.sample_geometry(source.x, source.z)
		if sample != null:
			lines.append("Surface normal %.3f, %.3f, %.3f" % [sample.normal.x, sample.normal.y, sample.normal.z])
	return "\n".join(lines)

func bounds() -> AABB:
	var points := selection.keys()
	if points.is_empty() and patch >= 0:
		for i in 16:
			points.append(patch * 16 + i)
	if points.is_empty():
		return AABB()
	var transform := scene.terrain.geometry_to_world()
	var box := AABB(transform * source_position(points[0]), Vector3.ZERO)
	for address: int in points:
		box = box.expand(transform * source_position(address))
	return box.grow(scene.terrain.asset.patch_size_in_source_units()
		* transform.basis.x.length() * 0.25)

func hit(point: Vector2) -> int:
	var best := -1
	var distance := HANDLE_RADIUS * 1.6 * pixel_scale
	var transform := scene.terrain.geometry_to_world()
	for chart in _charts():
		for index in 16:
			var address := chart * 16 + index
			var world := transform * source_position(address)
			if camera.is_position_behind(world):
				continue
			var error := camera.unproject_position(world).distance_to(point)
			if error < distance:
				best = address
				distance = error
	return best

func select_control(address: int, additive: bool) -> void:
	address = Edits.logical_address(address, scene.terrain.asset.grid_dimensions(), continuity)
	if additive:
		if selection.has(address):
			selection.erase(address)
		elif selection.size() < Edits.MAX_SELECTION:
			selection[address] = true
	elif not selection.has(address):
		selection.clear()
		selection[address] = true
	queue_redraw()

func begin_drag(document: Document, address: int, point: Vector2) -> void:
	var transform := scene.terrain.geometry_to_world()
	_axis_origin = transform * source_position(address)
	_axis = transform.basis.y
	_start = _ray_height(point)
	if not is_finite(_start):
		message = "Turn the view away from the height axis to drag."
	else:
		_begin(document)

func move_drag(point: Vector2) -> void:
	if not active_gesture():
		return
	var height := _ray_height(point)
	if is_finite(height):
		_pending = _requests(height - _start, false)
		_dirty_preview = true
		if scene.terrain.asset.patch_count() > 1024:
			_deadline = Time.get_ticks_msec() + 240

func _ray_height(point: Vector2) -> float:
	var ray := camera.project_ray_normal(point)
	var origin := camera.project_ray_origin(point) - _axis_origin
	var basis := _axis.normalized()
	var cosine := ray.dot(basis)
	var denominator := 1.0 - cosine * cosine
	if denominator < 0.0025:
		return NAN
	return (basis.dot(origin) - cosine * ray.dot(origin)) / (denominator * _axis.length())

func number(document: Document, text: String, absolute: bool) -> bool:
	if selection.is_empty() or not text.is_valid_float() or not is_finite(text.to_float()):
		message = "Enter a finite height or delta and select at least one control."
		return false
	if not _begin(document):
		return false
	_pending = _requests(text.to_float(), absolute)
	_dirty_preview = true
	return commit()

func _requests(value: float, absolute: bool) -> Dictionary[int, float]:
	var changes: Dictionary[int, float] = {}
	for address in selection:
		changes[address] = value - _source.patch_heights(address / 16)[address % 16] if absolute else value
	return changes

func _begin(document: Document) -> bool:
	if active_gesture() or selection.is_empty():
		return false
	_placement = scene.terrain.placement_id
	_object = document.placed_object(_placement)
	if _object.is_empty() or _object.geometry.kind != "heightfield":
		message = "The current placement has no editable scalar object."
		return false
	_source = scene.terrain.asset
	_revision = scene.terrain.terrain_revision
	_document_revision = document.revision()
	_owner = document
	_deadline = Time.get_ticks_msec()
	message = ""
	return true

func _preview() -> bool:
	var start := Time.get_ticks_usec()
	_dirty_preview = false
	var terrain := scene.terrain
	if terrain.terrain_revision != _revision or _owner.revision() != _document_revision:
		return _reject("The terrain changed during the gesture.")
	var result := Edits.solve(_source, continuity, _pending)
	if not result.error.is_empty():
		return _reject(result.error)
	if result.changes == _applied:
		return true
	var install := result.changes.duplicate()
	if not _applied.is_empty() and not _applied.keys().all(func(id: String) -> bool: return install.has(id)):
		for index in _object.geometry.patches.size():
			var id: String = _source.patch_id(index)
			if _applied.has(id) and not install.has(id):
				install[id] = _source.patch_heights(index)
	if terrain.apply_patch_edits(install, _revision) != OK:
		return _reject("The candidate could not be installed.")
	_revision = terrain.terrain_revision
	_applied = result.changes
	last_preview_usec = Time.get_ticks_usec() - start
	queue_redraw()
	return true

func _reject(reason: String) -> bool:
	message = reason
	cancel()
	rejected.emit(reason)
	return false

func commit() -> bool:
	if not active_gesture():
		return false
	if scene.terrain.terrain_revision != _revision or _owner.revision() != _document_revision:
		message = "The terrain changed during the gesture."
		cancel()
		return false
	if _dirty_preview and not _preview():
		return false
	if _applied.is_empty():
		cancel()
		message = "Height unchanged."
		return true
	var object := _object.duplicate(true)
	for record: Dictionary in object.geometry.patches:
		if _applied.has(record.id):
			record.heights = Array(_applied[record.id])
	object.geometry.erase("generator")
	var document := _owner
	var status := document.begin()
	if status == OK:
		status = document.put("objects", object)
		if status == OK:
			status = document.commit()
		else:
			document.cancel()
	if status != OK:
		message = document.diagnostic if not document.diagnostic.is_empty() else "The document rejected this edit."
		cancel()
		return false
	_selection_asset = scene.terrain.asset
	_reset()
	message = "Control heights committed."
	return true

func cancel() -> void:
	if _source != null and scene.terrain.terrain_revision == _revision and not _applied.is_empty():
		scene.terrain.install_terrain(_source, _placement, _revision)
	_reset()
	queue_redraw()

func _reset() -> void:
	_source = null
	_owner = null
	_object = {}
	_applied.clear()
	_pending.clear()
	_dirty_preview = false

func _charts() -> Array[int]:
	var result: Array[int] = []
	if patch >= 0:
		result.append(patch)
	var addresses := selection.keys()
	addresses.sort()
	for address: int in addresses:
		var chart: int = address / 16
		if not result.has(chart):
			result.append(chart)
	var grid := scene.terrain.asset.grid_dimensions()
	for address: int in addresses:
		for chart in Edits.coupled_charts(address, grid, continuity):
			if result.size() >= MAX_CHARTS:
				return result
			if not result.has(chart):
				result.append(chart)
	return result

func _process(_delta: float) -> void:
	if _dirty_preview and Time.get_ticks_msec() >= _deadline:
		_preview()
		_deadline = Time.get_ticks_msec() + 120
	var key := [camera.global_transform, camera.get_camera_projection(), scene.terrain.terrain_revision,
		scene.terrain.geometry_to_world(), pixel_scale]
	if key != _view_key:
		_view_key = key
		queue_redraw()

func _draw() -> void:
	if not visible or patch < 0 or scene == null or not scene.terrain.is_configured():
		return
	var terrain := scene.terrain
	var transform := terrain.geometry_to_world()
	var grid := terrain.asset.grid_dimensions()
	var tint := Color(0.63, 0.86, 1.0, 0.85)
	for chart in _charts():
		var points := PackedVector2Array()
		var front := PackedByteArray()
		for i in 16:
			var world := transform * source_position(chart * 16 + i)
			front.append(int(not camera.is_position_behind(world)))
			points.append(camera.unproject_position(world))
		for i in 16:
			if not front[i]:
				continue
			if i % 4 != 3 and front[i+1]:
				draw_line(points[i], points[i+1], tint, pixel_scale * (2.0 if i < 4 or i >= 12 else 1.0), true)
			if i < 12 and front[i+4]:
				draw_line(points[i], points[i+4], tint, pixel_scale * (2.0 if i % 4 in [0, 3] else 1.0), true)
			var address := Edits.logical_address(chart * 16 + i, grid, continuity)
			var selected := selection.has(address)
			var color := Color(0.42, 0.72, 1.0)
			if selected:
				color = Color(1.0, 0.73, 0.21)
			elif _shared(chart, i, grid):
				color = Color(0.50, 0.99, 0.82)
			elif continuity == "c1" and Edits.coupled_charts(chart * 16 + i, grid, continuity).size() > 1:
				color = Color(0.87, 0.62, 1.0)
			var radius := pixel_scale * (7.0 if selected else 4.0)
			draw_circle(points[i], radius + pixel_scale, Color(0.04, 0.09, 0.14), true, -1.0, true)
			draw_circle(points[i], radius, color, true, -1.0, true)
			if selected:
				var top := transform * (source_position(chart * 16 + i) + Vector3.UP * terrain.asset.patch_size_in_source_units() * 0.24)
				if not camera.is_position_behind(top):
					draw_line(points[i], camera.unproject_position(top), color, 2.0 * pixel_scale, true)

func _shared(chart: int, index: int, grid: Vector2i) -> bool:
	return continuity != "unconstrained" and ((index % 4 == 0 and chart % grid.x > 0)
		or (index % 4 == 3 and chart % grid.x + 1 < grid.x)
		or (index < 4 and chart >= grid.x) or (index >= 12 and chart / grid.x + 1 < grid.y))
