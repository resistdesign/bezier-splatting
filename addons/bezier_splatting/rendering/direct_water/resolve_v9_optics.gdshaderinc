// World Explorer v9 sampleFloor / shadeWater. The scene buffers use Godot
// reverse-Z and linear color. The native right-handed mirror camera flips V.
bool v9_floor(vec2 uv, bool check_surface, out vec3 point, out vec3 lit) {
	vec2 size = vec2(textureSize(opaque_depth, 0));
	uv = clamp(uv, 0.5 / size, 1.0 - 0.5 / size);
	ivec2 pixel = ivec2(floor(uv * size));
	float depth = texelFetch(opaque_depth, pixel, 0).r;
	point = vec3(0.0);
	lit = vec3(0.0);
	if (depth <= 0.000001) {
		return false;
	}
	vec2 center = (vec2(pixel) + 0.5) / size;
	point = reconstruct_view(center, depth, water.inverse_projection);
	if (check_surface) {
		vec3 local = local_position(point, water.inverse_view);
		float surface = water_level;
		if (abs(local.y - water_level) < 0.064 * wave_amplitude + 0.025) {
			surface = water_height(local.xz);
		}
		if (local.y > surface + 0.025) {
			return false;
		}
	}
	lit = check_surface ? texture(opaque_color, uv).rgb : texelFetch(opaque_color, pixel, 0).rgb;
	return true;
}

vec3 v9_shade_water(vec3 surface, vec3 local, vec3 eye, vec2 uv) {
	vec2 slope = water_jet(local.xz).yz;
	vec3 normal = normalize(mat3(water.normal_to_view) * vec3(-slope.x, 1.0, -slope.y));
	float fresnel = 0.06 + 0.90 * pow(1.0 - max(0.0, dot(eye, normal)), 5.0);
	vec2 mirror_uv = vec2(uv.x, 1.0 - uv.y) + slope * (0.008 * reflection_distortion);
	vec3 reflected = reflection_available ?
		texture(planar_reflection, clamp(mirror_uv, vec2(0.002), vec2(0.998))).rgb : reflection_fallback.rgb;
	vec3 transmitted = water_color.rgb;
	vec3 floor_point;
	vec3 lit;
	if (v9_floor(uv, false, floor_point, lit)) {
		float thickness = max(0.0, local.y - local_position(floor_point, water.inverse_view).y);
		if (refraction_amount > 0.0) {
			vec2 shift = slope * vec2(1.0, -1.0) * (0.012 * refraction_amount * smoothstep(0.03, 0.7, thickness));
			vec3 refracted;
			vec3 refracted_color;
			if (v9_floor(uv + shift, true, refracted, refracted_color)) {
				floor_point = refracted;
				lit = refracted_color;
			}
		}
		float distance_to_floor = clamp(length(floor_point - surface), 0.0, 12.0);
		vec3 throughput = tint_enabled ? exp(-distance_to_floor * absorption) * 0.94 : vec3(1.0);
		transmitted = mix(water_color.rgb, lit, throughput);
	}
	vec3 color = mix(transmitted, reflected, fresnel);
	if (dot(optical_sun, optical_sun) > 0.5) {
		vec3 sun_view = normalize(transpose(mat3(water.inverse_view)) * optical_sun);
		color += vec3(1.0, 0.88, 0.59) * pow(max(dot(reflect(-sun_view, normal), eye), 0.0), 100.0) * 0.12;
	}
	return color;
}
