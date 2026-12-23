// Frozen v9 four-corner carrier with a Horner jet evaluated in chart space.
vec3 tangent_point(mat4 rows, int density, int index, out vec2 uv, out vec4 corner_jet) {
	int vertex = index % 4;
	int cell = index / 4;
	vec2 center = (vec2(cell % density, cell / density) + 0.5) / float(density);
	vec2 foot = vec2(vertex % 2, vertex / 2) * 2.0 - 1.0;
	uv = clamp(center + foot * 0.8 / float(density), vec2(0.0), vec2(1.0));
	vec4 jet = terrain_power_jet(rows, center);
	float height = jet.x + dot(jet.yz, uv - center);
	corner_jet = terrain_power_jet(rows, uv);
	if (any(lessThanEqual(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
		height = corner_jet.x;
	}
	return vec3(uv.x, height, uv.y);
}
