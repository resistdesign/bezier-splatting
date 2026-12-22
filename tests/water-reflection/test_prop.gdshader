shader_type spatial;
render_mode unshaded;
uniform vec4 marker : source_color = vec4(1.0);
void fragment() {
	ALBEDO = marker.rgb;
}
