layout(set=0, binding=0, std140) uniform Source {
	mat4 light_projection;
	vec4 waves[4];
	vec4 terrain; // source origin, extent, chart width
	vec4 wave; // level, amplitude, time, ray-side count
	vec4 range; // low height, high height, depth bias, shadows enabled
	vec4 solar; // source-space direction, terrain grid side
	vec4 region; // XZ center, half-width, footprint diameter in texels
	vec4 sampling; // footprint energy, atlas width
} params;
#define water_level params.wave.x
#define wave_amplitude params.wave.y
#define wave_time params.wave.z
#define wave_spectrum params.waves
