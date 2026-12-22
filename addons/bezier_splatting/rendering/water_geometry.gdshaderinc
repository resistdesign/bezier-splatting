#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/water_wave.gdshaderinc"

uniform vec2 chart_origin;
uniform vec2 chart_extent;
uniform int resolution;
uniform bool splats = true;
uniform ivec4 edge_density;
varying vec2 point;
varying mat3 normal_matrix;

void vertex() {
	ivec2 corner = ivec2(round(UV * float(resolution)));
	if (splats) {
		ivec2 cell = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
		corner = cell + ivec2(greaterThan(VERTEX.xy * vec2(1.0, -1.0), vec2(0.0)));
	}
	vec2 uv = terrain_joined_corner(corner, resolution, edge_density);
	point = chart_origin + uv * chart_extent;
	vec3 jet = water_jet(point);
	VERTEX = vec3(point.x, jet.x, point.y);
	NORMAL = normalize(vec3(-jet.y, 1.0, -jet.z));
	normal_matrix = mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX;
}
