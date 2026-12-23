extends RefCounted
## Transient receiver input. Source X/Z correspond to the linked water frame.
const Terrain = preload("res://addons/bezier_splatting/rendering/terrain_surface.gdshader")
const Grouped = preload("res://addons/bezier_splatting/rendering/terrain_grouped.gdshader")
const Filtered = preload("res://addons/bezier_splatting/rendering/terrain_filtered.gdshader")
const FilteredGrouped = preload("res://addons/bezier_splatting/rendering/terrain_grouped_filtered.gdshader")
const WorldExplorer = preload("res://addons/bezier_splatting/rendering/terrain_v9.gdshader")
const FilteredWorldExplorer = preload("res://addons/bezier_splatting/rendering/terrain_v9_filtered.gdshader")

var texture: Texture2D
var region: Rect2
var extent: Rect2
var to_source: Transform3D
var decode_scale: float
var strength: float
var water: BezierWater3D
var direct: bool
var sun_direction: Vector3
var world_scale: float
var tint: bool
var concentration: bool
var depletion: bool
var absorption: Vector3

func apply_terrain(material: ShaderMaterial) -> void:
	var grouped := material.shader == Grouped or material.shader == FilteredGrouped
	var shader := (FilteredGrouped if grouped else Filtered) if direct else (Grouped if grouped else Terrain)
	if material.shader == WorldExplorer or material.shader == FilteredWorldExplorer:
		shader = FilteredWorldExplorer if direct else WorldExplorer
	if material.shader != shader:
		material.shader = shader
	apply(material)

func apply(material: ShaderMaterial) -> void:
	material.set_shader_parameter("projected_light_enabled", texture != null or direct)
	material.set_shader_parameter("projected_irradiance", texture)
	if texture == null and not direct:
		return
	material.set_shader_parameter("projected_region", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
	material.set_shader_parameter("projected_extent", Vector4(extent.position.x, extent.position.y, extent.end.x, extent.end.y))
	material.set_shader_parameter("projected_to_source", to_source)
	material.set_shader_parameter("projected_decode", decode_scale)
	material.set_shader_parameter("projected_strength", strength)
	water.bind_wave_state(material)
	if direct:
		material.set_shader_parameter("filtered_sun_direction", sun_direction)
		material.set_shader_parameter("filtered_world_scale", world_scale)
		material.set_shader_parameter("filtered_tint", tint)
		material.set_shader_parameter("filtered_concentration", concentration)
		material.set_shader_parameter("filtered_depletion", depletion)
		material.set_shader_parameter("filtered_absorption", absorption)
