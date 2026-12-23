
// Scalar specialization. Coordinate units remain local to the chart.
vec4 terrain_height_jet(mat4 rows, vec2 uv) {
	vec4 v = bezier_weights(uv.y);
	vec4 evaluated_rows = bezier_weights(uv.x) * rows;
	vec4 first_u_rows = bezier_first(uv.x) * rows;
	return vec4(dot(evaluated_rows, v), dot(first_u_rows, v),
		dot(evaluated_rows, bezier_first(uv.y)), 0.0);
}

vec3 terrain_normal(vec4 jet, float width) {
	return vec3(-jet.y / width, 1.0, -jet.z / width);
}

vec3 terrain_position(mat4 heights, vec2 uv, float width) {
	return vec3(uv.x * width, bezier_jet0(heights, uv).x, uv.y * width);
}

vec3 terrain_carrier(mat4 heights, vec2 center, vec2 uv, float width) {
	vec4 jet = terrain_height_jet(heights, center);
	float height = jet.x + dot(jet.yz, uv - center);
	if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0) {
		height = bezier_jet0(heights, uv).x;
	}
	return vec3(uv.x * width, height, uv.y * width);
}

float terrain_edge_coordinate(int corner, int resolution, int edge_segments) {
	int segments = edge_segments > 0 ? edge_segments : resolution;
	// Round to the shared lattice using integer arithmetic, including ties.
	int snapped = (2 * corner * segments + resolution) / (2 * resolution);
	return float(snapped) / float(segments);
}

vec2 terrain_joined_corner(ivec2 corner, int resolution, ivec4 edges) {
	vec2 uv = vec2(corner) / float(resolution);
	if (corner.x == 0 || corner.x == resolution) {
		uv.y = terrain_edge_coordinate(corner.y, resolution, corner.x == 0 ? edges.x : edges.y);
	}
	if (corner.y == 0 || corner.y == resolution) {
		uv.x = terrain_edge_coordinate(corner.x, resolution, corner.y == 0 ? edges.z : edges.w);
	}
	return uv;
}

float terrain_footprint_count(vec2 uv, int resolution, float radius) {
	vec2 relative = uv * float(resolution) - 0.5;
	vec2 first = max(ceil(relative - radius), vec2(0.0));
	vec2 last = min(floor(relative + radius), vec2(float(resolution - 1)));
	vec2 count = max(last - first + 1.0, vec2(0.0));
	return count.x * count.y;
}
