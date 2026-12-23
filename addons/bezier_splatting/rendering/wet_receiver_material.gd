class_name BezierWetReceiverMaterial
extends ShaderMaterial
## Opaque UV material adapter. A material instance belongs to one projector.
const Surface = preload("res://addons/bezier_splatting/rendering/wet_mesh.gdshader")
const Binding = preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")

@export var dry_material: StandardMaterial3D
var _owner: Node
var _reference_shadow: Dictionary = {}

static func from_standard(source: StandardMaterial3D) -> BezierWetReceiverMaterial:
	if source == null or source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
			or source.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL \
			or source.cull_mode != BaseMaterial3D.CULL_BACK:
		return null
	var result := BezierWetReceiverMaterial.new()
	result.shader = Surface
	result.dry_material = source
	result.set_shader_parameter("base_color",source.albedo_color)
	result.set_shader_parameter("base_texture",source.albedo_texture)
	result.set_shader_parameter("uv_scale",Vector2(source.uv1_scale.x,source.uv1_scale.y))
	result.set_shader_parameter("uv_offset",Vector2(source.uv1_offset.x,source.uv1_offset.y))
	result.set_shader_parameter("mesh_roughness",source.roughness)
	result.set_shader_parameter("mesh_metallic",source.metallic)
	result.set_shader_parameter("mesh_specular",source.metallic_specular)
	return result

func bind_projector(owner: Node, binding: Binding, refresh: bool) -> bool:
	if is_instance_valid(_owner) and _owner != owner:
		return false
	if _owner != owner or refresh:
		binding.apply(self)
	_owner = owner
	return true

func release_projector(owner: Node) -> void:
	if _owner != owner:
		return
	_owner = null
	set_shader_parameter("projected_light_enabled", false)
	set_shader_parameter("projected_irradiance", null)
	bind_reference_shadow({})

func bind_reference_shadow(shadow: Dictionary) -> void:
	if shadow == _reference_shadow:
		return
	_reference_shadow = shadow
	set_shader_parameter("reference_shadow_enabled", not shadow.is_empty())
	set_shader_parameter("reference_shadow_depth", shadow.get("texture"))
	if not shadow.is_empty():
		set_shader_parameter("reference_shadow_projection", shadow.projection)
		set_shader_parameter("reference_shadow_bias", shadow.bias)
