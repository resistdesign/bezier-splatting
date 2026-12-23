layout(set=0, binding=2, std430) readonly buffer DrawOrder {
	int charts[];
} order;
layout(push_constant) uniform Draw {
	int first_chart;
	int density;
	ivec2 reserved;
} draw;
layout(location=0) out vec3 local_position;
layout(location=1) out vec3 local_normal;
void main() {
	int side = int(params.solar.w);
	int request = order.charts[draw.first_chart + gl_InstanceIndex];
	int chart = request & 0xffffff;
	int density = request >> 24;
	vec2 uv;
	vec4 jet;
	vec3 point = tangent_point(geometry.patches[chart], density, gl_VertexIndex, uv, jet);
	vec2 origin = params.terrain.xy + vec2(chart % side, chart / side) * params.terrain.w;
	point.xz = origin + point.xz * params.terrain.w;
	local_position = point;
	local_normal = vec3(-jet.y, params.terrain.w, -jet.z);
	gl_Position = view.local_to_clip * vec4(point, 1.0);
}
