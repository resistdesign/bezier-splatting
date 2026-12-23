// std140. Matrices and vectors use the same column order as Godot Projection.
layout(set = 0, binding = 0, std140) uniform WaterState {
	mat4 inverse_projection;
	mat4 inverse_view;
	mat4 local_to_clip;
	mat4 world_to_water;
	mat4 water_to_world;
	mat4 reflection_from_world;
	mat4 normal_to_view;
	vec4 wave_spectrum[4];
	vec4 wave; // level, amplitude, seconds, chart columns
	vec4 chart; // origin and extent in X/Z
	vec4 water_extent;
	vec4 water_color;
	vec4 reflection_fallback;
	vec4 absorption_refraction;
	vec4 optical_sun_tint;
	vec4 reflection; // distortion, available, orthographic
} water;
#define wave_spectrum water.wave_spectrum
#define water_level water.wave.x
#define wave_amplitude water.wave.y
#define wave_time water.wave.z
