shader_type spatial;
#define BEZIER_MESH_SHADOW_BRIDGE
#include "res://addons/bezier_splatting/rendering/projected_light_receiver.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/filtered_direct_light.gdshaderinc"

uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset;
uniform float mesh_roughness = 1.0;
uniform float mesh_metallic = 0.0;
uniform float mesh_specular = 0.5;

void vertex() {
	projected_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = base_color.rgb * texture(base_texture, UV * uv_scale + uv_offset).rgb;
	ROUGHNESS = mesh_roughness;
	METALLIC = mesh_metallic;
	SPECULAR = mesh_specular;
	filtered_specular = mesh_specular;
	filtered_factor = receiver_filter();
	static_terrain_visibility = static_terrain_shadow(mat3(INV_VIEW_MATRIX) * NORMAL);
}
