layout(set=0, binding=2, std430) readonly buffer DrawOrder {
	int indices[];
} order;
layout(push_constant) uniform Draw {
	int first_chart;
	int density;
	ivec2 reserved;
} draw;
void main() {
	int n = draw.density;
	int vertex = gl_VertexIndex % 4;
	int cell = gl_VertexIndex / 4;
	int side = int(params.solar.w);
	int chart = order.indices[draw.first_chart + gl_InstanceIndex];
	vec2 origin = params.terrain.xy + vec2(chart % side, chart / side) * params.terrain.w;
	vec2 center = (vec2(cell % n, cell / n) + 0.5) / float(n);
	vec2 foot = vec2(vertex % 2, vertex / 2) * 2.0 - 1.0;
	vec2 uv = clamp(center + foot * 0.8 / float(n), vec2(0.0), vec2(1.0));
	mat4 rows = geometry.patches[chart];
	vec4 jet = terrain_power_jet(rows, center);
	float height = jet.x + dot(jet.yz, uv - center);
	if (any(lessThanEqual(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
		height = terrain_power_jet(rows, uv).x;
	}
	vec2 point = origin + uv * params.terrain.w;
	gl_Position = params.light_projection * vec4(point.x, height, point.y, 1.0);
}
