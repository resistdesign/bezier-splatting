shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never;
uniform sampler2D opaque : hint_screen_texture, filter_nearest, repeat_disable;
void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}
void fragment() {
	ALBEDO = texture(opaque, SCREEN_UV).rgb;
	ALPHA = 1.0;
}
