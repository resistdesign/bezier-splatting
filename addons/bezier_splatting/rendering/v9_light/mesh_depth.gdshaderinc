layout(set=0, binding=1, std430) readonly buffer Mesh {
	vec4 vertices[];
} mesh;
layout(push_constant) uniform Placement {
	mat4 mesh_to_source;
} transform;
void main() {
	gl_Position = params.light_projection * transform.mesh_to_source * mesh.vertices[gl_VertexIndex];
}
