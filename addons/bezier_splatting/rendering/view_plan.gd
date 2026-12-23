extends RefCounted
## Camera-independent chart visibility and budget policy. Errors and local
## hulls are supplied by the geometry specialization.

const MAX_CELLS: int = 1_048_576
const HYSTERESIS: float = 0.12

class Chart:
	var index: int
	var bounds: AABB
	var error: float # Local positional error at resolution 1.
	var midpoint_height: float
	var curvature: float
	var world_center: Vector3
	var world_half_size: Vector3
	var cull_tolerance: float
	var candidate_slot: int

class Chunk:
	var charts: Array[Chart] = []
	var eligible: Array[Chart] = []
	var cached_forward: Vector3
	var cached_camera_depth: float
	var closer_slack: float
	var farther_slack: float
	var cached_cells: int
	var cached_min: int
	var cached_max: int
	var cached_min_depth: float
	var had_visible: bool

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
## Optional world-space clip plane for the reflection shader. Positive side survives.
var reflection_plane: Vector4
var _view_id: int
var _plan_id: int
var _cached_transform: Transform3D
var _cached_min: int = 0
var _cached_plane: Vector4
var _clipped_indices: PackedInt32Array
var _chunk_hulls: Array[AABB] = []
var _candidate_pool: Array[Candidate] = []
var _previous_selection: PackedInt32Array
var _previous_shadow_min: int
var _reuse_settings: Array
var _previous_fit: bool
var _previous_stats: Dictionary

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


static func stretch_bound(basis: Basis) -> float:
	# The maximum absolute row sum of BᵀB bounds its largest eigenvalue.
	# This preserves the Taylor error target under shear and uses the actual
	# maximum axis scale for orthogonal bases, as in the unit-scale reference.
	var xy := absf(basis.x.dot(basis.y))
	var xz := absf(basis.x.dot(basis.z))
	var yz := absf(basis.y.dot(basis.z))
	return sqrt(maxf(basis.x.length_squared()+xy+xz,
		maxf(basis.y.length_squared()+xy+yz,basis.z.length_squared()+xz+yz)))


func _prepare_bounds(transform: Transform3D, safe_min: int) -> void:
	if _cached_min==safe_min and _cached_transform==transform and _cached_plane==reflection_plane:
		return
	_cached_min=safe_min
	_cached_transform=transform
	_cached_plane=reflection_plane
	_clipped_indices.clear()
	var clip_normal := Vector3(reflection_plane.x, reflection_plane.y, reflection_plane.z)
	var clip_axis := clip_normal.abs()
	var clip_tolerance := absf(reflection_plane.w) * 0.0000005
	var clip_scale := clip_normal.length()
	_chunk_hulls.clear()
	var slot := 0
	for chunk: Chunk in chunks:
		chunk.cached_cells = 0
		chunk.eligible.clear()
		var combined: AABB
		var first: bool=true
		for chart: Chart in chunk.charts:
			chart.candidate_slot = slot
			if slot == _candidate_pool.size():
				_candidate_pool.append(Candidate.new())
			var candidate := _candidate_pool[slot]
			if candidate.chart != chart:
				candidate.chart = chart
				candidate.last_plan = -1
			slot += 1
			var expanded:=chart.bounds.grow(chart.error/(safe_min*safe_min)+0.0001)
			var world: AABB=transform*expanded
			chart.world_center = world.get_center()
			chart.world_half_size = world.size * 0.5
			chart.cull_tolerance = 0.0001 + chart.world_center.length() * 0.0000005
			# The expanded hull also covers the carriers at the budget's lowest density.
			# Clipped fragments are discarded by the same material in color and shadow.
			if reflection_plane != Vector4.ZERO and clip_normal.dot(chart.world_center) + reflection_plane.w \
					+ clip_axis.dot(chart.world_half_size) < -(clip_tolerance + chart.cull_tolerance * clip_scale):
				_clipped_indices.append(chart.index)
				continue
			chunk.eligible.append(chart)
			combined=world if first else combined.merge(world)
			first=false
		_chunk_hulls.append(combined)


