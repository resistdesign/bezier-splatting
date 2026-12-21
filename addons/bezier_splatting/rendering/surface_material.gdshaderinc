// Shared opaque surface sampling. Terrain's weights and coordinate frame are
// supplied by the caller. XYZ charts can provide their own UV and tangents.
vec3 surface_srgb_to_linear(vec3 color) {
	return mix(color / 12.92, pow((color + 0.055) / 1.055, vec3(2.4)),
		step(vec3(0.04045), color));
}

vec3 surface_linear_to_srgb(vec3 color) {
	return mix(color * 12.92, 1.055 * pow(color, vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), color));
}

float surface_hash(vec2 point) {
	vec3 key = fract(vec3(point.xyx) * 0.1031);
	key += dot(key, key.yzx + 33.33);
	return fract((key.x + key.y) * key.z);
}

float surface_noise(vec2 coordinate) {
	vec2 origin = floor(coordinate), local = fract(coordinate);
	vec2 t = local * local * (3.0 - 2.0 * local);
	return mix(mix(surface_hash(origin), surface_hash(origin + vec2(1, 0)), t.x),
		mix(surface_hash(origin + vec2(0, 1)), surface_hash(origin + 1.0), t.x), t.y);
}

float surface_filtered_noise(vec2 coordinate) {
	float footprint = max(length(dFdx(coordinate)), length(dFdy(coordinate)));
	return mix(surface_noise(coordinate), 0.5, smoothstep(0.3, 1.0, footprint));
}

struct SurfaceSample {
	vec3 color;
	vec3 tangent_normal;
	float rough;
	float metal;
	float specular;
};

SurfaceSample surface_sample(vec2 uv, vec2 metres, vec3 tint, vec4 parameters, vec3 flags,
		sampler2D albedo_map, sampler2D normal_map, bool srgb) {
	SurfaceSample sample_value;
	vec3 texel = flags.y > 0.5 ? texture(albedo_map, uv).rgb : vec3(1.0);
	sample_value.color = srgb ? surface_srgb_to_linear(tint) * surface_srgb_to_linear(texel) : tint * texel;
	if (flags.x > 0.0) {
		float grain = 0.72 * surface_filtered_noise(metres * 1.17)
			+ 0.28 * surface_filtered_noise(metres * 13.2 + vec2(17.0, 3.0));
		sample_value.color *= mix(1.0, 0.60 + 0.8 * grain, flags.x);
	}
	vec2 offset = flags.z > 0.5 ? (texture(normal_map, uv).rg * 2.0 - 1.0) * parameters.w : vec2(0.0);
	offset /= max(1.0, length(offset));
	sample_value.tangent_normal = vec3(offset, sqrt(max(0.0, 1.0 - dot(offset, offset))));
	sample_value.rough = mix(parameters.x, max(parameters.x, 0.94), flags.x);
	sample_value.metal = parameters.y * (1.0 - flags.x);
	sample_value.specular = mix(0.5, 0.15, flags.x);
	return sample_value;
}

SurfaceSample surface_blend(SurfaceSample base, SurfaceSample top, float blend) {
	base.color = mix(base.color, top.color, blend);
	base.rough = mix(base.rough, top.rough, blend);
	base.metal = mix(base.metal, top.metal, blend);
	base.specular = mix(base.specular, top.specular, blend);
	base.tangent_normal = mix(base.tangent_normal, top.tangent_normal, blend);
	return base;
}
