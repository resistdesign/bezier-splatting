extends RefCounted
## Segment queries against scalar charts. Each clipped chart interval reduces
## to one degree-six Bernstein polynomial, including oblique and tangent rays.

const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const BINOMIAL_3: Array[int] = [1, 3, 3, 1]
const BINOMIAL_6: Array[int] = [1, 6, 15, 20, 15, 6, 1]
const PARAMETER_EPSILON: float = 1e-12

class Hit:
	var patch_id: String
	var uv: Vector2
	var position: Vector3
	var normal: Vector3
	var fraction: float
	var height_residual: float


static func transform_supported(transform: Transform3D) -> bool:
	if not transform.is_finite():
		return false
	var basis := transform.basis
	var lengths := basis.x.length() * basis.y.length() * basis.z.length()
	var determinant := basis.determinant()
	return (is_finite(lengths) and is_finite(determinant) and lengths > 0.0
		and absf(determinant) > lengths * 1e-6)


static func point(grid: Grid, transform: Transform3D, x: float, z: float) -> Hit:
	if grid == null or not transform_supported(transform):
		return null
	var sample := grid.query(x, z)
	if sample == null:
		return null
	return _sample_hit(grid, transform, sample, x, z)


static func _sample_hit(grid: Grid, transform: Transform3D, sample: Grid.Sample, x: float, z: float) -> Hit:
	var hit := Hit.new()
	hit.patch_id = grid.patch_id(sample.index)
	hit.uv = Vector2(sample.u, sample.v)
	hit.position = transform * Vector3(x, sample.height, z)
	hit.normal = (transform.basis.inverse().transposed()
		* Vector3(sample.normal[0], sample.normal[1], sample.normal[2])).normalized()
	return hit


static func segment(grid: Grid, transform: Transform3D, start: Vector3, end: Vector3) -> Hit:
	if grid == null or not transform_supported(transform) or not start.is_finite() or not end.is_finite():
		return null
	var inverse := transform.affine_inverse()
	var a := inverse * start
	var b := inverse * end
	if not a.is_finite() or not b.is_finite():
		return null
	var bounds := grid.bounds()
	var dimensions := grid.dimensions()
	var step := grid.patch_size()
	var dx := float(b.x) - a.x
	var dy := float(b.y) - a.y
	var dz := float(b.z) - a.z
	if dx == 0.0 and dz == 0.0:
		var sample := grid.query(a.x, a.z)
		if sample == null or sample.height < minf(a.y, b.y) or sample.height > maxf(a.y, b.y):
			return null
		var hit := _sample_hit(grid, transform, sample, a.x, a.z)
		hit.fraction = (sample.height - a.y) / dy if dy != 0.0 else 0.0
		return hit
	var x_span := _slab(a.x, dx, bounds[0], bounds[3])
	var z_span := _slab(a.z, dz, bounds[2], bounds[5])
	var lo := maxf(0.0, maxf(x_span[0], z_span[0]))
	var hi := minf(1.0, minf(x_span[1], z_span[1]))
	if lo > hi:
		return null
	var cuts := PackedFloat64Array([lo, hi])
	_add_cuts(cuts, a.x, dx, bounds[0], step, dimensions.x, lo, hi)
	_add_cuts(cuts, a.z, dz, bounds[2], step, dimensions.y, lo, hi)
	cuts.sort()
	for i in cuts.size() - 1:
		var from := cuts[i]
		var to := cuts[i + 1]
		if to - from <= PARAMETER_EPSILON and cuts.size() > 2:
			continue
		var middle := (from + to) * 0.5
		var x := clampi(floori((a.x + dx * middle - bounds[0]) / step), 0, dimensions.x - 1)
		var z := clampi(floori((a.z + dz * middle - bounds[2]) / step), 0, dimensions.y - 1)
		var index := z * dimensions.x + x
		var patch := grid.patch_at(index)
		var x0 := bounds[0] + x * step
		var z0 := bounds[2] + z * step
		var u0 := clampf((a.x + dx * from - x0) / step, 0, 1)
		var u1 := clampf((a.x + dx * to - x0) / step, 0, 1)
		var v0 := clampf((a.z + dz * from - z0) / step, 0, 1)
		var v1 := clampf((a.z + dz * to - z0) / step, 0, 1)
		var y0 := a.y + dy * from
		var y1 := a.y + dy * to
		var height_range := patch.bounds()
		if minf(y0, y1) > height_range[1] + 1e-8 or maxf(y0, y1) < height_range[0] - 1e-8:
			continue
		var coefficients := _line_coefficients(patch.controls(), u0, u1, v0, v1, y0, y1)
		var roots := _roots(coefficients, 1e-8)
		if roots.is_empty():
			continue
		var t := roots[0]
		var fraction := lerpf(from, to, t)
		var u := lerpf(u0, u1, t)
		var v := lerpf(v0, v1, t)
		var jet := patch.evaluate(u, v)
		var local_x := x0 + u * step
		var local_z := z0 + v * step
		if u==1.0 or v==1.0:
			# Match point ownership on a continuous join. Preserve the actual
			# intersected side if the two authored heights disagree.
			var seam := grid.query(local_x, local_z)
			if seam != null and absf(seam.height - jet.value) <= 1e-8:
				var seam_hit := _sample_hit(grid, transform, seam, local_x, local_z)
				seam_hit.fraction = fraction
				seam_hit.height_residual = absf(a.y + dy * fraction - seam.height)
				return seam_hit
		var hit := Hit.new()
		hit.patch_id = grid.patch_id(index)
		hit.uv = Vector2(u, v)
		hit.position = transform * Vector3(local_x, jet.value, local_z)
		hit.normal = (transform.basis.inverse().transposed()
			* Vector3(-jet.du / step, 1, -jet.dv / step)).normalized()
		hit.fraction = fraction
		hit.height_residual = absf(a.y + dy * fraction - jet.value)
		return hit
	return null