## Consume candidate records before the next plan. The planner retains and updates them in place.
func plan(camera: Camera3D, local_to_world: Transform3D, framebuffer: Vector2, minimum: int,
		maximum: int, pixel_error: float, adaptive: bool, cull: bool, shadow_casters: bool, budget: int,
		dense_terrain: bool = false) -> Dictionary:
	budget = clampi(budget, chart_count, MAX_CELLS)
	_plan_id += 1
	if _view_id != camera.get_instance_id():
		_plan_id += 1
		_view_id=camera.get_instance_id()
		_previous_selection = PackedInt32Array()
	var planes := camera.get_frustum()
	var plane_axes: Array[Vector3] = []
	var plane_tolerances := PackedFloat64Array()
	for plane in planes:
		plane_axes.append(plane.normal.abs())
		plane_tolerances.append(absf(plane.d) * 0.0000005)
	var safe_min: int=mini(minimum,maxi(1,floori(sqrt(float(budget)/maxi(chart_count,1)))))
	_prepare_bounds(local_to_world,safe_min)
	var implicit_shadows := dense_terrain and shadow_casters and safe_min == minimum
	var has_previous_selection := dense_terrain and _previous_selection.size() == chart_count
	var camera_transform:=camera.get_camera_transform()
	var forward := -camera_transform.basis.z.normalized()
	var abs_forward := forward.abs()
	var orthographic: bool=camera.projection==Camera3D.PROJECTION_ORTHOGONAL
	var near: float=camera.near
	var focal: float=projected_scale(camera,framebuffer,1.0)* (1.0 if orthographic else maxf(1.0,near))
	var world_scale := stretch_bound(local_to_world.basis)
	var projection_factor := world_scale*focal*1.5/pixel_error
	var camera_depth := forward.dot(camera_transform.origin)
	var reuse_settings := [_view_id, minimum, maximum, projection_factor]
	var allow_reuse := dense_terrain and adaptive and not orthographic and (not has_previous_selection or _previous_fit)
	if not allow_reuse or reuse_settings != _reuse_settings:
		for chunk in chunks:
			chunk.cached_cells = 0
	_reuse_settings = reuse_settings if allow_reuse else []
	var candidates: Array[Candidate] = []
	var visible_candidates: Array[Candidate] = []
	var shadow_candidates: Array[Candidate] = []
	var reused_chunks: Array[Chunk] = []
	var evaluated_chunks: Array[Chunk] = []
	var reset_chunks: Array[Chunk] = []
	var reused_charts := 0
	var reused_cells := 0
	var reused_min := maximum
	var reused_max := 0
	var visible_chunks: int = 0
	var visible_charts: int = 0
	var chunk_tests: int = 0
	var patch_tests: int = 0
	var requested_cells := 0
	for chunk_index in chunks.size():
		var chunk:=chunks[chunk_index]
		if chunk.eligible.is_empty():
			continue
		chunk_tests+=1
		var classification: int = classify(_chunk_hulls[chunk_index],planes) if cull else 1
		var chunk_visible: bool = classification>=0
		visible_chunks+=int(chunk_visible)
		if not chunk_visible and (not shadow_casters or implicit_shadows):
			if chunk.had_visible:
				reset_chunks.append(chunk)
			chunk.had_visible = false
			chunk.cached_cells = 0
			continue
		chunk.had_visible = chunk_visible
		var can_cache := allow_reuse and classification == 1
		if can_cache and _can_reuse(chunk, _chunk_hulls[chunk_index], forward, camera_depth, near):
			reused_chunks.append(chunk)
			visible_charts += chunk.eligible.size()
			reused_charts += chunk.eligible.size()
			reused_cells += chunk.cached_cells
			reused_min = mini(reused_min, chunk.cached_min)
			reused_max = maxi(reused_max, chunk.cached_max)
			continue
		reset_chunks.append(chunk)
		chunk.cached_cells = 0
		if can_cache:
			chunk.cached_forward = forward
			chunk.cached_camera_depth = camera_depth
			chunk.closer_slack = INF
			chunk.farther_slack = INF
			chunk.cached_min = maximum
			chunk.cached_max = minimum
			chunk.cached_min_depth = INF
			evaluated_chunks.append(chunk)
		for chart: Chart in chunk.eligible:
			var visible: bool=chunk_visible
			if classification==0:
				patch_tests+=1
				visible=not _chart_outside(chart,planes,plane_axes,plane_tolerances)
			if not visible and (not shadow_casters or implicit_shadows):
				continue
			visible_charts+=int(visible)
			var candidate := _candidate_pool[chart.candidate_slot]
			candidate.camera_visible=visible
			candidate.previous_resolution = candidate.resolution if candidate.last_plan == _plan_id-1 else 0
			if has_previous_selection:
				candidate.previous_resolution = absi(_previous_selection[chart.index])
			candidate.last_plan = _plan_id
			if not visible and safe_min == minimum:
				# Every caster already has its full minimum reserved. No projection or ordering is needed.
				candidate.desired = minimum
				shadow_candidates.append(candidate)
				requested_cells += minimum*minimum
				continue
			var depth := forward.dot(chart.world_center - camera_transform.origin) - abs_forward.dot(chart.world_half_size)
			candidate.depth = depth
			var want: float=float(maximum)
			if adaptive:
				# v9's square-root projected Taylor error heuristic and safety multiplier.
				want=sqrt(maxf(0.0,chart.error*projection_factor/(1.0 if orthographic else maxf(depth,near))))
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
			if can_cache:
				chunk.cached_cells += n*n
				chunk.cached_min = mini(chunk.cached_min, n)
				chunk.cached_max = maxi(chunk.cached_max, n)
				# These are intervals in which the existing hysteresis conditions retain n.
				var numerator := chart.error * projection_factor
				var upper := n * (1.0 + HYSTERESIS)
				var lower := maxf(0.0, n - 4.0) * (1.0 - HYSTERESIS)
				if n < maximum:
					chunk.closer_slack = minf(chunk.closer_slack, depth - numerator/(upper*upper))
					chunk.cached_min_depth = minf(chunk.cached_min_depth, depth)
				if n > minimum and lower > 0.0:
					chunk.farther_slack = minf(chunk.farther_slack, numerator/(lower*lower) - depth)
			if visible:
				visible_candidates.append(candidate)
			else:
				shadow_candidates.append(candidate)
	var implicit_count := chart_count - _clipped_indices.size() - visible_charts if implicit_shadows else 0
	requested_cells += implicit_count * minimum * minimum + reused_cells
	var prior_shadow_policy_matches := _previous_shadow_min == (minimum if implicit_shadows else 0)
	if not reused_chunks.is_empty() and visible_candidates.is_empty() and shadow_candidates.is_empty() \
			and visible_charts == _previous_stats.visible_patches and requested_cells <= budget and prior_shadow_policy_matches:
		# Every surviving chart kept its previous allocation. Reuse the entire packed selection.
		var stats := _previous_stats.duplicate()
		stats.merge({"visible_chunks":visible_chunks,"chunk_tests":chunk_tests,"patch_tests":patch_tests,
			"changed_lod":0,"sort_usec":0,"reused_chunks":reused_chunks.size(),
			"framebuffer":[framebuffer.x,framebuffer.y]},true)
		return {"selection":_previous_selection,"stats":stats}
	var retain_selection := not reused_chunks.is_empty() and requested_cells <= budget \
		and prior_shadow_policy_matches and (implicit_shadows or not shadow_casters)
	if not retain_selection:
		for chunk in reused_chunks:
			for chart in chunk.eligible:
				var candidate := _candidate_pool[chart.candidate_slot]
				candidate.previous_resolution = candidate.resolution
				candidate.last_plan = _plan_id
				if requested_cells > budget:
					candidate.depth = forward.dot(chart.world_center - camera_transform.origin) - abs_forward.dot(chart.world_half_size)
				visible_candidates.append(candidate)
		reused_charts = 0
		reused_cells = 0
		reused_min = maximum
		reused_max = 0
	if requested_cells > budget:
		for chunk in reused_chunks:
			chunk.cached_cells = 0
		for chunk in evaluated_chunks:
			chunk.cached_cells = 0
	var sort_start := Time.get_ticks_usec()
	# Grouped submission already orders instances by chart within each spatial batch.
	# Depth priority changes the selected densities only when the budget is binding.
	if not dense_terrain or requested_cells > budget:
		visible_candidates = _near_order(visible_candidates)
	if safe_min < minimum:
		shadow_candidates = _near_order(shadow_candidates)
	var sort_usec := Time.get_ticks_usec() - sort_start
	candidates = visible_candidates
	candidates.append_array(shadow_candidates)
	var submitted_count := candidates.size() + implicit_count + reused_charts
	# Reserve minimum coverage for every surviving chart, then spend from near to far.
	# If the requested minimum cannot fit, lower it uniformly instead of dropping charts.
	var effective_min: int=minimum
	if submitted_count > 0:
		effective_min=mini(minimum,maxi(1,floori(sqrt(float(budget)/submitted_count))))
	var minimum_cells := effective_min * effective_min
	# Plenty of far charts consume only their reserved minimum once the
	# near-first budget is spent. Reuse the same cap until a chart consumes extras.
	var available_cells := budget - (submitted_count - 1) * minimum_cells
	var density_cap := floori(sqrt(float(maxi(available_cells, minimum_cells))))
	var budget_binds := requested_cells > budget
	var cells: int=implicit_count*minimum*minimum + reused_cells
	var changed: int=0
	var limited: int=0
	var low: int=minimum if implicit_count > 0 else reused_min
	var high: int=maxi(minimum,reused_max) if implicit_count > 0 else reused_max
	var selection := PackedInt32Array()
	if retain_selection:
		selection = _previous_selection.duplicate()
		var default_selection := -minimum if implicit_shadows else 0
		for chunk in reset_chunks:
			for chart in chunk.eligible:
				selection[chart.index] = default_selection
	elif dense_terrain:
		selection.resize(chart_count)
		if implicit_count > 0:
			selection.fill(-minimum)
			for index in _clipped_indices:
				selection[index] = 0
	for candidate: Candidate in candidates:
		var n := candidate.desired
		if budget_binds and n > density_cap:
			n = density_cap
			if adaptive:
				@warning_ignore("integer_division")
				n = n/4*4
		n=maxi(n,effective_min)
		var allocated := n * n
		if budget_binds and allocated > minimum_cells:
			available_cells -= allocated - minimum_cells
			if available_cells < density_cap * density_cap:
				density_cap = floori(sqrt(float(maxi(available_cells, minimum_cells))))
		cells+=allocated
		limited+=int(n<candidate.desired)
		changed+=int(candidate.previous_resolution != 0 and candidate.previous_resolution != n)
		low=mini(low,n)
		high=maxi(high,n)
		candidate.resolution=n
		if dense_terrain:
			selection[candidate.chart.index] = n if candidate.camera_visible else -n
	if has_previous_selection and implicit_count > 0:
		if _previous_shadow_min == minimum:
			for chunk in reset_chunks:
				for chart in chunk.eligible:
					var index := chart.index
					var previous := _previous_selection[index]
					changed += int(selection[index] < 0 and previous > 0 and previous != minimum)
		else:
			for index in selection.size():
				var previous := absi(_previous_selection[index])
				changed += int(selection[index] < 0 and previous > 0 and previous != minimum)
	_previous_selection = selection
	_previous_shadow_min = minimum if implicit_shadows else 0
	_previous_fit = requested_cells <= budget
	var stats := {"patches":chart_count,"visible_patches":visible_charts,
		"visible_chunks":visible_chunks,"chunk_tests":chunk_tests,"patch_tests":patch_tests,
		"culled_patches":chart_count-visible_charts,"clip_culled_patches":_clipped_indices.size(),"submitted_patches":submitted_count,
		"cells":cells,"lod_min":low if submitted_count > 0 else 0,"lod_max":high,
		"effective_min":effective_min,"budget_limited":limited,"changed_lod":changed,
		"sort_usec":sort_usec,"reused_chunks":reused_chunks.size(),
		"framebuffer":[framebuffer.x,framebuffer.y]}
	_previous_stats = stats.duplicate() if dense_terrain else {}
	return {"candidates":candidates,"selection":selection,"stats":stats}

func _can_reuse(chunk: Chunk, hull: AABB, forward: Vector3, camera_depth: float, near: float) -> bool:
	if chunk.cached_cells == 0:
		return false
	var turn := forward - chunk.cached_forward
	var spread := hull.size * 0.5
	var shift := turn.dot(hull.get_center()) - (camera_depth - chunk.cached_camera_depth)
	# Bound both the center projection and the near-side extent for every chart in the chunk.
	var radius := (turn.abs() + (forward.abs() - chunk.cached_forward.abs()).abs()).dot(spread) + 0.001
	return shift - radius > maxf(-chunk.closer_slack, near - chunk.cached_min_depth) \
		and shift + radius < chunk.farther_slack

func _near_order(candidates: Array[Candidate]) -> Array[Candidate]:
	# The slot tie-break is the stable authored chart index, independent of chunk order.
	var priorities := PackedVector3Array()
	for candidate in candidates:
		priorities.append(Vector3(candidate.depth,candidate.chart.index,candidate.chart.candidate_slot))
	priorities.sort()
	var ordered: Array[Candidate] = []
	for priority in priorities:
		ordered.append(_candidate_pool[int(priority.z)])
	return ordered
