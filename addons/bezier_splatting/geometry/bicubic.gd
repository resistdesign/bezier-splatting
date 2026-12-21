extends RefCounted
## Scalar binary64 tensor-product patch. U is the column, V the row.
## XYZ patches reuse three scalar channels, without expanding scalar heightfields.

const NORMAL_EPSILON: float = 1e-12

class Jet:
	var value: float
	var du: float
	var dv: float
	var duu: float
	var duv: float
	var dvv: float

var _controls: PackedFloat64Array
var _power: PackedFloat64Array

static func create(controls: PackedFloat64Array) -> RefCounted:
	if controls.size() != 16:
		return null
	for value: float in controls:
		if not is_finite(value) or absf(value) > 1e6:
			return null
	var patch := new()
	patch._controls = controls.duplicate()
	patch._power = to_power(controls)
	return patch


static func weights(t: float, order: int = 0) -> PackedFloat64Array:
	var a: float = 1.0 - t
	match order:
		0: return PackedFloat64Array([a*a*a, 3.0*t*a*a, 3.0*t*t*a, t*t*t])
		1: return PackedFloat64Array([-3.0*a*a, 3.0*a*a-6.0*t*a, 6.0*t*a-3.0*t*t, 3.0*t*t])
		2: return PackedFloat64Array([6.0*a, 18.0*t-12.0, 6.0-18.0*t, 6.0*t])
	return PackedFloat64Array()


static func _power_row(a: float, b: float, c: float, d: float) -> PackedFloat64Array:
	return PackedFloat64Array([a, 3.0*(b-a), 3.0*(c-2.0*b+a), d-3.0*c+3.0*b-a])


static func to_power(controls: PackedFloat64Array) -> PackedFloat64Array:
	if controls.size() != 16:
		return PackedFloat64Array()
	var rows := PackedFloat64Array()
	for j in 4:
		rows.append_array(_power_row(controls[4*j], controls[4*j+1], controls[4*j+2], controls[4*j+3]))
	var result := PackedFloat64Array()
	result.resize(16)
	for i in 4:
		var column := _power_row(rows[i], rows[4+i], rows[8+i], rows[12+i])
		for j in 4:
			result[4*j+i] = column[j]
	return result


func controls() -> PackedFloat64Array:
	return _controls.duplicate()


func power() -> PackedFloat64Array:
	return _power.duplicate()

## For callers that already have validated chart coordinates.
func height(u: float, v: float) -> float:
	if u == 0.0 or u == 1.0 or v == 0.0 or v == 1.0:
		# Shared Bernstein edge coefficients evaluate identically from either chart.
		var wu := weights(u)
		var wv := weights(v)
		var result := 0.0
		for j in 4:
			for i in 4:
				result += _controls[j*4+i] * wu[i] * wv[j]
		return result
	return _horner(u, v, 0, 0)


func evaluate(u: float, v: float, horner: bool = false) -> Jet:
	if not is_finite(u) or not is_finite(v) or u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0:
		return null
	var result := Jet.new()
	if horner:
		result.value = _horner(u,v,0,0)
		result.du = _horner(u,v,1,0)
		result.dv = _horner(u,v,0,1)
		result.duu = _horner(u,v,2,0)
		result.duv = _horner(u,v,1,1)
		result.dvv = _horner(u,v,0,2)
	else:
		var b := weights(u)
		var c := weights(v)
		var db := weights(u,1)
		var dc := weights(v,1)
		var ddb := weights(u,2)
		var ddc := weights(v,2)
		for j in 4:
			for i in 4:
				var p: float = _controls[j*4+i]
				result.value += p*b[i]*c[j]
				result.du += p*db[i]*c[j]
				result.dv += p*b[i]*dc[j]
				result.duu += p*ddb[i]*c[j]
				result.duv += p*db[i]*dc[j]
				result.dvv += p*b[i]*ddc[j]
	return result


func _horner(u: float, v: float, du: int, dv: int) -> float:
	var value: float = 0.0
	for j in range(3,dv-1,-1):
		var row: float = 0.0
		for i in range(3,du-1,-1):
			var multiplier: int = (i if du > 0 else 1) * (i-1 if du == 2 else 1)
			row = row*u + _power[j*4+i]*multiplier
		var multiplier: int = (j if dv > 0 else 1) * (j-1 if dv == 2 else 1)
		value = value*v + row*multiplier
	return value


func bounds() -> PackedFloat64Array:
	var low: float = INF
	var high: float = -INF
	for value: float in _controls:
		low = minf(low,value)
		high = maxf(high,value)
	return PackedFloat64Array([low,high])


func second_bounds() -> PackedFloat64Array:
	# Bernstein derivative control nets bound each component over the entire chart.
	var uu: float = 0.0
	var uv: float = 0.0
	var vv: float = 0.0
	for j in 4:
		for i in 4:
			var k: int = j*4+i
			if i < 2:
				uu = maxf(uu, absf(6.0*(_controls[k+2]-2.0*_controls[k+1]+_controls[k])))
			if j < 2:
				vv = maxf(vv, absf(6.0*(_controls[k+8]-2.0*_controls[k+4]+_controls[k])))
			if i < 3 and j < 3:
				uv = maxf(uv, absf(9.0*(_controls[k+5]-_controls[k+4]-_controls[k+1]+_controls[k])))
	return PackedFloat64Array([uu,uv,vv])


static func tangent_error(second: PackedFloat64Array, delta_u: float, delta_v: float) -> float:
	return 0.5*(second[0]*delta_u*delta_u+2.0*second[1]*absf(delta_u*delta_v)+second[2]*delta_v*delta_v)


static func edge_indices(side: String) -> PackedInt32Array:
	match side:
		"u0": return PackedInt32Array([0,4,8,12])
		"u1": return PackedInt32Array([3,7,11,15])
		"v0": return PackedInt32Array([0,1,2,3])
		"v1": return PackedInt32Array([12,13,14,15])
	return PackedInt32Array()


func edge(side: String, reversed: bool = false) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	for i: int in edge_indices(side):
		result.append(_controls[i])
	if reversed:
		result.reverse()
	return result


func inward_edge(side: String, reversed: bool = false) -> PackedFloat64Array:
	var offset: int
	match side:
		"u0": offset = 1
		"u1": offset = -1
		"v0": offset = 4
		"v1": offset = -4
		_: return PackedFloat64Array()
	var result := PackedFloat64Array()
	for i: int in edge_indices(side):
		result.append(3.0*(_controls[i+offset]-_controls[i]))
	if reversed:
		result.reverse()
	return result
