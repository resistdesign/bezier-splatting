shader_type spatial;
render_mode cull_disabled;
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/surface_material.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_layers.gdshaderinc"

uniform mat4 heights;
uniform float width = 4.0;
uniform int resolution = 32;
uniform float radius = 0.8;
uniform bool splats = true;
// 0: joined cells, 1: original tangent, 2: narrow tangent.
uniform int surface_mode = 0;
uniform ivec4 edge_density = ivec4(0);
uniform int seam_diagnostic = 0;
uniform bool exact_normals = true;
uniform bool cell_boundaries = false;
uniform bool normal_view = false;
uniform bool coverage_view = false;
uniform vec4 terrain_color : source_color = vec4(0.35, 0.48, 0.24, 1.0);
uniform float roughness = 0.95;
uniform float metallic = 0.0;

varying vec2 chart_uv;
varying float carrier_height;
varying vec3 chart_normal;
varying mat3 chart_normal_matrix;

void vertex() {
	vec2 uv = UV;
	bool tangent = splats && surface_mode != 0;
	vec2 center = vec2(0.0);
	if (splats) {
		ivec2 cell = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
		if (surface_mode == 0) {
			ivec2 corner = cell + ivec2(greaterThan(VERTEX.xy * vec2(1.0, -1.0), vec2(0.0)));
			uv = terrain_joined_corner(corner, resolution, edge_density);
		} else {
			center = (vec2(cell) + 0.5) / float(resolution);
			float guard = surface_mode == 2 ? 0.55 : radius;
			uv = clamp(center + VERTEX.xy * vec2(2.0, -2.0) * guard / float(resolution), vec2(0.0), vec2(1.0));
		}
	}
	vec4 jet = bezier_jet0(heights, uv);
	vec3 position = tangent ? terrain_carrier(heights, center, uv, width) : vec3(uv.x * width, jet.x, uv.y * width);
	VERTEX = position;
	chart_normal = terrain_normal(jet, width);
	NORMAL = normalize(chart_normal);
	chart_normal_matrix = mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX;
	chart_uv = uv;
	carrier_height = position.y;
}

void fragment() {
	vec4 jet = vec4(0.0);
	if (exact_normals || layered_surface) {
		jet = bezier_jet0(heights, chart_uv);
	}
	vec3 local_normal = exact_normals ? terrain_normal(jet, width) : chart_normal;
	NORMAL = normalize(chart_normal_matrix * local_normal);
	ALBEDO = terrain_color.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	if (layered_surface && seam_diagnostic == 0 && !normal_view && !coverage_view) {
		vec3 n = normalize(local_normal);
		float slope = 1.0 - normalize(terrain_normal(jet, width)).y;
		SurfaceSample shaded = terrain_layer_sample(material_patch_offset + chart_uv * width,
			jet.x, slope, OUTPUT_IS_SRGB);
		ALBEDO = OUTPUT_IS_SRGB ? surface_linear_to_srgb(shaded.color) : shaded.color;
		ROUGHNESS = shaded.rough;
		METALLIC = shaded.metal;
		SPECULAR = shaded.specular;
		vec3 tangent = normalize(vec3(n.y, -n.x, 0.0));
		vec3 detail = mat3(tangent, cross(n, tangent), n) * shaded.tangent_normal;
		NORMAL = normalize(chart_normal_matrix * (dot(detail, detail) > 0.00001 ? detail : n));
	}
	if (cell_boundaries) {
		vec2 cell = abs(fract(chart_uv * float(resolution)) - 0.5);
		float edge = smoothstep(0.40, 0.49, max(cell.x, cell.y));
		ALBEDO = mix(ALBEDO, vec3(0.025, 0.055, 0.035), edge * 0.8);
	}
	if (seam_diagnostic > 0) {
		vec3 diagnostic = vec3(0.06, 0.14, 0.2);
		if (seam_diagnostic == 1 && splats && surface_mode != 0) {
			float guard = surface_mode == 2 ? 0.55 : radius;
			float count = terrain_footprint_count(chart_uv, resolution, guard);
			diagnostic = mix(diagnostic, vec3(1.0, 0.35, 0.05), clamp((count - 1.0) / 3.0, 0.0, 1.0));
		} else if (seam_diagnostic == 2) {
			float error = abs(terrain_position(heights, chart_uv, width).y - carrier_height);
			diagnostic = mix(diagnostic, vec3(1.0, 0.15, 0.05), clamp(error / (0.01 * width), 0.0, 1.0));
		} else if (seam_diagnostic == 3) {
			vec4 distance_to_edge = vec4(chart_uv.x, 1.0-chart_uv.x, chart_uv.y, 1.0-chart_uv.y);
			vec4 mark = 1.0 - smoothstep(vec4(0.0), max(fwidth(distance_to_edge) * 2.0, vec4(0.0001)), distance_to_edge);
			float edge = max(max(mark.x, mark.y), max(mark.z, mark.w));
			diagnostic = mix(diagnostic, vec3(0.15, 0.9, 0.45), edge);
			vec4 coordinated = mark * vec4(greaterThan(edge_density, ivec4(0)));
			float stitched = max(max(coordinated.x, coordinated.y), max(coordinated.z, coordinated.w));
			diagnostic = mix(diagnostic, vec3(1.0, 0.55, 0.05), stitched);
			float error = abs(terrain_position(heights, chart_uv, width).y - carrier_height);
			diagnostic = mix(diagnostic, vec3(1.0, 0.05, 0.05), edge * clamp(error / (0.002 * width), 0.0, 1.0));
		}
		ALBEDO = vec3(0.0);
		EMISSION = diagnostic;
	}
	if (normal_view || coverage_view) {
		ALBEDO = vec3(0.0);
		EMISSION = coverage_view ? vec3(1.0) : normalize(local_normal) * 0.5 + 0.5;
	}
}
