class_name BezierWetReceiverMaterial
extends ShaderMaterial
## Per-instance opaque material binding. The authored surface can be shared.
const Surface = preload("res://addons/bezier_splatting/rendering/wet_mesh.gdshader")
const Binding = preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")

@export var dry_material: StandardMaterial3D
@export var authored_surface: BezierSurfaceMaterial
@export var receives_cached_shadow := true
@export var receives_wet_light := true
var receiver_mesh: WeakRef
var _shadow_owner: Node
var _owner: Node
var _reference_shadow: Dictionary = {}

static func from_surface(source: BezierSurfaceMaterial) -> BezierWetReceiverMaterial:
	if source == null:
		return null
	var result := BezierWetReceiverMaterial.new()
	result.resource_local_to_scene = true
	result.shader = Surface
	result.authored_surface = source
	result.refresh_surface()
	return result

func refresh_surface() -> void:
	if authored_surface == null:
		return
	set_shader_parameter("authored_mesh", true)
	set_shader_parameter("mesh_paper", authored_surface.paper)
	set_shader_parameter("mesh_repeat_meters", authored_surface.repeat_meters)
	set_shader_parameter("mesh_has_albedo", authored_surface.albedo_texture != null)
	set_shader_parameter("base_color", authored_surface.albedo)
	set_shader_parameter("base_texture", authored_surface.albedo_texture)
	set_shader_parameter("uv_scale", authored_surface.uv_repeats)
	set_shader_parameter("mesh_roughness", authored_surface.roughness)
	set_shader_parameter("mesh_metallic", authored_surface.metallic)
	set_shader_parameter("mesh_normal", authored_surface.normal_texture)
	set_shader_parameter("mesh_has_normal", authored_surface.normal_texture != null)
	set_shader_parameter("mesh_normal_strength", authored_surface.normal_strength)
	dry_material = StandardMaterial3D.new()
	dry_material.albedo_color = authored_surface.albedo
	dry_material.albedo_texture = authored_surface.albedo_texture
	dry_material.roughness = authored_surface.roughness
	dry_material.metallic = authored_surface.metallic
	dry_material.uv1_scale = Vector3(authored_surface.uv_repeats.x, authored_surface.uv_repeats.y, 1.0)
	dry_material.normal_enabled = authored_surface.normal_texture != null
	dry_material.normal_texture = authored_surface.normal_texture
	dry_material.normal_scale = authored_surface.normal_strength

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
	if not receives_wet_light:
		release_projector(owner)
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

func bind_shadow(owner: Node, shadow: Dictionary, sun: DirectionalLight3D) -> bool:
	if is_instance_valid(_shadow_owner) and _shadow_owner != owner:
		return false
	_shadow_owner = owner
	var mesh := receiver_mesh.get_ref() as MeshInstance3D if receiver_mesh != null else null
	var participates := receiver_mesh == null or (is_instance_valid(mesh) and mesh.is_inside_tree() \
		and mesh.get_world_3d() == sun.get_world_3d() and mesh.material_override == self \
		and (mesh.layers & sun.light_cull_mask) != 0)
	_bind_reference_shadow(shadow if participates and receives_cached_shadow else {})
	return true

func release_shadow(owner: Node) -> void:
	if _shadow_owner == owner:
		_shadow_owner = null
		_bind_reference_shadow({})

func _bind_reference_shadow(shadow: Dictionary) -> void:
	if shadow == _reference_shadow:
		return
	_reference_shadow = shadow
	set_shader_parameter("reference_shadow_enabled", not shadow.is_empty())
	set_shader_parameter("reference_shadow_depth", shadow.get("texture"))
	if not shadow.is_empty():
		set_shader_parameter("reference_shadow_projection", shadow.projection)
		set_shader_parameter("reference_shadow_bias", shadow.bias)
		set_shader_parameter("reference_shadow_to_source", shadow.to_source)
		set_shader_parameter("reference_shadow_sun_direction", shadow.sun_direction)
