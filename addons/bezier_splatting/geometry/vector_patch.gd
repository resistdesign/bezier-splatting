extends RefCounted
## General parametric surface. All component arithmetic stays binary64.

const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")

class Sample:
	var position: PackedFloat64Array
	var du: PackedFloat64Array
	var dv: PackedFloat64Array
	var duu: PackedFloat64Array
	var duv: PackedFloat64Array
	var dvv: PackedFloat64Array
	var normal: PackedFloat64Array # Empty for a singular or ill-conditioned derivative pair.

var _channels: Array[Scalar] = []
var _orientation: float = 1.0


static func create(controls: Array, orientation: String = "uv") -> RefCounted:
	if controls.size() != 16 or not orientation in ["uv","vu"]:
		return null
	var patch := new()
	patch._orientation = 1.0 if orientation == "uv" else -1.0
	for axis in 3:
		var channel := PackedFloat64Array()
		for point: Variant in controls:
			if not (point is Array or point is PackedFloat64Array) or point.size() != 3:
				return null
			channel.append(point[axis])
		var scalar: Scalar = Scalar.create(channel)
		if scalar == null:
			return null
		patch._channels.append(scalar)
	return patch


func evaluate(u: float,v: float,horner: bool = false) -> Sample:
	var jets: Array[Scalar.Jet] = []
	for channel: Scalar in _channels:
		var jet := channel.evaluate(u,v,horner)
		if jet == null:
			return null
		jets.append(jet)
	var s := Sample.new()
	s.position = PackedFloat64Array([jets[0].value,jets[1].value,jets[2].value])
	s.du = PackedFloat64Array([jets[0].du,jets[1].du,jets[2].du])
	s.dv = PackedFloat64Array([jets[0].dv,jets[1].dv,jets[2].dv])
	s.duu = PackedFloat64Array([jets[0].duu,jets[1].duu,jets[2].duu])
	s.duv = PackedFloat64Array([jets[0].duv,jets[1].duv,jets[2].duv])
	s.dvv = PackedFloat64Array([jets[0].dvv,jets[1].dvv,jets[2].dvv])
	s.normal = oriented_normal(s.du,s.dv,_orientation)
	return s


static func _unit(a: PackedFloat64Array) -> PackedFloat64Array:
	var scale: float = maxf(absf(a[0]),maxf(absf(a[1]),absf(a[2])))
	if scale == 0.0 or not is_finite(scale):
		return PackedFloat64Array()
	var x: float = a[0]/scale
	var y: float = a[1]/scale
	var z: float = a[2]/scale
	var length: float = sqrt(x*x+y*y+z*z)
	return PackedFloat64Array([x/length,y/length,z/length])


static func oriented_normal(du: PackedFloat64Array,dv: PackedFloat64Array,orientation: float = 1.0) -> PackedFloat64Array:
	var u := _unit(du)
	var v := _unit(dv)
	if u.is_empty() or v.is_empty():
		return PackedFloat64Array()
	var cross := PackedFloat64Array([u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0]])
	var length: float = sqrt(cross[0]*cross[0]+cross[1]*cross[1]+cross[2]*cross[2])
	if length <= Scalar.NORMAL_EPSILON:
		return PackedFloat64Array()
	return PackedFloat64Array([orientation*cross[0]/length,orientation*cross[1]/length,orientation*cross[2]/length])


static func transform_vector(a: PackedFloat64Array,basis: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([
		basis[0]*a[0]+basis[1]*a[1]+basis[2]*a[2],
		basis[3]*a[0]+basis[4]*a[1]+basis[5]*a[2],
		basis[6]*a[0]+basis[7]*a[1]+basis[8]*a[2],
	])


func transformed_normal(sample: Sample,basis: PackedFloat64Array) -> PackedFloat64Array:
	# Cross of transformed tangents equals det(B) B^-T cross(Pu,Pv).
	# This preserves oriented parameter winding, including mirrored transforms.
	if basis.size() != 9 or sample.normal.is_empty():
		return PackedFloat64Array()
	return oriented_normal(transform_vector(sample.du,basis),transform_vector(sample.dv,basis),_orientation)


func bounds() -> PackedFloat64Array:
	var x := _channels[0].bounds()
	var y := _channels[1].bounds()
	var z := _channels[2].bounds()
	return PackedFloat64Array([x[0],y[0],z[0],x[1],y[1],z[1]])


func second_bounds() -> PackedFloat64Array:
	var result := PackedFloat64Array([0,0,0])
	for channel: Scalar in _channels:
		var b := channel.second_bounds()
		for i in 3:
			result[i] += b[i]*b[i]
	for i in 3:
		result[i] = sqrt(result[i])
	return result


func edge_errors(side: String,other: RefCounted,other_side: String,reversed: bool,transverse_scale: float = 1.0,other_transverse_scale: float = 1.0) -> Dictionary:
	# Transverse scale converts inward chart derivatives to comparable units.
	if not is_finite(transverse_scale) or not is_finite(other_transverse_scale) or transverse_scale <= 0.0 or other_transverse_scale <= 0.0:
		return {}
	if Scalar.edge_indices(side).is_empty() or Scalar.edge_indices(other_side).is_empty():
		return {}
	var c0: float = 0.0
	var c1: float = 0.0
	for axis in 3:
		var a := _channels[axis].edge(side)
		var b: PackedFloat64Array = other._channels[axis].edge(other_side,reversed)
		var da := _channels[axis].inward_edge(side)
		var db: PackedFloat64Array = other._channels[axis].inward_edge(other_side,reversed)
		for i in 4:
			c0 = maxf(c0,absf(a[i]-b[i]))
			c1 = maxf(c1,absf(da[i]/transverse_scale+db[i]/other_transverse_scale))
		for i in 3:
			c1 = maxf(c1,absf(3.0*((a[i+1]-a[i])-(b[i+1]-b[i]))))
	return {"c0":c0,"c1":c1}
