shader_type sky;
render_mode disable_fog;

void sky() {
	float elevation = smoothstep(-0.86, -0.10, EYEDIR.y);
	vec3 pigment = mix(vec3(0.86, 0.82, 0.65), vec3(0.35, 0.60, 0.73), elevation);
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	COLOR = pigment;
#else
	COLOR = pow(pigment, vec3(2.2));
#endif
}
