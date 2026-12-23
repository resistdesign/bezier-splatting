layout(set=0, binding=4, std140) uniform View {
	mat4 local_to_clip;
	vec4 eye;
	vec4 clip_plane;
	vec4 style; // receive projector, concentration, depletion, tint
	vec4 absorption_strength;
	vec4 sun_color;
} view;
