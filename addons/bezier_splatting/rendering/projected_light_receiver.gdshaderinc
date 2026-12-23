#include "res://addons/bezier_splatting/rendering/water_wave.gdshaderinc"

uniform bool projected_light_enabled = false;
uniform sampler2D projected_irradiance : filter_linear, repeat_disable;
uniform vec4 projected_region;
uniform vec4 projected_extent;
uniform mat4 projected_to_source;
uniform float projected_decode = 1.0;
uniform float projected_strength = 0.0;
varying vec3 projected_position;

vec3 projected_bed_light() {
	if (!projected_light_enabled) {
		return vec3(0.0);
	}
	vec3 local = (projected_to_source * vec4(projected_position, 1.0)).xyz;
	vec2 uv = (local.xz - projected_region.xy) / projected_region.zw;
	vec2 edge = min(uv, 1.0 - uv);
	float blend = smoothstep(0.0, 0.18, min(edge.x, edge.y));
	if (blend <= 0.0 || local.y > water_level + wave_height_bound || any(lessThan(local.xz, projected_extent.xy)) ||
			any(greaterThan(local.xz, projected_extent.zw))) {
		return vec3(0.0);
	}
	float submersion = water_height(local.xz) - local.y;
	float wet = smoothstep(0.0, 0.025, submersion);
	float flux = texture(projected_irradiance, uv).r * projected_decode;
	return vec3(1.0, 0.94, 0.74) * min(flux, 8.0) * projected_strength * blend * wet;
}
