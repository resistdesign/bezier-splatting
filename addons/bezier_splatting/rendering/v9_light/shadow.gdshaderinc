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
	int side = int(params.solar.w);
	int chart = order.indices[draw.first_chart + gl_InstanceIndex];
	vec2 origin = params.terrain.xy + vec2(chart % side, chart / side) * params.terrain.w;
	vec2 uv;
	vec4 jet;
	vec3 point = tangent_point(geometry.patches[chart], n, gl_VertexIndex, uv, jet);
	point.xz = origin + point.xz * params.terrain.w;
	gl_Position = params.light_projection * vec4(point, 1.0);
}
