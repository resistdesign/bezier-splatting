layout(set=0, binding=1, std430) readonly buffer Payload {
	vec4 results[];
} rays;
layout(location=0) out vec2 foot;
layout(location=1) flat out float weight;

void main() {
	const vec2 corners[6] = vec2[6](vec2(-1,-1), vec2(1,-1), vec2(-1,1), vec2(-1,1), vec2(1,-1), vec2(1,1));
	vec4 ray = rays.results[gl_InstanceIndex];
	foot = corners[gl_VertexIndex];
	weight = ray.z;
	gl_Position = vec4(ray.xy + foot * params.region.w / params.sampling.y, 0.0, 1.0);
}
