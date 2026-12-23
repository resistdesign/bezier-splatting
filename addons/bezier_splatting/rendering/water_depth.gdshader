shader_type spatial;
// The transparent queue runs after Godot's opaque snapshot. A zero-alpha
// blend preserves framebuffer color while the native depth attachment resolves
// the nearest water fragment (and retains any closer opaque fragment).
render_mode unshaded, cull_disabled, depth_draw_always, blend_mix;
#define WATER_UNSHADED_GEOMETRY
#include "res://addons/bezier_splatting/rendering/water_geometry.gdshaderinc"

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
