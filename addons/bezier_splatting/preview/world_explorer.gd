extends RefCounted
## Matched scene settings for the shared native workbench and ordinary game.
const SkyShader = preload("res://addons/bezier_splatting/rendering/world_explorer_sky.gdshader")
const SUN := Vector3(-0.65,0.75,-0.42)

static func shore_pivot(lake: bool) -> Vector3:
	return Vector3(7.04 if lake else 4.29,0.15,2.0)

static func configure(terrain: BezierTerrain3D, water: BezierWater3D, light: BezierProjectedLight3D,
		camera: Camera3D, environment: Environment, distance: float, phase: float) -> void:
	var bounds := terrain.asset.bounds_in_source_units()
	water.extent = Rect2(bounds[0],bounds[2],bounds[3]-bounds[0],bounds[5]-bounds[2])
	water.grid = Vector2i((water.extent.size/4.0).ceil()).clamp(Vector2i.ONE,Vector2i(64,64))
	water.level = 0.15
	water.wave_time = phase
	water.amplitude = 1.0
	water.color = Color(0.12,0.36,0.40)
	water.refraction_amount = 0.2
	water.reflection_scale = 0.7
	water.optical_sun = light.sun
	terrain.terrain_material = BezierTerrainMaterial.world_explorer(water.level)

	var profile := BezierQualityProfile.preset(BezierQualityProfile.Tier.DESKTOP)
	profile.terrain_min_density = 8
	profile.reflection_scale = 0.7
	profile.reflection_interval = 1
	profile.rays = 192
	profile.irradiance_resolution = 384
	profile.receiver_resolution = 256
	profile.light_radius = minf(water.extent.size.x*0.5,maxf(12.0,distance*0.72))
	profile.apply(terrain,water,light)
	light.strength = 0.85
	light.radial_kernel = true
	light.packed_receiver = true
	light.sun.look_at_from_position(SUN.normalized(),Vector3.ZERO)
	light.sun.light_energy = 0.78
	light.sun.directional_shadow_max_distance = camera.far
	environment.background_mode = Environment.BG_SKY
	if environment.sky == null:
		var sky_material := ShaderMaterial.new()
		sky_material.shader = SkyShader
		var sky := Sky.new()
		sky.radiance_size = Sky.RADIANCE_SIZE_32
		sky.sky_material = sky_material
		environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color.WHITE
	environment.ambient_light_energy = 0.40
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.67,0.76,0.77)
	environment.fog_density = 0.0035
	environment.fog_sky_affect = 0.0

static func camera_pose(camera: Camera3D, pivot: Vector3, azimuth: float, elevation: float,
		distance: float, radius: float) -> void:
	var eye := pivot+Vector3(sin(azimuth)*cos(elevation)*distance,
		sin(elevation)*distance+0.9,cos(azimuth)*cos(elevation)*distance)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = rad_to_deg(0.87)
	camera.near = maxf(0.12,distance*0.003)
	camera.far = maxf(130.0,distance+radius*4.0+40.0)
	camera.look_at_from_position(eye,pivot)
