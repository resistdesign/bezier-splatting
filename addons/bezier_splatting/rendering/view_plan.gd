extends RefCounted
## Camera-independent chart visibility and budget policy. Errors and local
## hulls are supplied by the geometry specialization.

const MAX_CELLS: int = 1_048_576
const HYSTERESIS: float = 0.12

class Chart:
	var index: int
	var bounds: AABB
	var error: float # Local positional error at resolution 1.
	var world_center: Vector3
	var world_half_size: Vector3
	var cull_tolerance: float

class Chunk:
	var charts: Array[Chart] = []

class Candidate:
	var chart: Chart
	var depth: float
	var desired: int
	var resolution: int
	var camera_visible: bool
	var previous_resolution: int
	var last_plan: int = -1

var chunks: Array[Chunk] = []
var chart_count: int
var _view_id: int
var _plan_id: int
var _cached_transform: Transform3D
var _cached_min: int = 0
var _chunk_hulls: Array[AABB] = []
var _candidate_pool: Dictionary[int, Candidate] = {}

func invalidate_bounds() -> void:
	_cached_min = 0


static func classify(bounds: AABB, planes: Array[Plane]) -> int:
	var center := bounds.get_center()
	var half := bounds.size * 0.5
	var base_tolerance: float = 0.0001 + center.abs().length()*0.0000005
	var fully_inside: bool = true
	for plane: Plane in planes:
		# Godot camera frustum planes point outwards. Keep intersecting hulls.
		var radius: float = absf(plane.normal.x)*half.x + absf(plane.normal.y)*half.y + absf(plane.normal.z)*half.z
		var distance: float = plane.distance_to(center)
		var tolerance: float = base_tolerance + absf(plane.d)*0.0000005
		if distance > radius+tolerance:
			return -1
		if distance >= -radius-tolerance:
			fully_inside=false
	return 1 if fully_inside else 0


static func outside(bounds: AABB, planes: Array[Plane]) -> bool:
	return classify(bounds,planes)<0

static func _chart_outside(chart: Chart, planes: Array[Plane], axes: Array[Vector3], tolerances: PackedFloat64Array) -> bool:
	var center := chart.world_center
	var half_size := chart.world_half_size
	var tolerance := chart.cull_tolerance
	for i in planes.size():
		if planes[i].distance_to(center) > axes[i].dot(half_size) + tolerance + tolerances[i]:
			return true
	return false

static func near_depth(bounds: AABB, camera: Transform3D) -> float:
	var forward := -camera.basis.z.normalized()
	var half := bounds.size * 0.5
	var radius: float = absf(forward.x)*half.x + absf(forward.y)*half.y + absf(forward.z)*half.z
	return forward.dot(bounds.get_center()-camera.origin)-radius


static func projected_scale(camera: Camera3D, framebuffer: Vector2, depth: float) -> float:
	var pixels: float = framebuffer.y if camera.keep_aspect == Camera3D.KEEP_HEIGHT else framebuffer.x
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return pixels / camera.size
	if camera.projection == Camera3D.PROJECTION_FRUSTUM:
		return pixels * camera.near / (camera.size * maxf(depth,camera.near))
	return pixels / (2.0*tan(deg_to_rad(camera.fov)*0.5)*maxf(depth,camera.near))


func _prepare_bounds(transform: Transform3D, safe_min: int) -> void:
	if _cached_min==safe_min and _cached_transform==transform:
		return
	_cached_min=safe_min
	_cached_transform=transform
	_chunk_hulls.clear()
	for chunk: Chunk in chunks:
		var combined: AABB
		var first: bool=true
		for chart: Chart in chunk.charts:
			var expanded:=chart.bounds.grow(chart.error/(safe_min*safe_min)+0.0001)
			var world: AABB=transform*expanded
			chart.world_center = world.get_center()
			chart.world_half_size = world.size * 0.5
			chart.cull_tolerance = 0.0001 + chart.world_center.length() * 0.0000005
			combined=world if first else combined.merge(world)
			first=false
		_chunk_hulls.append(combined)


