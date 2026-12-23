float v9_shadow_visibility(sampler2D static_depth, sampler2D moving_depth, mat4 light_projection,
		vec3 position, vec3 normal, vec3 sun, float bias_scale, bool has_moving) {
	vec4 clip = light_projection * vec4(position, 1.0);
	vec3 q = vec3(clip.xy / clip.w * 0.5 + 0.5, clip.z / clip.w);
	if (any(lessThan(q, vec3(0.0))) || any(greaterThan(q, vec3(1.0)))) {
		return 1.0;
	}
	float bias = max(0.0025, 0.005 * (1.0 - dot(normal, sun))) * bias_scale;
	vec2 step_uv = 1.0 / vec2(textureSize(static_depth, 0));
	float visibility = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 uv = q.xy + vec2(float(x), float(y)) * step_uv;
			float closest = textureLod(static_depth, uv, 0.0).r;
			if (has_moving) {
				closest = min(closest, textureLod(moving_depth, uv, 0.0).r);
			}
			visibility += q.z - bias <= closest ? 1.0 : 0.0;
		}
	}
	return visibility / 9.0;
}
