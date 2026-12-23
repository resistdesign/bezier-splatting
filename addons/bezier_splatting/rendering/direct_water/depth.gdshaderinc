layout(set = 0, binding = 1, std430) readonly buffer Charts {
	ivec4 entries[];
} charts;
layout(push_constant) uniform Draw {
	int first_chart;
	int density;
	int tangent_water;
	int reserved;
} draw;

void main() {
	int n = draw.density;
	ivec2 corner = ivec2(gl_VertexIndex % (n + 1), gl_VertexIndex / (n + 1));
	ivec4 entry = charts.entries[draw.first_chart + gl_InstanceIndex];
	ivec4 digits = entry / 128;
	int index = ((digits.w * 16 + digits.z) * 16 + digits.y) * 16 + digits.x;
	int columns = int(water.wave.w);
	vec2 tile = vec2(index % columns, index / columns);
	if (draw.tangent_water != 0) {
		int vertex = gl_VertexIndex % 4;
		int cell = gl_VertexIndex / 4;
		vec2 center = (vec2(cell % n, cell / n) + 0.5) / float(n);
		vec2 foot = vec2(vertex % 2, vertex / 2) * 2.0 - 1.0;
		vec2 uv = clamp(center + foot * 0.62 / float(n), vec2(0.0), vec2(1.0));
		vec2 origin = water.chart.xy + tile * water.chart.zw;
		vec2 q = origin + center * water.chart.zw;
		vec2 point = origin + uv * water.chart.zw;
		vec3 jet = water_jet(q);
		float height = jet.x + dot(jet.yz, point - q);
		if (any(lessThanEqual(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
			height = water_height(point);
		}
		gl_Position = water.local_to_clip * vec4(point.x, height, point.y, 1.0);
		return;
	}
	vec2 point = water.chart.xy + (tile + terrain_joined_corner(corner, n, entry % 128)) * water.chart.zw;
	gl_Position = water.local_to_clip * vec4(point.x, water_height(point), point.y, 1.0);
}
