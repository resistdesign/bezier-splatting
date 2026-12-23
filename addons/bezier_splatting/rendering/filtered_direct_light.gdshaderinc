// This adapter changes only the chosen native directional light. The
// renderer continues to own depth, ambient, fog and native shadow visibility.
uniform vec3 filtered_sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 filtered_absorption = vec3(0.40, 0.15, 0.09);
uniform float filtered_world_scale = 1.0;
uniform bool filtered_tint = true;
uniform bool filtered_concentration = true;
uniform bool filtered_depletion = true;
varying vec3 filtered_factor;
varying float filtered_specular;

#ifdef BEZIER_MESH_SHADOW_BRIDGE
#include "res://addons/bezier_splatting/rendering/v9_light/visibility.gdshaderinc"
uniform bool reference_shadow_enabled = false;
uniform sampler2D reference_shadow_depth : filter_nearest, repeat_disable;
uniform mat4 reference_shadow_projection;
uniform float reference_shadow_bias;
uniform mat4 reference_shadow_to_source;
uniform vec3 reference_shadow_sun_direction = vec3(0.0, 1.0, 0.0);
varying float static_terrain_visibility;

float static_terrain_shadow(vec3 receiver_normal) {
	if (!reference_shadow_enabled) {
		return 1.0;
	}
	vec3 local = (reference_shadow_to_source * vec4(projected_position, 1.0)).xyz;
	vec3 local_normal = normalize(mat3(reference_shadow_to_source) * receiver_normal);
	vec3 sun = normalize(mat3(reference_shadow_to_source) * reference_shadow_sun_direction);
	// The native light callback already includes the native dynamic mesh atlas.
	return v9_shadow_visibility(reference_shadow_depth, reference_shadow_depth,
			reference_shadow_projection, local, local_normal, sun, reference_shadow_bias, false);
}
#endif

vec3 receiver_filter() {
	if (!projected_light_enabled) {
		return vec3(1.0);
	}
	vec3 local = (projected_to_source * vec4(projected_position, 1.0)).xyz;
	if (local.y > water_level + wave_height_bound || any(lessThan(local.xz, projected_extent.xy)) ||
			any(greaterThan(local.xz, projected_extent.zw))) {
		return vec3(1.0);
	}
	float submersion = water_height(local.xz) - local.y;
	if (submersion <= 0.0) {
		return vec3(1.0);
	}
	#ifdef TERRAIN_V9
		// The reference applies the receiver factor at the displaced interface.
		float wet = 1.0;
	#else
		float wet = smoothstep(0.0, 0.05, submersion * filtered_world_scale);
	#endif
	float redistribution = 1.0;
	if (filtered_concentration || filtered_depletion) {
		vec2 uv = (local.xz - projected_region.xy) / projected_region.zw;
		vec2 edge = min(uv, 1.0 - uv);
		vec2 start = projected_region.xy;
		vec2 end = start + projected_region.zw;
		bool full_body = all(lessThanEqual(start, projected_extent.xy)) && all(greaterThanEqual(end, projected_extent.zw));
		#ifdef TERRAIN_V9
			float coverage = full_body ? 1.0 : 1.0 - smoothstep(0.72, 0.98,
				max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2.0);
			if (any(lessThan(edge, vec2(0.0)))) {
				coverage = 0.0;
			}
		#else
			float coverage = full_body ? 1.0 : smoothstep(0.01, 0.14, min(edge.x, edge.y));
		#endif
		if (coverage > 0.0) {
			float flux = clamp(texture(projected_irradiance, uv).r * projected_decode, 0.0, 5.0);
			float gain = filtered_concentration ? max(flux - 1.0, 0.0) * projected_strength : 0.0;
			float loss = filtered_depletion ? max(1.0 - flux, 0.0) * projected_strength : 0.0;
			redistribution = mix(1.0, clamp(1.0 + gain - loss, 0.0, 5.0), coverage);
		}
	}
	vec3 sunlight = filtered_tint ? exp(-filtered_absorption * min(submersion * filtered_world_scale, 64.0)) : vec3(1.0);
	return mix(vec3(1.0), sunlight * redistribution, wet);
}

float fresnel_power(float cosine) {
	float edge = 1.0 - clamp(cosine, 0.0, 1.0);
	return edge * edge * edge * edge * edge;
}

void light() {
	vec3 multiplier = vec3(1.0);
	if (LIGHT_IS_DIRECTIONAL &&
			dot(normalize(mat3(INV_VIEW_MATRIX) * LIGHT), filtered_sun_direction) > 0.99999) {
		multiplier = filtered_factor;
	}
	#ifdef BEZIER_MESH_SHADOW_BRIDGE
	if (LIGHT_IS_DIRECTIONAL && dot(normalize(mat3(INV_VIEW_MATRIX) * LIGHT), reference_shadow_sun_direction) > 0.99999) {
		multiplier *= static_terrain_visibility;
	}
	#endif
	vec3 illumination = LIGHT_COLOR * ATTENUATION * multiplier;
	// Compatibility's native area-light branch lacks the directional flag.
	// Leaving its area-light callback unused preserves the engine's LTC path.
	#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
		if (LIGHT_IS_AREA) {
			DIFFUSE_LIGHT += LIGHT_AREA_DIFFUSE_MULTIPLIER * illumination;
			SPECULAR_LIGHT += LIGHT_AREA_SPECULAR_MULTIPLIER * illumination * SPECULAR_AMOUNT;
		} else
	#endif
	{
		float nl = max(dot(NORMAL, LIGHT), 0.0);
		if (nl > 0.0) {
			vec3 halfway = normalize(LIGHT + VIEW + vec3(0.000001));
			float nv = max(dot(NORMAL, VIEW), 0.0001);
			float nh = max(dot(NORMAL, halfway), 0.0);
			float lh = max(dot(LIGHT, halfway), 0.0);
			// Burley diffuse and Schlick Fresnel with a GGX microfacet lobe.
			float grazing = 0.5 + 2.0 * ROUGHNESS * lh * lh;
			float diffuse = mix(1.0, grazing, fresnel_power(nl)) * mix(1.0, grazing, fresnel_power(nv));
			DIFFUSE_LIGHT += illumination * (nl * diffuse / PI);
			float alpha = max(ROUGHNESS * ROUGHNESS, 0.01);
			float alpha_squared = alpha * alpha;
			float denominator = nh * nh * (alpha_squared - 1.0) + 1.0;
			float distribution = alpha_squared / (PI * denominator * denominator);
			float smith_view = nl * sqrt(nv * nv * (1.0 - alpha_squared) + alpha_squared);
			float smith_light = nv * sqrt(nl * nl * (1.0 - alpha_squared) + alpha_squared);
			float visibility = 0.5 / max(smith_view + smith_light, 0.0001);
			vec3 f0 = mix(vec3(0.16 * filtered_specular * filtered_specular), ALBEDO, METALLIC);
			vec3 fresnel = mix(f0, vec3(1.0), fresnel_power(lh));
			SPECULAR_LIGHT += illumination * (nl * distribution * visibility * SPECULAR_AMOUNT) * fresnel;
		}
	}
}
