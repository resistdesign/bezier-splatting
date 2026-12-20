#[compute]
#version 450
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"
layout(local_size_x=1) in;
layout(set=0,binding=0,std430) readonly buffer Inputs { float values[]; };
layout(set=0,binding=1,std430) writeonly buffer Outputs { float results[]; };
void main() {
	uint base=gl_GlobalInvocationID.x*100u;
	uint out_base=gl_GlobalInvocationID.x*39u;
	vec2 uv=vec2(values[base+96u],values[base+97u]);
	vec3 du=vec3(0),dv=vec3(0);
	for(uint axis=0u;axis<3u;axis++) {
		mat4 rows,power;
		for(uint j=0u;j<4u;j++) for(uint i=0u;i<4u;i++) {
			rows[j][i]=values[base+axis*16u+j*4u+i];
			power[j][i]=values[base+48u+axis*16u+j*4u+i];
		}
		vec4 first=bezier_jet0(rows,uv);
		vec2 second=bezier_jet1(rows,uv);
		for(uint k=0u;k<4u;k++) results[out_base+axis*12u+k]=first[k];
		results[out_base+axis*12u+4u]=second.x;
		results[out_base+axis*12u+5u]=second.y;
		results[out_base+axis*12u+6u]=bezier_power(power,uv);
		results[out_base+axis*12u+7u]=bezier_power_partial(power,uv,1,0);
		results[out_base+axis*12u+8u]=bezier_power_partial(power,uv,0,1);
		results[out_base+axis*12u+9u]=bezier_power_partial(power,uv,2,0);
		results[out_base+axis*12u+10u]=bezier_power_partial(power,uv,1,1);
		results[out_base+axis*12u+11u]=bezier_power_partial(power,uv,0,2);
		du[axis]=first.y;
		dv[axis]=first.z;
	}
	vec3 n=bezier_oriented_normal(du,dv,values[base+98u]);
	for(uint i=0u;i<3u;i++) results[out_base+36u+i]=n[i];
}
