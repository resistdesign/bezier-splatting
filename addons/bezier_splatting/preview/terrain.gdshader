shader_type spatial;
render_mode cull_disabled;
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"

uniform mat4 heights;
uniform float width = 4.0;
uniform int resolution = 16;

void vertex() {
	ivec2 cell = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
	vec2 uv = (vec2(cell) + 0.5) / float(resolution);
	vec4 jet = bezier_jet0(heights, uv);
	vec2 corner = clamp(uv + VERTEX.xy * vec2(1.0, -1.0) * 1.06 / float(resolution), vec2(0.0), vec2(1.0));
	float height = jet.x + dot(jet.yz, corner - uv);
	VERTEX = vec3(corner.x * width, height, corner.y * width);
	NORMAL = normalize(vec3(-jet.y / width, 1.0, -jet.z / width));
}

void fragment() {
	ALBEDO = vec3(0.19, 0.43, 0.24);
	ROUGHNESS = 0.95;
}
