shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D scene_color : hint_screen_texture, repeat_disable, filter_linear;
uniform bool validate_depth = false;

void fragment() {
	float raw_depth = texture(scene_depth, SCREEN_UV).r;
	vec3 ndc;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ndc = vec3(SCREEN_UV, raw_depth) * 2.0 - 1.0;
#else
	ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	float thickness = max(0.0, -view.z / view.w + VERTEX.z);
	vec3 background = texture(scene_color, SCREEN_UV).rgb;
	ALBEDO = mix(background, vec3(0.03, 0.40, 0.72), 0.32 + min(thickness, 2.0) * 0.14);
	ALPHA = 0.85;
	if (validate_depth) {
		bool valid = raw_depth > 0.00001 && raw_depth <= 1.0 && thickness > 0.002;
		ALBEDO = valid ? vec3(1.0, 0.0, 1.0) : vec3(0.0);
		ALPHA = 1.0;
	}
}
