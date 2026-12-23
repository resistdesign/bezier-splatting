// One invocation per frozen v9 ray. The deposition pass reuses this result.
layout(local_size_x=8, local_size_y=8) in;
layout(set=0, binding=1) uniform sampler2D terrain_height;
layout(set=0, binding=2) uniform sampler2D shadow_map;
layout(set=0, binding=4) uniform sampler2D moving_shadow_map;
layout(set=0, binding=3, std430) writeonly buffer Payload {
	vec4 results[];
} rays;

bool in_domain(vec2 q) {
	return all(greaterThanEqual(q, params.terrain.xy))
		&& all(lessThanEqual(q, params.terrain.xy + params.terrain.z));
}

float floor_height(vec2 q) {
	vec2 size = vec2(textureSize(terrain_height, 0));
	vec2 uv = ((q - params.terrain.xy) / params.terrain.z * (size - 1.0) + 0.5) / size;
	float t = dot(textureLod(terrain_height, uv, 0.0).rg, vec2(65280.0 / 65535.0, 255.0 / 65535.0));
	return mix(params.range.x, params.range.y, t);
}

bool entry_visible(vec3 entry) {
	if (params.range.w < 0.5) {
		return true;
	}
	vec4 p = params.light_projection * vec4(entry, 1.0);
	vec3 q = vec3(p.xy / p.w * 0.5 + 0.5, p.z / p.w);
	if (any(lessThan(q, vec3(0.0))) || any(greaterThan(q, vec3(1.0)))) {
		return true;
	}
	float closest = textureLod(shadow_map, q.xy, 0.0).r;
	if (params.sampling.z > 0.5) {
		closest = min(closest, textureLod(moving_shadow_map, q.xy, 0.0).r);
	}
	return q.z - params.range.z <= closest;
}

void main() {
	int side = int(params.wave.w);
	ivec2 grid = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(grid, ivec2(side)))) {
		return;
	}
	int index = grid.y * side + grid.x;
	rays.results[index] = vec4(2.0, 2.0, 0.0, 0.0);
	vec2 q = params.region.xy + ((vec2(grid) + 0.5) / float(side) * 2.0 - 1.0) * params.region.z;
	if (!in_domain(q)) {
		return;
	}
	float ground = floor_height(q);
	float amplitude = 0.064 * wave_amplitude;
	if (ground >= water_level + amplitude) {
		return;
	}
	vec3 jet = water_jet(q);
	vec3 normal = normalize(vec3(-jet.y, 1.0, -jet.z));
	vec3 entry = vec3(q.x, jet.x, q.y);
	vec3 sun = params.solar.xyz;
	float incidence = dot(normal, sun);
	if (incidence <= 0.0 || entry.y <= ground || !entry_visible(entry)) {
		return;
	}
	vec3 ray = refract(-sun, normal, 0.75019);
	if (ray.y >= -0.05) {
		return;
	}
	float end = max(0.001, (entry.y - params.range.x + 0.02) / -ray.y);
	float low = 0.0;
	float high = 0.0;
	for (int i = 1; i <= 10; i++) {
		float t = end * float(i) / 10.0;
		vec3 p = entry + ray * t;
		if (!in_domain(p.xz)) {
			break;
		}
		if (p.y <= floor_height(p.xz)) {
			high = t;
			break;
		}
		low = t;
	}
	if (high == 0.0) {
		return;
	}
	for (int i = 0; i < 5; i++) {
		float t = (low + high) * 0.5;
		vec3 p = entry + ray * t;
		if (p.y > floor_height(p.xz)) {
			low = t;
		} else {
			high = t;
		}
	}
	vec3 receiver = entry + ray * ((low + high) * 0.5);
	float receiver_y = floor_height(receiver.xz);
	float surface = water_level;
	if (abs(receiver_y - water_level) < amplitude + 0.025) {
		surface = water_height(receiver.xz);
	}
	if (receiver_y > surface + 0.025) {
		return;
	}
	float fresnel = 0.02 + 0.98 * pow(1.0 - incidence, 5.0);
	float flux = params.sampling.x * clamp(incidence / (normal.y * sun.y), 0.0, 2.0) * (1.0 - fresnel) / 0.98;
	rays.results[index] = vec4((receiver.xz - params.region.xy) / params.region.z, flux, 0.0);
}
