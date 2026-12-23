extends RefCounted
## World Explorer v9 viewPatch / outsideFrustum / renderTerrain.
## Grid geometry is cached independently of the camera and the light-space plan.

const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const MINIMUM := 8
const RADIUS := 0.8
const MAX_SUBMITTED_CELLS := 16_777_216

class Chunk:
	var first: int
	var end: int
	var hull: AABB
	var curvature: float
	var center: Vector3
	var half: Vector3
	var min_center := Vector3.INF
	var max_center := -Vector3.INF
	var min_half := Vector3.INF

var _centers := PackedVector3Array()
var _hull_centers := PackedVector3Array()
var _hull_halves := PackedVector3Array()
var _curvatures := PackedFloat64Array()
var _radii := PackedFloat64Array()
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
	_centers.clear()
	_hull_centers.clear()
	_hull_halves.clear()
	_curvatures.clear()
	_radii.clear()
	for source: Plan.Chunk in chunks:
		var chunk := Chunk.new()
		chunk.first = _traversal.size()
		for item: Plan.Chart in source.charts:
			var hull := item.bounds
			var hull_center := hull.get_center()
			var hull_half := hull.size * 0.5
			var center := hull_center
			center.y = item.midpoint_height
			var half := hull_half
			half.y = maxf(hull.end.y - center.y, center.y - hull.position.y)
			_centers.append(center)
			_hull_centers.append(hull_center)
			_hull_halves.append(hull_half)
			_radii.append(half.length())
			_curvatures.append(item.curvature)
			chunk.hull = hull if _traversal.size() == chunk.first else chunk.hull.merge(hull)
			chunk.curvature = maxf(chunk.curvature, item.curvature)
			chunk.min_center = chunk.min_center.min(hull_center)
			chunk.max_center = chunk.max_center.max(hull_center)
			chunk.min_half = chunk.min_half.min(hull_half)
			_traversal.append(item.index)
		chunk.end = _traversal.size()
		chunk.center = chunk.hull.get_center()
		chunk.half = chunk.hull.size * 0.5
		_chunks.append(chunk)

## The frozen camera is perspective. Transform planes to source units and
## require a similarity transform so radial distance retains its meaning.
func plan(camera: Camera3D, transform: Transform3D, framebuffer: Vector2, maximum: int,
		pixel_error: float, adaptive: bool, cull: bool, mirror_plane: Vector4,
		mirror_source: Camera3D = null) -> Dictionary:
	var inputs := capture(camera, transform, framebuffer, maximum, pixel_error, adaptive, cull, mirror_plane, mirror_source)
	if inputs.has("status"):
		return inputs
	return evaluate(inputs)

## Capture the native camera on the scene thread. Evaluation reads only these
## numeric inputs and this planner's own retained geometry and scratch arrays.
func capture(camera: Camera3D, transform: Transform3D, framebuffer: Vector2, maximum: int,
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
	return {"eye":eye, "weight":weight, "footprint":footprint, "minimum_near":1.0 / scale,
		"planes":planes, "maximum":maximum, "adaptive":adaptive, "cull":cull}

func evaluate(inputs: Dictionary) -> Dictionary:
	var eye: Vector3 = inputs.eye
	var weight: float = inputs.weight
	var footprint: float = inputs.footprint
	var maximum: int = inputs.maximum
	var adaptive: bool = inputs.adaptive
	var cull: bool = inputs.cull
	var planes: Array[Plane] = inputs.planes
	var selection := PackedInt32Array()
	selection.resize(_chart_count)
	var order: Array[int] = []
	var normals := PackedVector3Array()
	for plane: Plane in planes:
		normals.append(plane.normal.abs())
	var selected := 0
	var minimum_near: float = inputs.minimum_near
	var tested := 0
	var chunks_rejected := 0
	var redundant_planes := 0
	var cells := 0
	var began := Time.get_ticks_usec()
	var relevant_planes: Array[Plane] = []
	var relevant_normals := PackedVector3Array()
	for chunk: Chunk in _chunks:
		var classification := 0
		var test_planes := false
		if cull:
			var margin := _margin(chunk.curvature, footprint, MINIMUM)
			classification = _classify(chunk.center, chunk.half, margin, planes, normals)
			if classification < 0:
				chunks_rejected += 1
				continue
			if classification == 0:
				# Use extrema of the actual stored chart operands. With finite
				# nonnegative half sizes, dot and subtraction are monotone in
				# each sign-adjusted component, including native rounding.
				# The maximum distance and minimum radius bound every original
				# comparison. The omitted nonnegative margin only raises radius.
				relevant_planes.clear()
				relevant_normals.clear()
				for i in planes.size():
					var plane := planes[i]
					var extreme := Vector3(
						chunk.max_center.x if plane.normal.x >= 0.0 else chunk.min_center.x,
						chunk.max_center.y if plane.normal.y >= 0.0 else chunk.min_center.y,
						chunk.max_center.z if plane.normal.z >= 0.0 else chunk.min_center.z)
					if not plane.distance_to(extreme) <= normals[i].dot(chunk.min_half):
						relevant_planes.append(plane)
						relevant_normals.append(normals[i])
				redundant_planes += (planes.size() - relevant_planes.size()) * (chunk.end - chunk.first)
				tested += chunk.end - chunk.first
				test_planes = not relevant_planes.is_empty()
		for rank in range(chunk.first, chunk.end):
			var d2 := eye.distance_squared_to(_centers[rank])
			var density := maximum
			var curvature := _curvatures[rank]
			if adaptive:
				var near := maxf(minimum_near, sqrt(d2) - _radii[rank])
				density = clampi(ceili(sqrt(curvature * weight / near) / 4.0) * 4, MINIMUM, maximum)
			if test_planes:
				var half := _hull_halves[rank]
				half.y += _margin(curvature, footprint, density)
				if _outside(_hull_centers[rank], half, relevant_planes, relevant_normals):
					continue
			selection[_traversal[rank]] = density
			_distances[selected] = d2
			_slots[selected] = rank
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
			"patch_tests":tested, "rejected_chunks":chunks_rejected, "redundant_plane_candidates":redundant_planes,
			"cull_density_usec":sort_started-began,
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

static func _outside(center: Vector3, half: Vector3, planes: Array[Plane], normals: PackedVector3Array) -> bool:
	for i in planes.size():
		if planes[i].distance_to(center) > normals[i].dot(half):
			return true
	return false
