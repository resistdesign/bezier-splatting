#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/surface_material.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_layers.gdshaderinc"
#ifndef TERRAIN_REFLECTION
#include "res://addons/bezier_splatting/rendering/projected_light_receiver.gdshaderinc"
#endif
#ifdef TERRAIN_FILTERED
#include "res://addons/bezier_splatting/rendering/filtered_direct_light.gdshaderinc"
#endif

uniform mat4 heights;
uniform bool landscape_palette;
uniform sampler2D landscape_grain : filter_linear_mipmap, repeat_enable;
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
#ifdef TERRAIN_REFLECTION
uniform vec4 reflection_clip_plane;
varying float reflection_plane_distance;
#endif

varying vec2 chart_uv;
varying float carrier_height;
varying vec3 chart_normal;
varying mat3 chart_normal_matrix;

#ifdef TERRAIN_V9
#include "res://addons/bezier_splatting/rendering/terrain_power.gdshaderinc"
#endif

#ifdef TERRAIN_GROUPED
uniform sampler2D chart_coefficients : filter_nearest, repeat_disable;
uniform int chart_columns;
varying flat mat4 chart_heights;
varying flat vec2 chart_material_offset;
varying flat ivec4 chart_edge_density;
#endif

void vertex() {
	vec2 uv = UV;
	mat4 coefficients = heights;
	#ifdef TERRAIN_GROUPED
		// Four half-float-safe integers hold one edge and one patch-ID digit each.
		ivec4 metadata = ivec4(INSTANCE_CUSTOM + vec4(0.5));
		ivec4 digits = metadata / 64;
		int patch_index = digits.x + 16*digits.y + 256*digits.z + 4096*digits.w;
		ivec2 patch_cell = ivec2(patch_index % chart_columns, patch_index / chart_columns);
		int row = patch_cell.x % 6 + 6*(patch_cell.y % 6);
		coefficients = mat4(texelFetch(chart_coefficients, ivec2(0,row), 0),
			texelFetch(chart_coefficients, ivec2(1,row), 0), texelFetch(chart_coefficients, ivec2(2,row), 0),
			texelFetch(chart_coefficients, ivec2(3,row), 0));
		chart_heights = coefficients;
		chart_material_offset = vec2(patch_cell) * width;
		chart_edge_density = metadata % 64;
		#ifdef TERRAIN_V9
		vec2 center = VERTEX.xz;
		uv = clamp(center + UV * 0.8 / float(resolution), vec2(0.0), vec2(1.0));
		vec4 jet = terrain_power_jet(coefficients, center);
		float height = jet.x + dot(jet.yz, uv - center);
		bool edge = any(lessThanEqual(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)));
		if (!exact_normals || edge) {
			vec4 at_corner = terrain_power_jet(coefficients, uv);
			if (edge) {
				height = at_corner.x;
			}
			if (!exact_normals) {
				jet = at_corner;
			}
		}
		vec3 position = vec3(uv.x * width, height, uv.y * width);
		#else
		uv = terrain_joined_corner(ivec2(round(UV * float(resolution))), resolution, chart_edge_density);
		vec4 jet = terrain_height_jet(coefficients, uv);
		vec3 position = vec3(uv.x * width, jet.x, uv.y * width);
		#endif
	#else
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
		vec4 jet = terrain_height_jet(coefficients, uv);
		vec3 position = tangent ? terrain_carrier(coefficients, center, uv, width) : vec3(uv.x * width, jet.x, uv.y * width);
	#endif
	VERTEX = position;
	#ifndef TERRAIN_REFLECTION
		projected_position = (MODEL_MATRIX * vec4(position, 1.0)).xyz;
	#endif
	#ifdef TERRAIN_REFLECTION
		reflection_plane_distance = dot(MODEL_MATRIX * vec4(position, 1.0), reflection_clip_plane);
	#endif
	chart_normal = terrain_normal(jet, width);
	NORMAL = normalize(chart_normal);
	chart_normal_matrix = mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX;
	chart_uv = uv;
	carrier_height = position.y;
}

