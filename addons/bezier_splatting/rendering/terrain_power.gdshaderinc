// Frozen v9 fastSurface: each column stores the U polynomial for one V power.
vec4 terrain_power_jet(mat4 rows, vec2 uv) {
	float u = uv.x;
	float v = uv.y;
	vec4 row = ((rows[3] * v + rows[2]) * v + rows[1]) * v + rows[0];
	vec4 dv = (3.0 * rows[3] * v + 2.0 * rows[2]) * v + rows[1];
	return vec4(((row.w * u + row.z) * u + row.y) * u + row.x,
		(3.0 * row.w * u + 2.0 * row.z) * u + row.y,
		((dv.w * u + dv.z) * u + dv.y) * u + dv.x, 0.0);
}
