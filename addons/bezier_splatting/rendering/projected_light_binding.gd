extends RefCounted
## Transient receiver input. Source X/Z correspond to the linked water frame.
var texture: Texture2D
var revision: int
var region: Rect2
var extent: Rect2
var to_source: Transform3D
var decode_scale: float
var strength: float
var water: BezierWater3D

func apply(material: ShaderMaterial) -> void:
	material.set_shader_parameter("projected_light_enabled", texture != null)
	material.set_shader_parameter("projected_irradiance", texture)
	if texture == null:
		return
	material.set_shader_parameter("projected_region", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
	material.set_shader_parameter("projected_extent", Vector4(extent.position.x, extent.position.y, extent.end.x, extent.end.y))
	material.set_shader_parameter("projected_to_source", to_source)
	material.set_shader_parameter("projected_decode", decode_scale)
	material.set_shader_parameter("projected_strength", strength)
	water.bind_wave_state(material)