## Consume candidate records before the next plan. The planner retains and updates them in place.
func plan(camera: Camera3D, local_to_world: Transform3D, framebuffer: Vector2, minimum: int,
		maximum: int, pixel_error: float, adaptive: bool, cull: bool, shadow_casters: bool, budget: int) -> Dictionary:
	budget = clampi(budget, chart_count, MAX_CELLS)
	_plan_id += 1
	if _view_id != camera.get_instance_id():
		_plan_id += 1
		_view_id=camera.get_instance_id()
	var planes := camera.get_frustum()
	var plane_axes: Array[Vector3] = []
	var plane_tolerances := PackedFloat64Array()
	for plane in planes:
		plane_axes.append(plane.normal.abs())
		plane_tolerances.append(absf(plane.d) * 0.0000005)
	var safe_min: int=mini(minimum,maxi(1,floori(sqrt(float(budget)/maxi(chart_count,1)))))
	_prepare_bounds(local_to_world,safe_min)
	var camera_transform:=camera.get_camera_transform()
	var forward := -camera_transform.basis.z.normalized()
	var abs_forward := forward.abs()
	var orthographic: bool=camera.projection==Camera3D.PROJECTION_ORTHOGONAL
	var near: float=camera.near
	var focal: float=projected_scale(camera,framebuffer,1.0)* (1.0 if orthographic else maxf(1.0,near))
	var basis := local_to_world.basis
	## Frobenius is a conservative bound for arbitrary shear.
	var world_scale: float = sqrt(basis.x.length_squared()+basis.y.length_squared()+basis.z.length_squared())
	var candidates: Array[Candidate] = []
	var by_index: Dictionary = {}
	var near_order: Array[Vector2] = []
	var shadow_order: Array[Vector2] = []
	var minimum_shadows: Array[Candidate] = []
	var visible_chunks: int = 0
	var visible_charts: int = 0
	var chunk_tests: int = 0
	var patch_tests: int = 0
	var requested_cells := 0
	for chunk_index in chunks.size():
		var chunk:=chunks[chunk_index]
		chunk_tests+=1
		var classification: int = classify(_chunk_hulls[chunk_index],planes) if cull else 1
		var chunk_visible: bool = classification>=0
		visible_chunks+=int(chunk_visible)
		if not chunk_visible and not shadow_casters:
			continue
		for chart: Chart in chunk.charts:
			var visible: bool=chunk_visible
			if classification==0:
				patch_tests+=1
				visible=not _chart_outside(chart,planes,plane_axes,plane_tolerances)
			if not visible and not shadow_casters:
				continue
			visible_charts+=int(visible)
			if not _candidate_pool.has(chart.index):
				_candidate_pool[chart.index] = Candidate.new()
			var candidate := _candidate_pool[chart.index]
			candidate.chart = chart
			candidate.camera_visible=visible
			candidate.previous_resolution = candidate.resolution if candidate.last_plan == _plan_id-1 else 0
			candidate.last_plan = _plan_id
			if not visible and safe_min == minimum:
				# Every caster already has its full minimum reserved. No projection or ordering is needed.
				candidate.desired = minimum
				minimum_shadows.append(candidate)
				requested_cells += minimum*minimum
				continue
			var depth := forward.dot(chart.world_center - camera_transform.origin) - abs_forward.dot(chart.world_half_size)
			candidate.depth = depth
			var want: float=float(maximum)
			if adaptive:
				# v9's square-root projected Taylor error heuristic and safety multiplier.
				want=sqrt(maxf(0.0,chart.error*world_scale*focal*1.5/(pixel_error*(1.0 if orthographic else maxf(depth,near)))))
				if not orthographic and depth<=near:
					want=maximum
			var n: int=clampi(ceili(want/4.0)*4,minimum,maximum) if adaptive else maximum
			if not visible:
				n=minimum
			var old := candidate.previous_resolution if candidate.previous_resolution != 0 else n
			if adaptive and visible and old>=minimum and old<=maximum and (orthographic or depth>near):
				# Increase promptly when the error grows; decrease only after crossing a band.
				if (n>old and want<=old*(1.0+HYSTERESIS)) or (n<old and want>=maxf(0.0,old-4.0)*(1.0-HYSTERESIS)):
					n=old
			candidate.desired=n
			requested_cells += n*n
			by_index[chart.index]=candidate
			var priority:=Vector2(depth,chart.index)
			if visible:
				near_order.append(priority)
			else:
				shadow_order.append(priority)
	# Vector2 compares lexicographically in Godot. Native sort uses depth and stable index.
	var sort_start := Time.get_ticks_usec()
	near_order.sort()
	shadow_order.sort()
	var sort_usec := Time.get_ticks_usec() - sort_start
	for priority: Vector2 in near_order:
		candidates.append(by_index[int(priority.y)])
	for priority: Vector2 in shadow_order:
		candidates.append(by_index[int(priority.y)])
	candidates.append_array(minimum_shadows)
	# Reserve minimum coverage for every surviving chart, then spend from near to far.
	# If the requested minimum cannot fit, lower it uniformly instead of dropping charts.
	var effective_min: int=minimum
	if not candidates.is_empty():
		effective_min=mini(minimum,maxi(1,floori(sqrt(float(budget)/candidates.size()))))
	var remaining: int=budget-candidates.size()*effective_min*effective_min
	var cells: int=0
	var changed: int=0
	var limited: int=0
	var low: int=maximum
	var high: int=0
	for candidate: Candidate in candidates:
		var n := candidate.desired
		if requested_cells > budget and n*n > remaining+effective_min*effective_min:
			n = mini(n, floori(sqrt(float(maxi(remaining,0)+effective_min*effective_min))))
			if n < candidate.desired and adaptive:
				@warning_ignore("integer_division")
				n = n/4*4
		n=maxi(n,effective_min)
		remaining-=n*n-effective_min*effective_min
		cells+=n*n
		limited+=int(n<candidate.desired)
		changed+=int(candidate.previous_resolution != 0 and candidate.previous_resolution != n)
		low=mini(low,n)
		high=maxi(high,n)
		candidate.resolution=n
	return {"candidates":candidates,"stats":{"patches":chart_count,"visible_patches":visible_charts,
		"visible_chunks":visible_chunks,"chunk_tests":chunk_tests,"patch_tests":patch_tests,
		"culled_patches":chart_count-visible_charts,"submitted_patches":candidates.size(),
		"cells":cells,"lod_min":low if not candidates.is_empty() else 0,"lod_max":high,
		"effective_min":effective_min,"budget_limited":limited,"changed_lod":changed,
		"sort_usec":sort_usec,
		"framebuffer":[framebuffer.x,framebuffer.y]}}
