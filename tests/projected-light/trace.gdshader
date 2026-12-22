shader_type canvas_item;
render_mode unshaded;
#include "res://addons/bezier_splatting/rendering/projected_light_trace.gdshaderinc"
uniform vec2 entry_point;
void fragment() {
	vec3 hit;
	float flux;
	COLOR = light_receiver(entry_point, hit, flux)
		? vec4((hit.x-entry_point.x)/2.5+0.5, (hit.z-entry_point.y)/2.5+0.5, (hit.y+1.0)/2.5+0.5, 1.0)
		: vec4(0.0,0.0,0.0,1.0);
}
