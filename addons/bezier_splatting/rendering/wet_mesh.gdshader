shader_type spatial;
#define BEZIER_MESH_SHADOW_BRIDGE
#include "res://addons/bezier_splatting/rendering/projected_light_receiver.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/filtered_direct_light.gdshaderinc"

#include "res://addons/bezier_splatting/rendering/surface_material.gdshaderinc"

uniform bool authored_mesh = false;
uniform float mesh_paper = 0.0;
uniform float mesh_repeat_meters = 3.125;
uniform bool mesh_has_albedo = false;
uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset;
uniform float mesh_roughness = 1.0;
uniform float mesh_metallic = 0.0;
uniform float mesh_specular = 0.5;
uniform sampler2D mesh_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool mesh_has_normal = false;
uniform float mesh_normal_strength = 1.0;

void vertex() {
	projected_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = UV * uv_scale + uv_offset;
	float specular = mesh_specular;
	if (authored_mesh) {
		SurfaceSample surface = surface_sample(uv, uv * mesh_repeat_meters, base_color.rgb,
			vec4(mesh_roughness, mesh_metallic, mesh_repeat_meters, mesh_normal_strength),
			vec3(mesh_paper, float(mesh_has_albedo), float(mesh_has_normal)), base_texture, mesh_normal, false);
		ALBEDO = surface.color;
		ROUGHNESS = surface.rough;
		METALLIC = surface.metal;
		specular = surface.specular;
		if (mesh_has_normal) {
			NORMAL_MAP = surface.tangent_normal * 0.5 + 0.5;
		}
	} else {
		ALBEDO = base_color.rgb * texture(base_texture, uv).rgb;
		ROUGHNESS = mesh_roughness;
		METALLIC = mesh_metallic;
	}
	SPECULAR = specular;
	filtered_specular = specular;
	filtered_factor = receiver_filter();
	static_terrain_visibility = static_terrain_shadow(mat3(INV_VIEW_MATRIX) * NORMAL);
}
