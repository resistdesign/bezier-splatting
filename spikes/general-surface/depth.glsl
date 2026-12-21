#[compute]
#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D opaque_depth;
layout(set = 0, binding = 1, std430) writeonly buffer Depth {
    float values[];
};
void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = textureSize(opaque_depth, 0);
    if (any(greaterThanEqual(p, size))) return;
    values[p.y * size.x + p.x] = texelFetch(opaque_depth, p, 0).r;
}
