#include "res://addons/bezier_splatting/rendering/water_wave.gdshaderinc"

uniform sampler2D receiver_height : filter_linear, repeat_disable;
uniform vec4 receiver_rect; // source X/Z origin and size
uniform vec2 receiver_range; // minimum and span
uniform vec2 receiver_sample_scale;
uniform float receiver_sample_bias;
uniform bool packed_receiver;
uniform vec4 water_rect; // source X/Z origin and size
uniform vec3 toward_sun;
uniform float trace_limit;
uniform bool entry_shadows = true;

vec2 receiver_uv(vec2 q) {
	return (q - receiver_rect.xy) * receiver_sample_scale + receiver_sample_bias;
}

float receiver_y_uv(vec2 uv) {
	vec2 sample_value = textureLod(receiver_height, uv, 0.0).rg;
	float normalized = packed_receiver ? dot(sample_value, vec2(256.0 / 257.0, 1.0 / 257.0)) : sample_value.r;
	return receiver_range.x + normalized * receiver_range.y;
}

float receiver_y(vec2 q) {
	return receiver_y_uv(receiver_uv(q));
}

bool within(vec2 q, vec4 bounds) {
	return all(greaterThanEqual(q, bounds.xy)) && all(lessThanEqual(q, bounds.xy + bounds.zw));
}

float exit_distance(vec2 origin, vec2 direction, vec4 bounds) {
	vec2 edge = mix(bounds.xy, bounds.xy + bounds.zw, step(vec2(0.0), direction));
	vec2 remaining = abs(edge - origin) / max(abs(direction), vec2(0.000001));
	if (abs(direction.x) < 0.000001) {
		remaining.x = trace_limit;
	}
	if (abs(direction.y) < 0.000001) {
		remaining.y = trace_limit;
	}
	return min(remaining.x, remaining.y);
}

bool sun_visible(vec3 entry, vec2 entry_uv) {
	float height_exit = (receiver_range.x + receiver_range.y - entry.y + 0.003) / toward_sun.y;
	float end = min(min(height_exit, trace_limit), exit_distance(entry.xz, toward_sun.xz, receiver_rect));
	if (!entry_shadows || end <= 0.0) {
		return true;
	}
	vec2 direction_uv = toward_sun.xz * receiver_sample_scale;
	for (int i = 1; i <= 32; i++) {
		float t = end * float(i) / 32.0;
		if (receiver_y_uv(entry_uv + direction_uv * t) > entry.y + toward_sun.y * t + 0.003) {
			return false;
		}
	}
	return true;
}

bool light_receiver(vec2 q, out vec3 hit, out float flux) {
	hit = vec3(0.0);
	flux = 0.0;
	if (!within(q, receiver_rect) || !within(q, water_rect) || toward_sun.y <= 0.04) {
		return false;
	}
	vec3 jet = water_jet(q);
	vec3 entry = vec3(q.x, jet.x, q.y);
	vec3 normal = normalize(vec3(-jet.y, 1.0, -jet.z));
	float incidence = dot(normal, toward_sun);
	vec2 entry_uv = receiver_uv(q);
	if (entry.y <= receiver_y_uv(entry_uv) || incidence <= 0.0 || !sun_visible(entry, entry_uv)) {
		return false;
	}
	vec3 ray = refract(-toward_sun, normal, 0.75019);
	if (ray.y >= -0.05) {
		return false;
	}
	float floor_exit = (entry.y - receiver_range.x + 0.003) / -ray.y;
	float end = min(min(floor_exit, trace_limit), min(exit_distance(q, ray.xz, receiver_rect),
		exit_distance(q, ray.xz, water_rect)));
	if (end <= 0.0) {
		return false;
	}
	float low = 0.0;
	float high = 0.0;
	vec2 ray_uv = ray.xz * receiver_sample_scale;
	for (int i = 1; i <= 48; i++) {
		float t = end * float(i) / 48.0;
		if (entry.y + ray.y * t <= receiver_y_uv(entry_uv + ray_uv * t)) {
			high = t;
			break;
		}
		low = t;
	}
	if (high == 0.0) {
		return false;
	}
	for (int i = 0; i < 7; i++) {
		float t = (low + high) * 0.5;
		if (entry.y + ray.y * t > receiver_y_uv(entry_uv + ray_uv * t)) {
			low = t;
		} else {
			high = t;
		}
	}
	hit = entry + ray * ((low + high) * 0.5);
	if (!within(hit.xz, receiver_rect) || !within(hit.xz, water_rect) ||
			receiver_y(hit.xz) >= water_jet(hit.xz).x) {
		return false;
	}
	// Normalize to the horizontal incident flux through flat water at this sun elevation.
	float transmission = 1.0 - pow(1.0 - clamp(incidence, 0.0, 1.0), 5.0);
	float flat_transmission = 1.0 - pow(1.0 - toward_sun.y, 5.0);
	flux = clamp(incidence / (normal.y * toward_sun.y), 0.0, 2.0) * transmission / flat_transmission;
	return true;
}
