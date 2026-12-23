extends RefCounted
## Resolves portable IDs to engine textures and prepares one uniform set per terrain.

const MAX_TEXTURE_SIDE: int = 1024
const CHANNELS: Array[String] = ["", "r", "g", "b", "a"]
var diagnostics: PackedStringArray
var _uniforms: Dictionary = {}
var _textures: Dictionary[String, Texture2D] = {}


func prepare(metadata: Dictionary, bindings: Dictionary[String, Texture2D],
		override: BezierTerrainMaterial, use_portable: bool, metres: float,
		domain: Vector2, fallback: Color, roughness: float, metallic: float) -> void:
	var stack := override
	if stack == null and use_portable:
		stack = _from_portable(metadata, bindings)
	if stack == null:
		return
	_uniforms = {"layered_surface":true, "paint_mask":null}
	_uniforms["landscape_grain"] = stack.landscape_grain
	_uniforms["landscape_palette"] = stack.landscape_grain != null
	for i in 3:
		_uniforms["surface_albedo%d" % i] = null
		_uniforms["surface_normal%d" % i] = null
	var base := stack.base
	if base == null:
		base = BezierSurfaceMaterial.new()
		base.albedo = fallback
		base.roughness = roughness
		base.metallic = metallic
	_write_surface(0, base)
	var count: int = 0
	for layer: BezierTerrainLayer in stack.overlays:
		if layer == null or layer.surface == null:
			continue
		if count == BezierTerrainMaterial.MAX_OVERLAYS:
			diagnostics.append("Only the first two valid overlays are rendered.")
			break
		count += 1
		_write_surface(count, layer.surface)
		var e := _range(layer.elevation, -1e6, 1e6)
		var slope := _range(layer.slope, 0.0, 1.0)
		var shore := _range(layer.shore_band, 0.0, 128.0)
		_uniforms["layer_range%d" % count] = Vector4(e.x, e.y, slope.x, slope.y)
		_uniforms["layer_fades%d" % count] = Vector4(
			_finite(layer.elevation_fade, 0.001, 128, 0.4),
			_finite(layer.slope_fade, 0.001, 1, 0.12), shore.x, shore.y)
		_uniforms["layer_mask%d" % count] = Vector2(clampi(layer.paint_channel, 0, 4),
			_finite(layer.opacity, 0, 1, 1))
	var mask := _bounded(stack.paint_mask, "paint mask")
	_uniforms.merge({"layer_count":count, "terrain_material_size":domain,
		"material_meters_per_unit":metres, "shoreline_height":_finite(stack.shoreline_height, -1e6, 1e6, 0),
		"has_paint_mask":mask != null, "paint_mask":mask}, true)


func apply(material: ShaderMaterial) -> void:
	if _uniforms.is_empty():
		material.set_shader_parameter("layered_surface", false)
		material.set_shader_parameter("landscape_palette", false)
		material.set_shader_parameter("landscape_grain", null)
		material.set_shader_parameter("paint_mask", null)
		for i in 3:
			material.set_shader_parameter("surface_albedo%d" % i, null)
			material.set_shader_parameter("surface_normal%d" % i, null)
		return
	for name: String in _uniforms:
		material.set_shader_parameter(name, _uniforms[name])

func enabled() -> bool:
	return not _uniforms.is_empty()

func reference_grain() -> Texture2D:
	return _uniforms.get("landscape_grain")


func _from_portable(metadata: Dictionary, bindings: Dictionary[String, Texture2D]) -> BezierTerrainMaterial:
	var materials: Dictionary = {}
	for record: Dictionary in metadata.get("materials", []):
		materials[record.id] = record
	var base: Dictionary = materials.get(metadata.get("materialId", ""), {})
	if base.is_empty():
		return null
	if not (metadata.has("terrainMaterial") or base.has("baseColorTextureId")
			or base.has("normalTextureId") or base.has("paper")):
		return null
	var result := BezierTerrainMaterial.new()
	result.base = _read_surface(base, metadata, bindings)
	var record: Dictionary = metadata.get("terrainMaterial", {})
	result.shoreline_height = record.get("shorelineHeight", 0.0)
	result.paint_mask = _texture(record.get("paintTextureId", ""), metadata, bindings)
	for entry: Dictionary in record.get("overlays", []):
		var layer := BezierTerrainLayer.new()
		layer.surface = _read_surface(materials[entry.materialId], metadata, bindings)
		layer.elevation = _pair(entry.get("elevation", [-1e6, 1e6]))
		layer.elevation_fade = entry.get("elevationFade", 0.4)
		layer.slope = _pair(entry.get("slope", [0.0, 1.0]))
		layer.slope_fade = entry.get("slopeFade", 0.12)
		layer.shore_band = _pair(entry.get("shoreBand", [0.0, 0.0]))
		layer.paint_channel = CHANNELS.find(entry.get("paintChannel", ""))
		layer.opacity = entry.get("opacity", 1.0)
		result.overlays.append(layer)
	return result


