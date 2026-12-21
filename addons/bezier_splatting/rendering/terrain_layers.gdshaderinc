uniform bool layered_surface = false;
uniform int layer_count = 0;
uniform vec2 material_patch_offset;
uniform vec2 terrain_material_size = vec2(1.0);
uniform float material_meters_per_unit = 1.0;
uniform float shoreline_height = 0.0;
uniform bool has_paint_mask = false;
uniform sampler2D paint_mask : filter_linear_mipmap, repeat_disable;

uniform vec4 surface_tint0 : source_color;
uniform vec4 surface_tint1 : source_color;
uniform vec4 surface_tint2 : source_color;
uniform vec4 surface_params0;
uniform vec4 surface_params1;
uniform vec4 surface_params2;
uniform vec3 surface_flags0;
uniform vec3 surface_flags1;
uniform vec3 surface_flags2;
uniform vec3 surface_uv0;
uniform vec3 surface_uv1;
uniform vec3 surface_uv2;
uniform sampler2D surface_albedo0 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_albedo1 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_albedo2 : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal0 : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal1 : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal2 : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec4 layer_range1;
uniform vec4 layer_range2;
uniform vec4 layer_fades1;
uniform vec4 layer_fades2;
uniform vec2 layer_mask1;
uniform vec2 layer_mask2;

float terrain_layer_range(float value, vec2 limits, float fade) {
	return (1.0 - smoothstep(0.0, fade, limits.x - value)) *
		(1.0 - smoothstep(0.0, fade, value - limits.y));
}

float terrain_layer_weight(float elevation, float slope, vec4 paint,
		vec4 limits, vec4 fades, vec2 mask) {
	float shore = fades.w > fades.z
		? 1.0 - smoothstep(fades.z, fades.w, abs(elevation - shoreline_height)) : 1.0;
	int channel = int(mask.x);
	float authored = channel > 0 ? paint[channel - 1] : 1.0;
	return terrain_layer_range(elevation, limits.xy, fades.x) *
		terrain_layer_range(slope, limits.zw, fades.y) * shore * authored * mask.y;
}

SurfaceSample terrain_layer_sample(vec2 position, float elevation, float slope, bool srgb) {
	vec2 metres = position * material_meters_per_unit;
	vec2 uv = position / terrain_material_size;
	vec2 tile0 = surface_uv0.z > 0.5 ? uv * surface_uv0.xy : metres / surface_params0.z;
	SurfaceSample result = surface_sample(tile0, metres, surface_tint0.rgb,
		surface_params0, surface_flags0, surface_albedo0, surface_normal0, srgb);
	vec4 paint = has_paint_mask ? texture(paint_mask, uv) : vec4(0.0);
	if (layer_count >= 1) {
		float weight = terrain_layer_weight(elevation, slope, paint, layer_range1, layer_fades1, layer_mask1);
		vec2 tile1 = surface_uv1.z > 0.5 ? uv * surface_uv1.xy : metres / surface_params1.z;
		result = surface_blend(result, surface_sample(tile1, metres, surface_tint1.rgb,
			surface_params1, surface_flags1, surface_albedo1, surface_normal1, srgb), weight);
	}
	if (layer_count >= 2) {
		float weight = terrain_layer_weight(elevation, slope, paint, layer_range2, layer_fades2, layer_mask2);
		vec2 tile2 = surface_uv2.z > 0.5 ? uv * surface_uv2.xy : metres / surface_params2.z;
		result = surface_blend(result, surface_sample(tile2, metres, surface_tint2.rgb,
			surface_params2, surface_flags2, surface_albedo2, surface_normal2, srgb), weight);
	}
	return result;
}
