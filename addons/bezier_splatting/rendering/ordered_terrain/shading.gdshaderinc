layout(set=0, binding=3) uniform sampler2D shadow_map;
layout(set=0, binding=5) uniform sampler2D projected_light;
layout(set=0, binding=6) uniform sampler2D ground_map;
layout(set=0, binding=7) uniform sampler2D moving_shadow_map;
layout(location=0) in vec3 local_position;
layout(location=1) in vec3 local_normal;
layout(location=0) out vec4 color;
#ifndef MIRRORED_SPLATS
layout(early_fragment_tests) in;
#endif

vec3 srgb_to_linear(vec3 value) {
	return mix(value / 12.92, pow((value + 0.055) / 1.055, vec3(2.4)), greaterThan(value, vec3(0.04045)));
}

void main() {
	vec3 p = local_position;
	#ifdef MIRRORED_SPLATS
	if (dot(view.clip_plane, vec4(p, 1.0)) < 0.0) {
		discard;
	}
	#endif
	vec3 normal = normalize(local_normal);
	vec3 sun = params.solar.xyz;
	float grain = texture(ground_map, p.xz * 0.32).r;
	float grass = 1.0 - smoothstep(0.20, 0.68, 1.0 - normal.y);
	vec3 moss = mix(vec3(0.18, 0.30, 0.13), vec3(0.52, 0.66, 0.28), grain);
	vec3 dirt = mix(vec3(0.24, 0.20, 0.12), vec3(0.48, 0.39, 0.22), grain);
	float beach = 1.0 - smoothstep(0.06, 0.65, abs(p.y - water_level));
	vec3 albedo = mix(mix(dirt, moss, grass), vec3(0.62, 0.50, 0.30) * (0.75 + 0.35 * grain), beach * 0.85);
	float visibility = view.sun_color.w > 0.5 ?
			v9_shadow_visibility(shadow_map, moving_shadow_map, params.light_projection,
				p, normal, sun, params.range.z / 0.0025, params.sampling.z > 0.5) : 1.0;
	vec3 ambient = vec3(0.48);
	vec3 direct = view.sun_color.rgb * max(0.0, dot(normal, sun));
	float surface = water_level;
	if (view.style.x > 0.5 && abs(p.y - water_level) < 0.064 * wave_amplitude) {
		surface = water_height(p.xz);
	}
	if (view.style.x > 0.5 && p.y < surface) {
		vec2 uv = (p.xz - params.region.xy) / (2.0 * params.region.z) + 0.5;
		if ((view.style.y > 0.5 || view.style.z > 0.5) &&
				all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)))) {
			float flux = clamp(texture(projected_light, uv).r / 0.20, 0.0, 5.0);
			float gain = max(0.0, flux - 1.0) * view.absorption_strength.w * view.style.y;
			float loss = max(0.0, 1.0 - flux) * view.absorption_strength.w * view.style.z;
			float base = view.style.y > 0.5 && view.style.z > 0.5 ? 1.0 : visibility;
			float radius = max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2.0;
			float coverage = params.region.z >= params.terrain.z * 0.5 - 0.01 ? 1.0 : 1.0 - smoothstep(0.72, 0.98, radius);
			visibility = mix(visibility, clamp(base + gain - loss, 0.0, 5.0), coverage);
		}
		if (view.style.w > 0.5) {
			float submersion = surface - p.y;
			direct *= exp(-submersion * view.absorption_strength.rgb);
			ambient *= mix(vec3(1.0), vec3(0.58, 0.84, 0.90), 1.0 - exp(-submersion * 0.5));
		}
	}
	vec3 shaded = albedo * (ambient + direct * visibility);
	float fog = (1.0 - exp(-length(view.eye.xyz - p) * 0.011)) * 0.52;
	color = vec4(srgb_to_linear(mix(shaded, vec3(0.67, 0.76, 0.77), fog)), 1.0);
}
