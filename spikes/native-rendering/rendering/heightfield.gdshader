shader_type spatial;
render_mode cull_disabled;

uniform vec4 z0;
uniform vec4 z1;
uniform vec4 z2;
uniform vec4 z3;
uniform float width = 5.0;
uniform int resolution = 40;
uniform bool splats = true;
uniform vec4 terrain_color : source_color = vec4(0.19, 0.66, 0.30, 1.0);

vec4 bernstein(float t) {
	float a = 1.0 - t;
	return vec4(a * a * a, 3.0 * t * a * a, 3.0 * t * t * a, t * t * t);
}

vec4 bernstein_derivative(float t) {
	float a = 1.0 - t;
	return 3.0 * vec4(-a * a, a * a - 2.0 * t * a, 2.0 * t * a - t * t, t * t);
}

void vertex() {
	vec2 xz = VERTEX.xz;
	if (splats) {
		ivec2 id = ivec2(INSTANCE_ID % resolution, INSTANCE_ID / resolution);
		xz = ((vec2(id) + 0.5) / float(resolution) - 0.5) * width;
	}
	vec2 uv = xz / width + 0.5;
	vec4 u = bernstein(uv.x);
	vec4 v = bernstein(uv.y);
	vec4 du = bernstein_derivative(uv.x);
	vec4 row_heights = vec4(dot(z0, u), dot(z1, u), dot(z2, u), dot(z3, u));
	vec4 row_derivatives = vec4(dot(z0, du), dot(z1, du), dot(z2, du), dot(z3, du));
	vec2 slope = vec2(dot(row_derivatives, v), dot(row_heights, bernstein_derivative(uv.y))) / width;
	float height = dot(row_heights, v);
	if (splats) {
		// Fit the quad to the tangent plane and clamp its footprint to the patch.
		// Reverse the quad's local Y when mapping it into Z to face upward.
		vec2 corner = clamp(xz + VERTEX.xy * vec2(1.0, -1.0) * width * 1.06 / float(resolution),
			vec2(-0.5 * width), vec2(0.5 * width));
		height += dot(slope, corner - xz);
		xz = corner;
	}
	VERTEX = vec3(xz.x, height, xz.y);
	NORMAL = normalize(vec3(-slope.x, 1.0, -slope.y));
}

void fragment() {
	ALBEDO = terrain_color.rgb;
	ROUGHNESS = 0.95;
}