func _read_surface(record: Dictionary, metadata: Dictionary,
		bindings: Dictionary[String, Texture2D]) -> BezierSurfaceMaterial:
	var surface := BezierSurfaceMaterial.new()
	var color: Array = record.baseColor
	surface.albedo = Color(color[0], color[1], color[2], color[3])
	surface.roughness = record.roughness
	surface.metallic = record.metallic
	surface.texture_mapping = int(record.get("textureMapping", "meters") == "uv")
	surface.repeat_meters = record.get("repeatMeters", 3.125)
	surface.uv_repeats = _pair(record.get("uvRepeats", [1.0, 1.0]))
	surface.normal_strength = record.get("normalStrength", 1.0)
	surface.paper = record.get("paper", 0.0)
	surface.albedo_texture = _texture(record.get("baseColorTextureId", ""), metadata, bindings)
	surface.normal_texture = _texture(record.get("normalTextureId", ""), metadata, bindings)
	return surface


func _texture(id: String, metadata: Dictionary, bindings: Dictionary[String, Texture2D]) -> Texture2D:
	if id.is_empty():
		return null
	if _textures.has(id):
		return _textures[id]
	var texture: Texture2D = bindings.get(id)
	var source: String = metadata.get("sourceDirectory", "")
	if not bindings.has(id) and source.begins_with("res://"):
		for dependence: Dictionary in metadata.get("dependencies", []):
			if dependence.id == id:
				var path := source.path_join(dependence.path)
				if ResourceLoader.exists(path, "Texture2D"):
					texture = ResourceLoader.load(path, "Texture2D") as Texture2D
				break
	if texture == null:
		diagnostics.append("Unbound texture dependency: " + id)
	texture = _bounded(texture, id)
	_textures[id] = texture
	return texture


func _write_surface(index: int, surface: BezierSurfaceMaterial) -> void:
	var albedo := _bounded(surface.albedo_texture, "layer %d albedo" % index)
	var normal := _bounded(surface.normal_texture, "layer %d normal" % index)
	var tint := surface.albedo
	_uniforms["surface_tint%d" % index] = Color(_finite(tint.r, 0, 1, 0.35),
		_finite(tint.g, 0, 1, 0.48), _finite(tint.b, 0, 1, 0.24))
	_uniforms["surface_params%d" % index] = Vector4(_finite(surface.roughness, 0, 1, 0.95),
		_finite(surface.metallic, 0, 1, 0), _finite(surface.repeat_meters, 0.05, 128, 3.125),
		_finite(surface.normal_strength, 0, 2, 1))
	_uniforms["surface_flags%d" % index] = Vector3(_finite(surface.paper, 0, 1, 0),
		float(albedo != null), float(normal != null))
	_uniforms["surface_uv%d" % index] = Vector3(_finite(surface.uv_repeats.x, 0.05, 128, 1),
		_finite(surface.uv_repeats.y, 0.05, 128, 1), float(surface.texture_mapping == 1))
	_uniforms["surface_albedo%d" % index] = albedo
	_uniforms["surface_normal%d" % index] = normal


func _bounded(texture: Texture2D, label: String) -> Texture2D:
	if texture == null:
		return null
	var size := texture.get_size()
	if (size.x <= 0 or size.x > MAX_TEXTURE_SIDE or size.y <= 0 or size.y > MAX_TEXTURE_SIDE):
		diagnostics.append("Texture exceeds the 1024-pixel terrain limit: " + label)
		return null
	return texture


static func _finite(value: float, low: float, high: float, fallback: float) -> float:
	return clampf(value, low, high) if is_finite(value) else fallback


static func _range(value: Vector2, low: float, high: float) -> Vector2:
	var a := _finite(value.x, low, high, low)
	var b := _finite(value.y, low, high, high)
	return Vector2(minf(a, b), maxf(a, b))


static func _pair(values: Array) -> Vector2:
	return Vector2(values[0], values[1])
