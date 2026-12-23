// The CPU resource supplies the same frozen spectrum to every pass.
uniform vec4 wave_spectrum[4];
uniform float wave_time;
uniform float wave_amplitude;
uniform float water_level;
uniform float wave_height_bound = 1e9;

#include "res://addons/bezier_splatting/rendering/water_wave_kernel.gdshaderinc"
