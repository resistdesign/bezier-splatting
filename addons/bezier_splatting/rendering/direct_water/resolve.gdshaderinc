layout(set = 0, binding = 1) uniform sampler2D nearest_water;
layout(set = 0, binding = 2) uniform sampler2D opaque_depth;
layout(set = 0, binding = 3) uniform sampler2D opaque_color;
layout(set = 0, binding = 4) uniform sampler2D planar_reflection;
layout(location = 0) out vec4 color_target;
#define world_to_water water.world_to_water
#define water_to_world water.water_to_world
#define reflection_from_world water.reflection_from_world
#define water_extent water.water_extent
#define water_color water.water_color
#define reflection_fallback water.reflection_fallback
#define absorption water.absorption_refraction.xyz
#define refraction_amount water.absorption_refraction.w
#define optical_sun water.optical_sun_tint.xyz
#define tint_enabled (water.optical_sun_tint.w > 0.5)
#define reflection_distortion water.reflection.x
#define reflection_available (water.reflection.y > 0.5)
