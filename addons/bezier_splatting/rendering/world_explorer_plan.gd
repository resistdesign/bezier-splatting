extends RefCounted
## World Explorer v9 viewPatch / outsideFrustum / renderTerrain.
## Grid geometry is cached independently of the camera and the light-space plan.

const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const MINIMUM := 8
const RADIUS := 0.8
const MAX_SUBMITTED_CELLS := 16_777_216

class Chart:
	var index: int
	var rank: int
	var hull: AABB
	var center: Vector3
	var curvature: float
	var radius: float
	var hull_center: Vector3
	var hull_half: Vector3

class Chunk:
	var charts: Array[Chart] = []
	var hull: AABB
	var curvature: float
	var center: Vector3
	var half: Vector3

var _chunks: Array[Chunk] = []
var _chart_count: int
var water_tiles: bool
var _traversal := PackedInt32Array()
var _distances := PackedFloat64Array()
var _slots := PackedInt32Array()

func rebuild(chunks: Array[Plan.Chunk], count: int) -> void:
	_chart_count = count
	_chunks.clear()
	_traversal.clear()
	_distances.resize(count)
	_slots.resize(count)
	for source: Plan.Chunk in chunks:
		var chunk := Chunk.new()
		for item: Plan.Chart in source.charts:
			var chart := Chart.new()
			chart.index = item.index
			chart.rank = _traversal.size()
			chart.hull = item.bounds
			chart.hull_center = chart.hull.get_center()
			chart.hull_half = chart.hull.size * 0.5
			chart.center = chart.hull_center
			chart.center.y = item.midpoint_height
			var half := chart.hull.size * 0.5
			half.y = maxf(chart.hull.end.y - chart.center.y, chart.center.y - chart.hull.position.y)
			chart.radius = half.length()
			chart.curvature = item.curvature
			chunk.hull = chart.hull if chunk.charts.is_empty() else chunk.hull.merge(chart.hull)
			chunk.curvature = maxf(chunk.curvature, chart.curvature)
			chunk.charts.append(chart)
			_traversal.append(chart.index)
		chunk.center = chunk.hull.get_center()
		chunk.half = chunk.hull.size * 0.5
		_chunks.append(chunk)

