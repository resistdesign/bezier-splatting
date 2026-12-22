shader_type spatial;
render_mode cull_disabled;
#include "res://addons/bezier_splatting/rendering/water_geometry.gdshaderinc"

uniform vec4 water_color : source_color = vec4(0.05, 0.35, 0.55, 1.0);
uniform float roughness = 0.25;
uniform bool geometry_only = false;

void fragment() {
	vec3 jet = water_jet(point);
	NORMAL = normalize(normal_matrix * vec3(-jet.y, 1.0, -jet.z));
	ALBEDO = geometry_only ? vec3(0.0) : water_color.rgb;
	EMISSION = geometry_only ? water_color.rgb : vec3(0.0);
	ROUGHNESS = roughness;
}