static func _slab(origin: float, delta: float, low: float, high: float) -> PackedFloat64Array:
	if delta == 0.0:
		return PackedFloat64Array([0.0, 1.0]) if origin >= low and origin <= high else PackedFloat64Array([1.0, 0.0])
	var first := (low - origin) / delta
	var second := (high - origin) / delta
	return PackedFloat64Array([minf(first, second), maxf(first, second)])


static func _add_cuts(cuts: PackedFloat64Array, origin: float, delta: float,
		grid_origin: float, step: float, count: int, lo: float, hi: float) -> void:
	if delta == 0.0:
		return
	for i in range(1, count):
		var t := (grid_origin + i * step - origin) / delta
		if t > lo and t < hi:
			cuts.append(t)


static func _restrict(values: PackedFloat64Array, a: float, b: float) -> PackedFloat64Array:
	var wa := Scalar.weights(a)
	var wb := Scalar.weights(b)
	var da := Scalar.weights(a, 1)
	var db := Scalar.weights(b, 1)
	var ka := 0.0
	var kb := 0.0
	var fa := 0.0
	var fb := 0.0
	for i in 4:
		fa += values[i] * wa[i]
		fb += values[i] * wb[i]
		ka += values[i] * da[i]
		kb += values[i] * db[i]
	return PackedFloat64Array([fa, fa + (b-a)*ka/3.0, fb - (b-a)*kb/3.0, fb])


static func _line_coefficients(values: PackedFloat64Array, u0: float, u1: float,
		v0: float, v1: float, y0: float, y1: float) -> PackedFloat64Array:
	var rows: Array[PackedFloat64Array] = []
	for j in 4:
		rows.append(_restrict(values.slice(j*4, j*4+4), u0, u1))
	var diagonal := PackedFloat64Array()
	diagonal.resize(7)
	for i in 4:
		var column := _restrict(PackedFloat64Array([rows[0][i],rows[1][i],rows[2][i],rows[3][i]]), v0, v1)
		for j in 4:
			diagonal[i+j] += column[j] * BINOMIAL_3[i] * BINOMIAL_3[j] / BINOMIAL_6[i+j]
	for i in 7:
		diagonal[i] -= lerpf(y0, y1, i/6.0)
	return diagonal


static func _value(values: PackedFloat64Array, t: float) -> float:
	var work := values.duplicate()
	for size in range(values.size() - 1, 0, -1):
		for j in size:
			work[j] = lerpf(work[j], work[j + 1], t)
	return work[0]


static func _roots(values: PackedFloat64Array, tolerance: float) -> PackedFloat64Array:
	# The derivative's roots partition this polynomial into monotone intervals.
	# Testing each critical point also detects contacts without a sign change.
	var lo := INF
	var hi := -INF
	for value in values:
		lo = minf(lo, value)
		hi = maxf(hi, value)
	if lo > tolerance or hi < -tolerance:
		return PackedFloat64Array()
	if maxf(absf(lo), absf(hi)) <= tolerance:
		return PackedFloat64Array([0.0])
	var degree := values.size() - 1
	if degree == 0:
		return PackedFloat64Array()
	var derivative := PackedFloat64Array()
	derivative.resize(degree)
	for i in degree:
		derivative[i] = degree * (values[i+1] - values[i])
	var cuts := PackedFloat64Array([0.0])
	for root in _roots(derivative, tolerance * 0.1):
		if root > PARAMETER_EPSILON and root < 1.0 - PARAMETER_EPSILON:
			cuts.append(root)
	cuts.append(1.0)
	var roots := PackedFloat64Array()
	var left_value := values[0]
	if absf(left_value) <= tolerance:
		roots.append(0.0)
	for i in range(1, cuts.size()):
		var right_value := _value(values, cuts[i])
		if absf(right_value) <= tolerance:
			roots.append(cuts[i])
		elif absf(left_value) > tolerance and signf(left_value) != signf(right_value):
			var left := cuts[i-1]
			var right := cuts[i]
			for iteration in 44:
				var middle := (left + right) * 0.5
				if signf(_value(values, middle)) == signf(left_value):
					left = middle
				else:
					right = middle
			roots.append((left + right) * 0.5)
		left_value = right_value
	return roots
