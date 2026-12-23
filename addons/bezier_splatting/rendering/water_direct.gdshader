shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_always, blend_mix;
#define WATER_UNSHADED_GEOMETRY
#include "res://addons/bezier_splatting/rendering/water_geometry.gdshaderinc"
#include "res://addons/bezier_splatting/rendering/water_optics.gdshaderinc"
