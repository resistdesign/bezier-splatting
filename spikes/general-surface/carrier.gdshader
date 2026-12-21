shader_type spatial;
render_mode cull_disabled;
#include "res://addons/bezier_splatting/geometry/bicubic.gdshaderinc"

uniform mat4 cx;
uniform mat4 cy;
uniform mat4 cz;
uniform float orientation = 1.0;
uniform int resolution = 32;
uniform bool splats = true;
uniform bool scalar_terrain = false;
uniform float terrain_width = 5.0;
uniform vec4 surface_color : source_color = vec4(0.2,0.7,0.5,1.0);
uniform vec4 id_color : source_color = vec4(1.0);
uniform bool diagnostic = false;
uniform bool depth_diagnostic = false;
varying float invalid;
varying vec3 chart_normal;

void vertex(){
	vec2 uv = UV;
	if(splats){
		ivec2 cell=ivec2(INSTANCE_ID%resolution,INSTANCE_ID/resolution);
		uv=(vec2(cell)+0.5)/float(resolution);
	}
	vec4 b=bezier_jet0(cy,uv);
	vec3 p, du, dv;
	if(scalar_terrain){
		p=vec3((uv.x-0.5)*terrain_width,b.x,(uv.y-0.5)*terrain_width);
		du=vec3(terrain_width,b.y,0.0);
		dv=vec3(0.0,b.z,terrain_width);
	}else{
		vec4 a=bezier_jet0(cx,uv), c=bezier_jet0(cz,uv);
		p=vec3(a.x,b.x,c.x);
		du=vec3(a.y,b.y,c.y);
		dv=vec3(a.z,b.z,c.z);
	}
	vec3 n=bezier_oriented_normal(du,dv,orientation);
	invalid=length(n)==0.0?1.0:0.0;
	if(splats){
		vec2 corner=clamp(uv+VERTEX.xy*vec2(1.0,-1.0)*1.06/float(resolution),vec2(0.0),vec2(1.0));
		vec2 delta=corner-uv;
		p+=du*delta.x+dv*delta.y;
	}
	VERTEX=p;
	// Godot inverse transpose handles nonuniform scale; det sign retains chart winding.
	NORMAL=n*sign(determinant(mat3(MODEL_MATRIX)));
	chart_normal=normalize(mat3(VIEW_MATRIX)*MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment(){
	if(invalid>0.5) discard;
	// Explicit two-sided lighting, independent of carrier triangle winding.
	vec3 oriented=normalize(chart_normal);
	NORMAL=dot(oriented,VIEW)<0.0?-oriented:oriented;
	ALBEDO=surface_color.rgb;
	ROUGHNESS=0.85;
	if(diagnostic){ ALBEDO=vec3(0.0); EMISSION=id_color.rgb; }
	if(depth_diagnostic){ ALBEDO=vec3(0.0); EMISSION=vec3(FRAGCOORD.z); }
}
