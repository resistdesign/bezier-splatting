shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add;
#include "res://addons/bezier_splatting/rendering/water_geometry.gdshaderinc"

// Diagnostic only: accumulate projected carrier coverage without depth writes.
void fragment() {
	ALBEDO = vec3(0.15, 0.0, 0.0);
	ALPHA = 1.0;
}
