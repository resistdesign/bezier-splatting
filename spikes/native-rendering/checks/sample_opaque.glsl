#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8) in;

layout(set = 0, binding = 0) uniform sampler2D opaque_color;
layout(set = 0, binding = 1) uniform sampler2D opaque_depth;
layout(set = 0, binding = 2, std430) restrict writeonly buffer Samples {
    vec2 result[];
};

void main() {
    uvec2 id = gl_LocalInvocationID.xy;
    vec2 uv = (vec2(id) + 0.5) / 8.0;
    float depth = textureLod(opaque_depth, uv, 0).r;
    vec3 color = textureLod(opaque_color, uv, 0).rgb;
    result[id.y * 8u + id.x] = vec2(depth, dot(color, vec3(0.2126, 0.7152, 0.0722)));
}
