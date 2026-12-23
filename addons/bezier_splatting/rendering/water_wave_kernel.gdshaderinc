float water_height(vec2 point) {
	float height = water_level;
	for (int i = 0; i < 4; i++) {
		vec4 wave = wave_spectrum[i];
		float phase = dot(wave.xy, point) + wave.w * wave_time + float(i) * 1.73;
		height -= (wave_amplitude * wave.z) * cos(phase);
	}
	return height;
}

vec3 water_jet(vec2 point) {
	vec3 jet = vec3(water_level, 0.0, 0.0);
	for (int i = 0; i < 4; i++) {
		vec4 wave = wave_spectrum[i];
		float phase = dot(wave.xy, point) + wave.w * wave_time + float(i) * 1.73;
		float a = wave_amplitude * wave.z;
		jet.x -= a * cos(phase);
		jet.yz += a * sin(phase) * wave.xy;
	}
	return jet;
}