## The frozen camera is perspective. Transform planes to source units and
## require a similarity transform so radial distance retains its meaning.
func plan(camera: Camera3D, transform: Transform3D, framebuffer: Vector2, maximum: int,
		pixel_error: float, adaptive: bool, cull: bool, mirror_plane: Vector4,
		mirror_source: Camera3D = null) -> Dictionary:
	if camera.projection != Camera3D.PROJECTION_PERSPECTIVE or maximum < MINIMUM:
		return {"status":"unsupported perspective or density"}
	var scale := transform.basis.x.length()
	if scale <= 0.0 or not transform.basis.is_equal_approx(transform.basis.orthonormalized().scaled(Vector3.ONE * scale)):
		return {"status":"unsupported non-uniform transform"}
	var inverse := transform.affine_inverse()
	var eye := inverse * camera.get_camera_transform().origin
	var focal := framebuffer.y / (2.0 * tan(deg_to_rad(camera.fov) * 0.5))
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		focal = framebuffer.x / (2.0 * tan(deg_to_rad(camera.fov) * 0.5))
	var footprint := 0.62 if water_tiles else RADIUS
	var weight := footprint * footprint * focal * (1.0 if water_tiles else 1.5) / pixel_error
	var planes: Array[Plane] = []
	if is_instance_valid(mirror_source) and mirror_plane != Vector4.ZERO:
		# v9 mirrors the main projection, even when the mirror target's rounded
		# dimensions produce a slightly different aspect ratio.
		var mirror := Plane(Vector3(mirror_plane.x, mirror_plane.y, mirror_plane.z), -mirror_plane.w)
		for plane: Plane in mirror_source.get_frustum():
			var point := plane.normal * plane.d
			planes.append(inverse * Plane(plane.normal.bounce(mirror.normal), mirror.project(point) * 2.0 - point))
	else:
		for plane: Plane in camera.get_frustum():
			planes.append(inverse * plane)
	if mirror_plane != Vector4.ZERO:
		# The planner's outside planes point away from the accepted half-space.
		planes.append(inverse * Plane(-Vector3(mirror_plane.x, mirror_plane.y, mirror_plane.z), mirror_plane.w))
	var selection := PackedInt32Array()
	selection.resize(_chart_count)
	var order: Array[int] = []
	var normals := PackedVector3Array()
	for plane: Plane in planes:
		normals.append(plane.normal.abs())
	var selected := 0
	var minimum_near := 1.0 / scale
	var tested := 0
	var chunks_rejected := 0
	var cells := 0
	var began := Time.get_ticks_usec()
	for chunk: Chunk in _chunks:
		var classification := 0
		if cull:
			classification = _classify(chunk.center, chunk.half, _margin(chunk.curvature, footprint, MINIMUM), planes, normals)
			if classification < 0:
				chunks_rejected += 1
				continue
		for chart: Chart in chunk.charts:
			var d2 := eye.distance_squared_to(chart.center)
			var density := maximum
			if adaptive:
				var near := maxf(minimum_near, sqrt(d2) - chart.radius)
				density = clampi(ceili(sqrt(chart.curvature * weight / near) / 4.0) * 4, MINIMUM, maximum)
			if cull and classification == 0:
				tested += 1
				if _classify(chart.hull_center, chart.hull_half, _margin(chart.curvature, footprint, density), planes, normals) < 0:
					continue
			selection[chart.index] = density
			_distances[selected] = d2
			_slots[selected] = chart.rank
			selected += 1
			cells += density * density
			if cells > MAX_SUBMITTED_CELLS:
				return {"status":"exceptional reference cell limit", "requested_cells":cells}
	var sort_started := Time.get_ticks_usec()
	# A nonnegative binary64 distance sorts by its IEEE bits. The pinned
	# single-precision Vector3 distance has 29 unused mantissa bits.
	# Use those bits for traversal rank, preserving exact stable ties.
	var keys := _distances.to_byte_array().to_int64_array()
	keys.resize(selected)
	var compact := _chart_count <= 0x1fffffff
	for i in selected:
		if (keys[i] & 0x1fffffff) != 0:
			compact = false
			break
		keys[i] |= _slots[i]
	order.resize(selected)
	if compact:
		keys.sort()
		for i in selected:
			order[i] = _traversal[keys[i] & 0x1fffffff]
	else:
		# Preserve full precision on other builds or exceptional input.
		var positions: Array[int] = []
		positions.resize(selected)
		for i in selected:
			positions[i] = i
		positions.sort_custom(func(a: int, b: int) -> bool:
			return _distances[a] < _distances[b] or (_distances[a] == _distances[b] and _slots[a] < _slots[b]))
		for i in selected:
			order[i] = _traversal[_slots[positions[i]]]
	var finished := Time.get_ticks_usec()
	return {"status":"active", "selection":selection, "order":order,
		"stats":{"patches":_chart_count, "cells":cells, "visible_patches":order.size(), "submitted_patches":order.size(),
			"patch_tests":tested, "rejected_chunks":chunks_rejected, "cull_density_usec":sort_started-began,
			"sort_usec":finished-sort_started, "budget_limited":0}}

static func _margin(curvature: float, footprint: float, density: int) -> float:
	var extent := footprint / density
	return curvature * extent * extent + 0.001

static func _classify(center: Vector3, half: Vector3, margin: float, planes: Array[Plane], normals: PackedVector3Array) -> int:
	half.y += margin
	var fully_inside := true
	for i in planes.size():
		var radius := normals[i].dot(half)
		var distance := planes[i].distance_to(center)
		if distance > radius:
			return -1
		if distance >= -radius:
			fully_inside = false
	return int(fully_inside)
