// Opaque receivers are the active viewport's immutable pre-transparent
// snapshots. Depth uses nearest sampling and the same texel as scene color.
uniform sampler2D opaque_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D opaque_color : hint_screen_texture, filter_nearest, repeat_disable;
uniform mat4 world_to_water;
uniform vec4 water_extent; // min X/Z, max X/Z
uniform vec4 water_color : source_color = vec4(0.12, 0.36, 0.40, 1.0);
uniform vec4 reflection_fallback : source_color = vec4(0.59, 0.75, 0.79, 1.0);
uniform vec3 absorption = vec3(0.20, 0.07, 0.045);
uniform float refraction_amount = 1.0;
uniform bool tint_enabled = true;
uniform sampler2D planar_reflection : source_color, filter_linear, repeat_disable;
uniform bool reflection_available = false;
uniform mat4 reflection_from_world;
uniform mat4 water_to_world;
uniform float reflection_distortion = 1.0;
uniform vec3 optical_sun;

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
#define WATER_OPENGL_DEPTH
#endif
#include "res://addons/bezier_splatting/rendering/water_optical_kernel.gdshaderinc"

void fragment() {
	ALBEDO = water_optical_color(point, VERTEX, VIEW, normal_matrix,
		SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, mat3(VIEW_MATRIX));
	ALPHA = 1.0;
}