void fragment() {
	#ifdef TERRAIN_REFLECTION
		if (reflection_plane_distance < 0.0) {
			discard;
		}
	#endif
	mat4 coefficients = heights;
	vec2 patch_offset = material_patch_offset;
	ivec4 seam_edges = edge_density;
	#ifdef TERRAIN_GROUPED
		coefficients = chart_heights;
		patch_offset = chart_material_offset;
		seam_edges = chart_edge_density;
	#endif
	vec4 jet = vec4(0.0);
	#ifdef TERRAIN_V9
		jet.x = carrier_height;
		if (exact_normals || (layered_surface && (!landscape_palette || layer_count > 0 || surface_flags0.z > 0.5))) {
			jet = terrain_power_jet(coefficients, chart_uv);
		}
	#else
	if (exact_normals || layered_surface) {
		jet = terrain_height_jet(coefficients, chart_uv);
	}
	#endif
	vec3 analytic_normal = terrain_normal(jet, width);
	vec3 local_normal = exact_normals ? analytic_normal : chart_normal;
	NORMAL = normalize(chart_normal_matrix * local_normal);
	ALBEDO = terrain_color.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	if (layered_surface && seam_diagnostic == 0 && !normal_view && !coverage_view) {
		#ifdef TERRAIN_V9
		float slope = 1.0 - normalize(local_normal).y;
		#else
		float slope = 1.0 - normalize(analytic_normal).y;
		#endif
		if (landscape_palette && layer_count == 0 && surface_flags0.z <= 0.5) {
			// The palette replaces base color and specular. With no normal map or
			// overlays, the base contributes only these two constant coefficients.
			ROUGHNESS = mix(surface_params0.x, max(surface_params0.x, 0.94), surface_flags0.x);
			METALLIC = surface_params0.y * (1.0 - surface_flags0.x);
		} else {
			vec3 n = normalize(local_normal);
			SurfaceSample shaded = terrain_layer_sample(patch_offset + chart_uv * width,
				jet.x, slope, OUTPUT_IS_SRGB);
			ALBEDO = OUTPUT_IS_SRGB ? surface_linear_to_srgb(shaded.color) : shaded.color;
			ROUGHNESS = shaded.rough;
			METALLIC = shaded.metal;
			SPECULAR = shaded.specular;
			vec3 tangent = normalize(vec3(n.y, -n.x, 0.0));
			vec3 detail = mat3(tangent, cross(n, tangent), n) * shaded.tangent_normal;
			NORMAL = normalize(chart_normal_matrix * (dot(detail, detail) > 0.00001 ? detail : n));
		}
		if (landscape_palette) {
			// v9 samples its repeatable RGBA8 grain as data, then mixes RGB palette stops.
			float grain = texture(landscape_grain, (patch_offset + chart_uv * width) * 0.32).r;
			vec3 moss = mix(vec3(0.18, 0.30, 0.13), vec3(0.52, 0.66, 0.28), grain);
			vec3 dirt = mix(vec3(0.24, 0.20, 0.12), vec3(0.48, 0.39, 0.22), grain);
			vec3 ground = mix(dirt, moss, 1.0 - smoothstep(0.20, 0.68, slope));
			float shore = 1.0 - smoothstep(0.06, 0.65, abs(jet.x - shoreline_height));
			vec3 pigment = mix(ground, vec3(0.62, 0.50, 0.30) * (0.75 + 0.35 * grain), 0.85 * shore);
			ALBEDO = OUTPUT_IS_SRGB ? pigment : surface_srgb_to_linear(pigment);
			SPECULAR = 0.0;
		}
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
			float error = abs(terrain_position(coefficients, chart_uv, width).y - carrier_height);
			diagnostic = mix(diagnostic, vec3(1.0, 0.15, 0.05), clamp(error / (0.01 * width), 0.0, 1.0));
		} else if (seam_diagnostic == 3) {
			vec4 distance_to_edge = vec4(chart_uv.x, 1.0-chart_uv.x, chart_uv.y, 1.0-chart_uv.y);
			vec4 mark = 1.0 - smoothstep(vec4(0.0), max(fwidth(distance_to_edge) * 2.0, vec4(0.0001)), distance_to_edge);
			float edge = max(max(mark.x, mark.y), max(mark.z, mark.w));
			diagnostic = mix(diagnostic, vec3(0.15, 0.9, 0.45), edge);
			vec4 coordinated = mark * vec4(greaterThan(seam_edges, ivec4(0)));
			float stitched = max(max(coordinated.x, coordinated.y), max(coordinated.z, coordinated.w));
			diagnostic = mix(diagnostic, vec3(1.0, 0.55, 0.05), stitched);
			float error = abs(terrain_position(coefficients, chart_uv, width).y - carrier_height);
			diagnostic = mix(diagnostic, vec3(1.0, 0.05, 0.05), edge * clamp(error / (0.002 * width), 0.0, 1.0));
		}
		ALBEDO = vec3(0.0);
		EMISSION = diagnostic;
	}
	if (normal_view || coverage_view) {
		ALBEDO = vec3(0.0);
		EMISSION = coverage_view ? vec3(1.0) : normalize(local_normal) * 0.5 + 0.5;
	}
	#ifdef TERRAIN_FILTERED
		filtered_specular = SPECULAR;
		filtered_factor = normal_view || coverage_view || seam_diagnostic != 0 ? vec3(1.0) : receiver_filter();
	#elif !defined(TERRAIN_REFLECTION)
		if (!normal_view && !coverage_view && seam_diagnostic == 0) {
			EMISSION += projected_bed_light();
		}
	#endif
}
