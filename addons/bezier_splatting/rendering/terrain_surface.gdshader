shader_type spatial;
render_mode cull_disabled;
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"

uniform mat4 heights;
uniform float width = 4.0;
uniform int resolution = 32;
uniform float radius = 0.8;
uniform bool splats = true;
uniform bool exact_normals = true;
uniform bool cell_boundaries = false;
uniform bool normal_view = false;
uniform bool coverage_view = false;
uniform vec4 terrain_color : source_color = vec4(0.35, 0.48, 0.24, 1.0);
uniform float roughness = 0.95;
uniform float metallic = 0.0;

varying vec2 chart_uv;
varying vec3 chart_normal;
varying mat3 chart_normal_matrix;

void vertex() {
	vec2 uv = UV;
	vec3 position;
	if (splats) {
		ivec2 cell = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
		vec2 center = (vec2(cell) + 0.5) / float(resolution);
		uv = clamp(center + VERTEX.xy * vec2(2.0, -2.0) * radius / float(resolution), vec2(0.0), vec2(1.0));
		position = terrain_carrier(heights, center, uv, width);
	} else {
		position = terrain_position(heights, uv, width);
	}
	VERTEX = position;
	chart_normal = terrain_normal(bezier_jet0(heights, uv), width);
	NORMAL = normalize(chart_normal);
	chart_normal_matrix = mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX;
	chart_uv = uv;
}

void fragment() {
	vec3 local_normal = exact_normals ? terrain_normal(bezier_jet0(heights, chart_uv), width) : chart_normal;
	NORMAL = normalize(chart_normal_matrix * local_normal);
	ALBEDO = terrain_color.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	if (cell_boundaries) {
		vec2 cell = abs(fract(chart_uv * float(resolution)) - 0.5);
		float edge = smoothstep(0.40, 0.49, max(cell.x, cell.y));
		ALBEDO = mix(ALBEDO, vec3(0.025, 0.055, 0.035), edge * 0.8);
	}
	if (normal_view || coverage_view) {
		ALBEDO = vec3(0.0);
		EMISSION = coverage_view ? vec3(1.0) : normalize(local_normal) * 0.5 + 0.5;
	}
}
