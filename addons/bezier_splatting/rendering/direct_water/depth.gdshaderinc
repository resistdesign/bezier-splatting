layout(set = 0, binding = 1, std430) readonly buffer Charts {
	ivec4 entries[];
} charts;
layout(push_constant) uniform Draw {
	int first_chart;
	int density;
	ivec2 reserved;
} draw;

void main() {
	int n = draw.density;
	ivec2 corner = ivec2(gl_VertexIndex % (n + 1), gl_VertexIndex / (n + 1));
	ivec4 entry = charts.entries[draw.first_chart + gl_InstanceIndex];
	ivec4 digits = entry / 128;
	int index = ((digits.w * 16 + digits.z) * 16 + digits.y) * 16 + digits.x;
	int columns = int(water.wave.w);
	vec2 tile = vec2(index % columns, index / columns);
	vec2 point = water.chart.xy + (tile + terrain_joined_corner(corner, n, entry % 128)) * water.chart.zw;
	gl_Position = water.local_to_clip * vec4(point.x, water_height(point), point.y, 1.0);
}
