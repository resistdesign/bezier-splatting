class_name BezierWaterWave
extends Resource
## Frozen v6/v9 spectrum in source-space X/Z and seconds.
const SPECTRUM: Array[Vector4] = [
	Vector4(5.6, 2.5, 0.027, 1.9),
	Vector4(-3.7, 7.4, 0.019, -1.45),
	Vector4(9.8, -4.3, 0.010, 2.35),
	Vector4(4.2, 10.9, 0.008, -2.0),
]

class Sample:
	var height: float
	var slope: Vector2
	var normal: Vector3
	var velocity: float
	var time: float

static func sample(point: Vector2, time: float, amplitude: float, level: float) -> Sample:
	var result := Sample.new()
	result.height = level
	result.time = time
	for i in SPECTRUM.size():
		var wave := SPECTRUM[i]
		var k := Vector2(wave.x, wave.y)
		var phase := k.dot(point) + wave.w * time + i * 1.73
		var a := amplitude * wave.z
		result.height -= a * cos(phase)
		result.slope += a * sin(phase) * k
		result.velocity += a * sin(phase) * wave.w
	result.normal = Vector3(-result.slope.x, 1.0, -result.slope.y).normalized()
	return result

static func height_bound(amplitude: float) -> float:
	var total := 0.0
	for wave in SPECTRUM:
		total += wave.z
	return total * amplitude

static func curvature_bound(amplitude: float) -> float:
	var total := 0.0
	for wave in SPECTRUM:
		total += wave.z * (wave.x * wave.x + wave.y * wave.y)
	return total * amplitude

static func bind(material: ShaderMaterial) -> void:
	material.set_shader_parameter("wave_spectrum", PackedVector4Array(SPECTRUM))
