extends RefCounted
## Exact v9 landscape formulas. Keep this implementation stable for version "1".

const MASK: int = 0xffffffff
const SALT: int = 0x9e3779b1

var preset: String
var seed: int
var relief: float
var scale: float
var detail: float
var macro: float
var phase: float
var frequency: float
var islands: Array[PackedFloat64Array] = []
var island_cells: Dictionary = {}


func _init(options: Dictionary) -> void:
	preset = options.preset
	seed = int(options.seed)
	relief = options.relief
	scale = options.scale
	detail = options.detail
	macro = options.size / 24.0
	phase = _hash(0, 0, seed) * PI * 2.0
	frequency = 1.0 / (5.4 * scale)
	if preset == "islands" and macro == 1.0:
		for i in 7:
			islands.append(PackedFloat64Array([
				(_hash(i, 1, seed) - 0.5) * 20.0, (_hash(i, 2, seed) - 0.5) * 20.0,
				(9.0 + _hash(i, 3, seed) * 15.0) * scale * scale,
				(9.0 + _hash(i, 4, seed) * 15.0) * scale * scale,
				3.0 + 2.9 * _hash(i, 5, seed),
			]))


static func _mul32(a: int, b: int) -> int:
	# Only the low 32 bits matter. Split one factor to avoid signed overflow.
	return (((a & 0xffff) * b) + (((a >> 16) * b & 0xffff) << 16)) & MASK


static func _hash(x: int, z: int, key: int) -> float:
	var bits: int = _mul32(x & MASK, SALT) ^ _mul32(z & MASK, 0x85ebca77) ^ key
	bits = _mul32(bits ^ (bits >> 16), 0x7feb352d)
	bits = _mul32(bits ^ (bits >> 15), 0x846ca68b)
	return float(bits ^ (bits >> 16)) / MASK


static func _smooth(a: float, b: float, x: float) -> float:
	var t: float = clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _noise(x: float, z: float, salt: int) -> float:
	var key: int = (seed + salt * SALT) & MASK
	var ix: int = floori(x)
	var iz: int = floori(z)
	var fx: float = _smooth(0.0, 1.0, x - ix)
	var fz: float = _smooth(0.0, 1.0, z - iz)
	var a: float = _hash(ix, iz, key)
	var b: float = _hash(ix + 1, iz, key)
	var c: float = _hash(ix, iz + 1, key)
	var d: float = _hash(ix + 1, iz + 1, key)
	return 2.0 * ((a + (b - a) * fx) * (1.0 - fz) + (c + (d - c) * fx) * fz) - 1.0


static func _gauss(x: float, z: float, cx: float, cz: float, sx: float, sz: float) -> float:
	var dx: float = x - cx
	var dz: float = z - cz
	return exp(-(dx * dx / sx + dz * dz / sz))


static func _original(x: float, z: float) -> float:
	return (-1.3 + 5.5 * _gauss(x, z, -8, -6, 20, 22) + 6.4 * _gauss(x, z, 7, -8, 20, 35)
		+ 4.2 * _gauss(x, z, -9, 7, 25, 17) + 4.9 * _gauss(x, z, 8, 7, 19, 32)
		+ 2.6 * _gauss(x, z, 0, -12, 33, 12) + 0.48 * sin(x * 0.58 + z * 0.23) * cos(z * 0.6)
		- 0.35 * _gauss(x, z, 0, 0, 28, 28))


func _island_at(ix: int, iz: int) -> PackedFloat64Array:
	var cell := Vector2i(ix, iz)
	if not island_cells.has(cell):
		var values := PackedFloat64Array()
		for salt in range(1, 6):
			values.append(_hash(ix, iz, (seed + salt * SALT) & MASK))
		island_cells[cell] = PackedFloat64Array([
			(ix + 0.15 + 0.7 * values[0]) * 13.0, (iz + 0.15 + 0.7 * values[1]) * 13.0,
			(9.0 + 19.0 * values[2]) * scale * scale, (9.0 + 19.0 * values[3]) * scale * scale,
			3.0 + 3.0 * values[4],
		])
	return island_cells[cell]


func _island_peak(x: float, z: float) -> float:
	var peak: float = 0.0
	if macro == 1.0:
		for cell: PackedFloat64Array in islands:
			peak = maxf(peak, cell[4] * _gauss(x, z, cell[0], cell[1], cell[2], cell[3]))
	else:
		var ix: int = floori(x / 13.0)
		var iz: int = floori(z / 13.0)
		for j in range(-1, 2):
			for i in range(-1, 2):
				var cell := _island_at(ix + i, iz + j)
				peak = maxf(peak, cell[4] * _gauss(x, z, cell[0], cell[1], cell[2], cell[3]))
	return peak


func height(x: float, z: float) -> float:
	if preset == "original":
		return _original(x / macro, z / macro)
	var f: float = frequency
	var broad: float = _noise(x * f, z * f, 1)
	var medium: float = _noise(x * f * 2.0, z * f * 2.0, 2)
	var fine: float = _noise(x * f * 4.0, z * f * 4.0, 3)
	var roughness: float = 1.25 * broad + detail * (0.75 * medium + 0.27 * fine)
	var h: float
	match preset:
		"lake":
			var dx: float = x / macro - 1.3 * cos(phase)
			var dz: float = z / macro - 1.3 * sin(phase)
			var warp: float = 0.13 * _noise(x * 0.16 / macro, z * 0.16 / macro, 4)
			var rim: float = _smooth(0.36, 0.95, sqrt((dx / 10.5) ** 2 + (dz / 9.0) ** 2) + warp)
			var angle: float = atan2(dz, dx)
			h = (-1.55 + rim * (4.10 + 1.25 * sin(angle * 3.0 + phase) + 0.55 * cos(angle * 5.0 - phase))
				+ roughness * (0.35 + 0.65 * rim))
		"hills":
			h = 1.05 + 3.1 * broad + 1.3 * medium * detail + 0.55 * fine * detail
		"river":
			var width: float = sqrt(macro)
			var center: float = 3.7 * width * sin(z / (5.1 * scale * width) + phase) + 1.15 * sin(z * 0.43 - phase)
			var d: float = absf(x - center)
			var bank: float = _smooth(1.05 * width, 3.4 * scale * width, d)
			h = -1.25 + bank * (1.6 + _smooth(3.0, 8.0, d) * (2.8 + roughness)) + roughness * 0.23 * bank
		"islands":
			var edge: float = 1.0 - _smooth(8.8 * macro, 14.0 * macro, maxf(absf(x), absf(z)))
			h = -1.45 + _island_peak(x, z) * edge + roughness * 0.75 * edge
		"ridges":
			var ridge: float = 1.0 - absf(_noise(x * f * 0.75, z * f * 1.3, 5))
			h = -1.35 + pow(maxf(0.0, ridge), 2.4) * 5.6 + 2.0 * broad + detail * medium
	return h * relief
