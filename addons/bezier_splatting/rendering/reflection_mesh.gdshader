shader_type spatial;

uniform vec4 clip_plane;
uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset;
uniform float roughness = 1.0;
uniform float metallic;
uniform bool unshaded_source;
varying float clip_distance;

void vertex() {
	clip_distance = dot(MODEL_MATRIX * vec4(VERTEX, 1.0), clip_plane);
}

void fragment() {
	if (clip_distance < 0.0) {
		discard;
	}
	vec3 base = base_color.rgb * texture(base_texture, UV * uv_scale + uv_offset).rgb;
	ALBEDO = unshaded_source ? vec3(0.0) : base;
	EMISSION = unshaded_source ? base : vec3(0.0);
	ROUGHNESS = roughness;
	METALLIC = metallic;
}
