class_name BezierQualityProfile
extends Resource
## Runtime-only controls. Applying a profile never writes authored geometry or collision settings.
enum Tier { DESKTOP, INTEGRATED, MOBILE }
@export var terrain_max_density: int = 32
@export var terrain_min_density: int = 4
@export var terrain_error: float = 0.35
@export var water_max_density: int = 40
@export var water_min_density: int = 8
@export var water_error: float = 1.25
@export var optical_mode: BezierWater3D.OpticalMode = BezierWater3D.OpticalMode.RESOLVED
@export var reflection: bool = true
@export var reflection_scale: float = 0.5
@export var reflection_cache: bool = true
@export var reflection_interval: int = 1
@export var rays: int = 64
@export var irradiance_resolution: int = 256
@export var receiver_resolution: int = 129
@export var light_radius: float = 12.0
@export var projected_light: bool = true
@export var concentration: bool = true
@export var depletion: bool = true
@export var sunlight_tint: bool = true
@export var view_tint: bool = true
@export var sunlight_absorption := Vector3(0.40,0.15,0.09)
@export var view_absorption := Vector3(0.20,0.07,0.045)
@export var shadows: bool = true
@export var entry_shadows: bool = true

static func preset(tier: Tier) -> BezierQualityProfile:
	var profile := BezierQualityProfile.new()
	match tier:
		Tier.INTEGRATED:
			profile.terrain_max_density = 16
			profile.terrain_min_density = 2
			profile.terrain_error = 0.8
			profile.water_max_density = 24
			profile.water_min_density = 4
			profile.water_error = 1.75
			profile.reflection_scale = 0.25
			profile.reflection_interval = 2
			profile.rays = 32
			profile.irradiance_resolution = 128
			profile.receiver_resolution = 65
		Tier.MOBILE:
			profile.terrain_max_density = 16
			profile.terrain_min_density = 2
			profile.terrain_error = 1.0
			profile.water_max_density = 16
			profile.water_min_density = 4
			profile.water_error = 2.0
			profile.optical_mode = BezierWater3D.OpticalMode.DIRECT
			profile.reflection = false
			profile.reflection_interval = 3
			profile.rays = 24
			profile.irradiance_resolution = 128
			profile.receiver_resolution = 65
			profile.light_radius = 8.0
	return profile

static func recommended_tier() -> Tier:
	if OS.has_feature("mobile") or RenderingServer.get_current_rendering_method() == "mobile":
		return Tier.MOBILE
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	if "intel" in adapter or "llvmpipe" in adapter or "software" in adapter:
		return Tier.INTEGRATED
	return Tier.DESKTOP

func apply(terrain: BezierTerrain3D, water: BezierWater3D, light: BezierProjectedLight3D) -> Error:
	if not is_instance_valid(terrain) or not is_instance_valid(water) or not is_instance_valid(light) \
			or water.terrain != terrain or light.water != water or not is_instance_valid(light.sun):
		return ERR_INVALID_PARAMETER
	if not _valid():
		return ERR_INVALID_PARAMETER
	terrain.apply_quality(BezierTerrain3D.Quality.BALANCED)
	terrain.density = terrain_max_density
	terrain.minimum_density = terrain_min_density
	terrain.pixel_error = terrain_error
	terrain.cast_shadows = shadows
	terrain.preserve_shadow_casters = shadows
	light.sun.shadow_enabled = shadows
	water.minimum_density = water_min_density
	water.maximum_density = water_max_density
	water.pixel_error = water_error
	water.adaptive = true
	water.reference_triangles = false
	water.dry_culling = true
	water.view_culling = true
	water.optical_mode = optical_mode
	water.reflection_enabled = reflection
	water.reflection_scale = reflection_scale
	water.reflection_cache = reflection_cache
	water.reflection_interval_frames = reflection_interval
	water.tint_enabled = view_tint
	water.absorption = view_absorption
	light.enabled = projected_light
	light.filter_receivers = true
	light.concentration = concentration
	light.depletion = depletion
	light.receiver_tint = sunlight_tint
	light.sunlight_absorption = sunlight_absorption
	light.entry_shadows = entry_shadows
	light.rays_per_axis = rays
	light.map_resolution = irradiance_resolution
	light.receiver_resolution = receiver_resolution
	light.coverage_radius = light_radius
	light.suspend_hidden_water = true
	light.skip_unused_projection = true
	return OK

func _valid() -> bool:
	return terrain_min_density >= 1 and terrain_max_density <= 64 and terrain_min_density <= terrain_max_density \
		and water_min_density >= 1 and water_max_density <= 64 and water_min_density <= water_max_density \
		and is_finite(terrain_error) and terrain_error >= 0.01 and terrain_error <= 8.0 \
		and is_finite(water_error) and water_error >= 0.01 and water_error <= 8.0 \
		and optical_mode >= BezierWater3D.OpticalMode.OPAQUE and optical_mode <= BezierWater3D.OpticalMode.RESOLVED \
		and is_finite(reflection_scale) and reflection_scale >= 0.1 and reflection_scale <= 1.0 \
		and reflection_interval >= 1 and reflection_interval <= 120 \
		and rays >= 8 and rays <= 160 and irradiance_resolution >= 32 and irradiance_resolution <= 512 \
		and receiver_resolution >= 17 and receiver_resolution <= 257 \
		and is_finite(light_radius) and light_radius >= 1.0 and light_radius <= 256.0 \
		and sunlight_absorption == sunlight_absorption.clamp(Vector3.ZERO,Vector3.ONE*10.0) \
		and view_absorption == view_absorption.clamp(Vector3.ZERO,Vector3.ONE*10.0) \
		and sunlight_absorption.is_finite() and view_absorption.is_finite()

## Snapshot of actual requested/effective backend state and owned pass measurements.
static func diagnostics(terrain: BezierTerrain3D, water: BezierWater3D, light: BezierProjectedLight3D) -> Dictionary:
	var view := water.get_viewport()
	var frame := view.get_visible_rect().size * view.scaling_3d_scale
	var backend := RenderingServer.get_current_rendering_method()
	var adapter := RenderingServer.get_video_adapter_name()
	var known_driver_issue := "intel" in adapter.to_lower() and "630" in adapter and OS.has_feature("macos") and backend != "gl_compatibility"
	return {"backend":backend, "adapter":adapter,
		"driver_status":"known Intel macOS Vulkan pipeline failure; select Compatibility at startup" if known_driver_issue else "see backend feature status",
		"recommended_tier":recommended_tier(), "framebuffer":[frame.x,frame.y],
		"output_texture_size":[view.get_texture().get_width(),view.get_texture().get_height()],
		"terrain":terrain.rendering_counts(), "water":water.rendering_counts(), "optics":water.optical_capabilities(),
		"reflection":water.reflection_stats(), "projected_light":light.projection_stats(),
		"lighting":terrain.lighting_diagnostics(light.sun)}
