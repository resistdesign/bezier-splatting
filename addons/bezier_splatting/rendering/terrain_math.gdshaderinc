
// Scalar specialization. Coordinate units remain local to the chart.
vec3 terrain_normal(vec4 jet, float width) {
	return vec3(-jet.y / width, 1.0, -jet.z / width);
}

vec3 terrain_position(mat4 heights, vec2 uv, float width) {
	return vec3(uv.x * width, bezier_jet0(heights, uv).x, uv.y * width);
}

vec3 terrain_carrier(mat4 heights, vec2 center, vec2 uv, float width) {
	vec4 jet = bezier_jet0(heights, center);
	float height = jet.x + dot(jet.yz, uv - center);
	if (uv.x <= 0.0 || uv.x >= 1.0 || uv.y <= 0.0 || uv.y >= 1.0) {
		height = bezier_jet0(heights, uv).x;
	}
	return vec3(uv.x * width, height, uv.y * width);
}
