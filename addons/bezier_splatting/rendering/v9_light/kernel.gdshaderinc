layout(location=0) in vec2 foot;
layout(location=1) flat in float weight;
layout(location=0) out vec4 irradiance;
void main() {
	float kernel = max(0.0, 1.0 - dot(foot, foot));
	irradiance = vec4(weight * kernel * kernel, 0.0, 0.0, 0.0);
}
