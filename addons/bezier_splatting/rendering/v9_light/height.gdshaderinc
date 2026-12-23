layout(local_size_x=8, local_size_y=8) in;
layout(set=0, binding=2, rgba8) uniform writeonly image2D height_target;
vec4 bernstein(float t) {
	float s = 1.0 - t;
	return vec4(s*s*s, 3.0*t*s*s, 3.0*t*t*s, t*t*t);
}
void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(height_target);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	int side = int(params.solar.w);
	vec2 patch_position = vec2(pixel) * float(side) / vec2(size - 1);
	ivec2 chart = min(ivec2(patch_position), ivec2(side - 1));
	vec2 uv = patch_position - vec2(chart);
	mat4 controls = geometry.patches[chart.y * side + chart.x];
	float height = dot(bernstein(uv.x) * controls, bernstein(uv.y));
	int encoded = int(round(clamp((height - params.range.x) / (params.range.y - params.range.x), 0.0, 1.0) * 65535.0));
	imageStore(height_target, pixel, vec4(vec2(encoded >> 8, encoded & 255) / 255.0, 0.0, 1.0));
}
