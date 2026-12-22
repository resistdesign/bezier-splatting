shader_type canvas_item;
render_mode unshaded, blend_add, skip_vertex_transform;
#include "res://addons/bezier_splatting/rendering/projected_light_trace.gdshaderinc"

uniform vec4 launch_rect;
uniform vec4 target_rect;
uniform int ray_side;
uniform float target_pixels;
uniform float storage_scale;
uniform bool radial_kernel;
varying flat float flux;
varying vec2 kernel;
varying vec2 receiver_point;

void vertex() {
	vec2 cell = vec2(float(INSTANCE_ID % ray_side), float(INSTANCE_ID / ray_side));
	vec2 spacing = launch_rect.zw / float(ray_side);
	vec2 origin = launch_rect.xy + (cell + 0.5) * spacing;
	vec3 hit;
	float weight;
	if (light_receiver(origin, hit, weight)) {
		vec2 radius = radial_kernel ? max(1.4 * spacing, 1.75 * target_rect.zw / target_pixels) :
			max(spacing, 2.0 * target_rect.zw / target_pixels);
		kernel = VERTEX * 2.0;
		receiver_point = hit.xz + kernel * radius;
		VERTEX = (receiver_point - target_rect.xy) / target_rect.zw * target_pixels;
		flux = storage_scale * weight * (spacing.x * spacing.y) / (radius.x * radius.y);
		if (radial_kernel) {
			flux *= 3.0 / PI;
		}
	} else {
		VERTEX = vec2(-8.0);
		kernel = vec2(0.0);
		receiver_point = vec2(0.0);
		flux = 0.0;
	}
}

void fragment() {
	vec2 tent = max(vec2(0.0), 1.0 - abs(kernel));
	float energy = flux * tent.x * tent.y;
	if (radial_kernel) {
		float radial = max(0.0, 1.0 - dot(kernel, kernel));
		energy = flux * radial * radial;
	}
	if (!within(receiver_point, receiver_rect) || !within(receiver_point, water_rect) ||
			receiver_y(receiver_point) >= water_jet(receiver_point).x) {
		energy = 0.0;
	}
	COLOR = vec4(energy, 0.0, 0.0, 1.0);
}
