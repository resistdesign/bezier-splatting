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

vec3 reconstruct_view(vec2 uv, float raw_depth, mat4 inverse_projection) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, raw_depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, raw_depth);
#endif
	vec4 homogeneous = inverse_projection * vec4(ndc, 1.0);
	return homogeneous.xyz / homogeneous.w;
}

vec2 depth_texel_center(vec2 uv) {
	vec2 size = vec2(textureSize(opaque_depth, 0));
	return (clamp(floor(uv * size), vec2(0.0), size - 1.0) + 0.5) / size;
}

bool receiver(vec2 uv, mat4 inverse_projection, out vec3 p, out vec3 lit) {
	vec2 center = depth_texel_center(uv);
	float raw = texture(opaque_depth, center).r;
	p = vec3(0.0);
	lit = texture(opaque_color, center).rgb;
	if (raw <= 0.0000001 || raw > 1.0) {
		return false; // reverse-Z clear depth (sky)
	}
	p = reconstruct_view(center, raw, inverse_projection);
	return true;
}

vec3 local_position(vec3 view_position, mat4 inverse_view) {
	return (world_to_water * inverse_view * vec4(view_position, 1.0)).xyz;
}

bool valid_refraction(vec3 p, vec3 surface, mat4 inverse_view, bool from_below,
		out vec3 local, out float height) {
	// The displaced screen ray must still hit a receiver behind the interface.
	if (p.z >= surface.z - 0.002) {
		return false;
	}
	local = local_position(p, inverse_view);
	if (any(lessThan(local.xz, water_extent.xy)) || any(greaterThan(local.xz, water_extent.zw))) {
		return false;
	}
	height = water_jet(local.xz).x;
	return from_below ? local.y >= height - 0.025 : local.y <= height + 0.025;
}

void fragment() {
	vec3 jet = water_jet(point);
	vec3 normal = normalize(normal_matrix * vec3(-jet.y, 1.0, -jet.z));
	// Orthographic rays are parallel; perspective rays point toward the camera.
	vec3 eye = VIEW;
	bool from_below = dot(normal, eye) < 0.0;
	if (from_below) {
		normal = -normal;
	}
	float fresnel = 0.06 + 0.90 * pow(1.0 - clamp(dot(normal, eye), 0.0, 1.0), 5.0);
	vec3 p;
	vec3 lit;
	bool has_receiver = receiver(SCREEN_UV, INV_PROJECTION_MATRIX, p, lit);
	vec3 transmitted = from_below && !has_receiver ? lit : water_color.rgb;
	// Native depth tests already reject nearer opaque geometry. At resolved
	// MSAA/scale boundaries, preserve the sampled foreground instead of tinting it.
	if (has_receiver && p.z > VERTEX.z + 0.002) {
		ALBEDO = lit;
	} else {
		if (has_receiver) {
			vec3 local = local_position(p, INV_VIEW_MATRIX);
			float thickness = max(0.0, (from_below ? local.y - jet.x : jet.x - local.y));
			// v9 defines distortion in source X/Z, with upward image V.
			vec2 slope = jet.yz * vec2(1.0, -1.0);
			vec2 shift = slope * (0.012 * refraction_amount * smoothstep(0.03, 0.7, thickness));
			vec2 shifted = SCREEN_UV + shift;
			vec3 candidate;
			vec3 candidate_color;
			vec3 candidate_local;
			float candidate_height;
			bool refracted = refraction_amount > 0.0 && all(greaterThanEqual(shifted, vec2(0.0))) &&
					all(lessThanEqual(shifted, vec2(1.0))) &&
					receiver(shifted, INV_PROJECTION_MATRIX, candidate, candidate_color) &&
					valid_refraction(candidate, VERTEX, INV_VIEW_MATRIX, from_below, candidate_local, candidate_height);
			if (refracted) {
				p = candidate;
				lit = candidate_color;
				local = candidate_local;
			}
			float wet_path = 0.0;
			if (tint_enabled && !from_below && all(greaterThanEqual(local.xz, water_extent.xy)) &&
					all(lessThanEqual(local.xz, water_extent.zw))) {
				float receiver_height = refracted ? candidate_height : water_jet(local.xz).x;
				float wet = smoothstep(0.0, 0.025, receiver_height - local.y);
				wet_path = clamp(length(p - VERTEX), 0.0, 12.0) * wet;
			}
			// Surface-only underwater view: above-interface receivers have no
			// submerged receiver path. Eye-side volumetric fog is a later slice.
			vec3 transmission = exp(-wet_path * absorption);
			transmitted = mix(water_color.rgb, lit, transmission);
		}
		vec3 reflected = reflection_fallback.rgb;
		if (reflection_available && !from_below) {
			vec4 projected = reflection_from_world * water_to_world * vec4(point.x, water_level, point.y, 1.0);
			if (projected.w > 0.00001) {
				vec2 uv = projected.xy / projected.w * vec2(0.5, -0.5) + 0.5;
			uv += jet.yz * vec2(1.0, -1.0) * (0.008 * reflection_distortion);
				vec2 edge = min(uv, 1.0 - uv);
				float coverage = smoothstep(0.0, 0.02, min(edge.x, edge.y));
				reflected = mix(reflected, texture(planar_reflection, uv).rgb, coverage);
			}
		}
		vec3 composed = mix(transmitted, reflected, fresnel);
		if (dot(optical_sun, optical_sun) > 0.5) {
			vec3 sun_view = normalize(mat3(VIEW_MATRIX) * optical_sun);
			composed += vec3(1.0, 0.88, 0.59) * (0.12 * pow(max(dot(reflect(-sun_view, normal), eye), 0.0), 100.0));
		}
		ALBEDO = composed;
	}
	// Write composed color exactly once at the surviving surface, with no
	// blending of the already sampled opaque color and no shader depth writes.
	ALPHA = 1.0;
}
