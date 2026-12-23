#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/water_wave.gdshaderinc"

uniform vec2 chart_origin;
uniform vec2 chart_extent;
uniform int resolution;
uniform bool splats = true;
uniform int chart_columns = 0;
uniform ivec4 edge_density;
varying vec2 point;
varying mat3 normal_matrix;

void vertex() {
	ivec2 corner = ivec2(round(UV * float(resolution)));
	vec2 origin = chart_origin;
	ivec4 edges = edge_density;
	if (chart_columns > 0) {
		// Keep the packed integers exact even with Compatibility's half-float instance data.
		ivec4 encoded = ivec4(round(INSTANCE_CUSTOM));
		ivec4 digits = encoded / 128;
		int chart = ((digits.w * 16 + digits.z) * 16 + digits.y) * 16 + digits.x;
		origin += vec2(float(chart % chart_columns), float(chart / chart_columns)) * chart_extent;
		edges = encoded % 128;
	}
	if (splats) {
		ivec2 cell = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
		corner = cell + ivec2(greaterThan(VERTEX.xy * vec2(1.0, -1.0), vec2(0.0)));
	}
	vec2 uv = terrain_joined_corner(corner, resolution, edges);
	point = origin + uv * chart_extent;
	#ifdef WATER_UNSHADED_GEOMETRY
	VERTEX = vec3(point.x, water_height(point), point.y);
	#else
	vec3 jet = water_jet(point);
	VERTEX = vec3(point.x, jet.x, point.y);
	NORMAL = normalize(vec3(-jet.y, 1.0, -jet.z));
	#endif
	normal_matrix = mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX;
}
