#[compute]
#version 450
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/terrain_math.gdshaderinc"
layout(local_size_x=1) in;
layout(set=0,binding=0,std430) readonly buffer Inputs { float values[]; };
layout(set=0,binding=1,std430) writeonly buffer Outputs { float results[]; };
void main() {
	uint i=gl_GlobalInvocationID.x;
	uint b=i*21u;
	mat4 heights;
	for(uint j=0u;j<4u;j++) for(uint k=0u;k<4u;k++) heights[j][k]=values[b+j*4u+k];
	vec2 uv=vec2(values[b+16u],values[b+17u]);
	vec2 center=vec2(values[b+18u],values[b+19u]);
	float width=values[b+20u];
	vec3 p=terrain_position(heights,uv,width);
	vec3 n=normalize(terrain_normal(bezier_jet0(heights,uv),width));
	vec3 c=terrain_carrier(heights,center,uv,width);
	for(uint j=0u;j<3u;j++){
		results[i*9u+j]=p[j];
		results[i*9u+3u+j]=n[j];
		results[i*9u+6u+j]=c[j];
	}
}
