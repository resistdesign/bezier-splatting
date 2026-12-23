float terrain_edge_coordinate(int corner, int resolution, int edge_segments) {
	int segments = edge_segments > 0 ? edge_segments : resolution;
	// Round to the shared lattice using integer arithmetic, including ties.
	int snapped = (2 * corner * segments + resolution) / (2 * resolution);
	return float(snapped) / float(segments);
}

vec2 terrain_joined_corner(ivec2 corner, int resolution, ivec4 edges) {
	vec2 uv = vec2(corner) / float(resolution);
	if (corner.x == 0 || corner.x == resolution) {
		uv.y = terrain_edge_coordinate(corner.y, resolution, corner.x == 0 ? edges.x : edges.y);
	}
	if (corner.y == 0 || corner.y == resolution) {
		uv.x = terrain_edge_coordinate(corner.x, resolution, corner.y == 0 ? edges.z : edges.w);
	}
	return uv;
}
