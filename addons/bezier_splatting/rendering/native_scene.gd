extends RefCounted
## Shared setup and capability reporting for native geometry submissions.

const ALL_RENDER_LAYERS: int = (1 << 20) - 1


static func apply_geometry(instance: GeometryInstance3D, layers: int,
		shadow_mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	if instance.layers != layers:
		instance.layers = layers
	if instance.cast_shadow != shadow_mode:
		instance.cast_shadow = shadow_mode


static func lighting_capabilities(light: Light3D = null) -> Dictionary:
	var method := RenderingServer.get_current_rendering_method()
	var headless := DisplayServer.get_name() == "headless"
	var notes := PackedStringArray()
	var shadow_enabled := is_instance_valid(light) and light.shadow_enabled
	if headless:
		notes.append("headless_no_framebuffer")
	if light is DirectionalLight3D:
		if light.sky_mode == DirectionalLight3D.SKY_MODE_SKY_ONLY:
			notes.append("directional_sky_only")
		if shadow_enabled and light.light_angular_distance > 0.0 and method != "forward_plus":
			notes.append("directional_pcss_requires_forward_plus")
	elif is_instance_valid(light):
		notes.append("light_type_outside_terrain_reference")
	return {
		"rendering_method":method,
		"rendering_driver":RenderingServer.get_current_rendering_driver_name(),
		"headless":headless,
		"light_type":light.get_class() if is_instance_valid(light) else "",
		"direct_light_mask":light.light_cull_mask if is_instance_valid(light) else 0,
		"shadow_caster_mask":light.shadow_caster_mask if is_instance_valid(light) else 0,
		"shadow_enabled":shadow_enabled,
		"directional_pcss_available":method == "forward_plus" and not headless,
		"diagnostics":notes,
	}
