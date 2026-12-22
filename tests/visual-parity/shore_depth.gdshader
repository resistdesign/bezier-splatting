shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never;
#include "res://addons/bezier_splatting/rendering/water_wave.gdshaderinc"

uniform sampler2D opaque_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform bool coverage_only = false;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float raw = texture(opaque_depth, SCREEN_UV).r;
	ALBEDO = vec3(0.0);
	if (raw > 0.0000001) {
		if (coverage_only) {
			ALBEDO = vec3(1.0);
		} else {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		vec3 ndc = vec3(SCREEN_UV, raw) * 2.0 - 1.0;
#else
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw);
#endif
		vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		vec3 world = (INV_VIEW_MATRIX * vec4(view.xyz/view.w, 1.0)).xyz;
		float delta = water_jet(world.xz).x - world.y;
		ALBEDO = delta > 0.0 ? vec3(0.0,1.0,0.0) : vec3(1.0,0.0,0.0);
		}
	}
	ALPHA = 1.0;
}
