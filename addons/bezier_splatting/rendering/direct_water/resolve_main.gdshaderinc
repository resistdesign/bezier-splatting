void main() {
	ivec2 pixel = ivec2(gl_FragCoord.xy);
	float depth = texelFetch(nearest_water, pixel, 0).r;
	float opaque = texelFetch(opaque_depth, pixel, 0).r;
	if (depth <= opaque) {
		discard; // Also rejects the clear values where both depths are zero.
	}
	vec2 uv = gl_FragCoord.xy / vec2(textureSize(nearest_water, 0));
	vec3 surface = reconstruct_view(uv, depth, water.inverse_projection);
	vec3 point = local_position(surface, water.inverse_view);
	vec3 eye = water.reflection.z > 0.5 ? vec3(0.0, 0.0, 1.0) : normalize(-surface);
	vec3 color = water.reflection.w > 0.5 ? v9_shade_water(surface, point, eye, uv) :
		water_optical_color(point.xz, surface, eye, mat3(water.normal_to_view),
			uv, water.inverse_projection, water.inverse_view, transpose(mat3(water.inverse_view)));
	color_target = vec4(color, 1.0);
	gl_FragDepth = depth;
}
