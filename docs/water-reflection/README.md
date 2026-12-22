# Native planar water reflection (#19)

The shared addon renders a mirrored Godot camera at the water body's local mean level. Both the Estragon workbench and the ordinary Godot example enable it on the existing native water node. The resolved and direct optical materials sample the same reflection texture through Fresnel, with a bounded screen-space offset from the analytical wave normal. The mirror projects the mean plane. Animated crests perturb the lookup while the real displaced carriers continue to own surface visibility and depth.

## Configure a water body

```gdscript
water.reflection_enabled = true
water.reflection_cache = true
water.reflection_scale = 0.5
water.reflection_distance = 128.0
water.reflection_distortion = 1.0
water.reflection_meshes.assign([dock, rock])
water.reflection_lights.assign([sun])
print(water.reflection_stats())
```

A body must use direct or resolved optics. Reflection is opt-in for scenes and uses the linked `terrain`, the active camera's environment and attributes, and the registered mesh/light participants in the same source world. Use separate lists for separate reflected scenes. The viewport is single-sampled, with each dimension capped at 2048. Scale is relative to the main render size, and the distance controls culling by camera distance and the mirror far plane. When the camera is below the mean plane, too far away, or the active optical path is unavailable, Fresnel uses the existing environment-color fallback. Disabling reflection frees the viewport. The native texture is available through `reflection_texture()` for inspection.

### Scene and clipping contract

- The reflection uses a separate native World3D. Its terrain view shares the source authored snapshot and material resources and uses the same fixed-density carrier renderer, capped at 16 samples per chart axis. A reflection-only shader variant clips fragments below the world-space plane, including crossing terrain charts. The main terrain shader keeps its original path.
- Ordinary registered opaque MeshInstance3D geometry wholly above the plane retains its mesh and materials. Submerged bounds are omitted. Crossing meshes with ordinary StandardMaterial3D use a spatial clip variant that preserves base color/texture, UV scale/offset, metallic, roughness and unshaded mode. Advanced StandardMaterial features on crossing props, crossing custom shaders, transparent materials, skinned or blend-shape animation, overlays, particles, and procedural receiver effects are outside that subset. Displaced custom shaders must keep reflected vertices inside their reported bounds. Unregistered nodes, including water surfaces and caustic receivers, cannot recurse into the mirror world.
- Registered directional, omni, and spot lights use native scene lighting. Local lights below the plane are omitted. Terrain in the dry shader variant will remain separate from projected underwater receiver lighting as #20/#21 add that feature. Only the registered lights and objects can contribute shadows in the mirrored world.
- The camera reflects its position and basis about the world-space mean plane. Flipping the reflected up axis preserves proper camera handedness, and the texture projection accounts for the vertical inversion. The source camera projection and cull mask apply. Viewport resources and proxy nodes are owned by the water body and freed on teardown.

### Cache and profiler

Cache keys include the source camera and projection, mean plane, target size, camera mask, terrain and material revisions, registered mesh transforms and materials, light state, camera attributes and environment. Standard material values and shader parameters participate even when Godot does not emit a resource change signal. For time-dependent shaders, custom animation or external texture updates, use `reflection_cache = false` or advance `reflection_scene_revision` when the input changes. Wave time and distortion update optical sampling without invalidating the dry scene.

Use `reflection_stats()` for state (`live`, `refreshed`, `cached` or a fallback reason), update count, resolution, skipped mesh count, CPU update time, native viewport CPU/GPU time, and geometry counts. Native draw/primitive counters can retain the last rendered frame while cached. The refresh counter distinguishes reused frames. Compatibility does not expose a GPU viewport timestamp in this run. `reflection_texture()` is a viewport handle for optional inspection. The production path performs no CPU readback.

## Reproduction

Use Godot 4.7 stable, Node 24.16.0, Yarn 1.22.22, and Estragon SDK 0.1.0-beta.70 from the pinned toolchain. Use new directories for each staged output.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:reflection-check "$GODOT" /tmp/reflection-headless
yarn water:reflection-check "$GODOT" /tmp/reflection-compat render gl_compatibility
yarn water:reflection-check "$GODOT" /tmp/reflection-forward render forward_plus
yarn water:reflection-check "$GODOT" /tmp/reflection-mobile render mobile
yarn water:optics-check "$GODOT" /tmp/reflection-optics-regression
yarn native:projects stage "$GODOT" /tmp/reflection-example
yarn native:projects stage "$GODOT" /tmp/reflection-modeler /path/to/estragon-0.1.0-beta.70.zip
"$GODOT" --path /tmp/reflection-modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --capture /tmp/reflection-workbench.png
yarn native:projects export "$GODOT" /tmp/reflection-compat/project /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/reflection-package
mkdir /tmp/reflection-export-run
"/tmp/reflection-package/BezierTerrain.app/Contents/MacOS/Bezier Water Reflection" --audio-driver Dummy -- /tmp/reflection-export-run packaged
```

The checker imports native Bézier terrain and uses regular Godot props, lighting, a crossing shoreline, a submerged receiver and a native output viewport. Its test-only unclipped controls reintroduce submerged terrain and the bright receiver beneath the hill. This reproduces the visibility failure mechanism before checking the clipped result. The historical labs and their evidence remain byte-for-byte preserved.

## Verification and measured cost

Native runs used Intel macOS 26.7.3, Radeon Pro 5300M, OpenGL 4.1 ATI-7.1.8 for Compatibility and Vulkan 1.2.334 for Forward+/Mobile. The complete graphical fixture passed on all three. [Compatibility](evidence/compatibility/report.json), [Forward+](evidence/forward/report.json), [Mobile](evidence/mobile/report.json), [headless](evidence/headless.json), [final viewport-reattachment rerun](evidence/reattach-verification.json).

- All three mirrors preserved the dry green and crossing blue props, respectively 172 and 27 classified pixels in the fixed capture. The submerged red receiver produced 147 red pixels in the unclipped positive control and zero in the dry pass. Temporarily bypassing terrain clipping changed 8,915 Compatibility framebuffer pixels, 11,792 Forward+ pixels and 8,916 Mobile pixels. Restored clipping left zero pixels beyond the three-percentage-point comparison threshold, with zero red leak pixels.
- Camera translation and mean-level changes updated the reflected camera and framebuffer. Moving a prop, changing ordinary and shader material settings, editing terrain and its material, changing environment and moving a light each refreshed the cache. The shader's wave distortion changed the composed Compatibility frame by 2,795 pixels while reusing the dry reflection texture.
- Render targets resized from 320 × 210 to 364 × 234. The test verifies reflected camera handedness, the vertical projection relationship, disabled and distance fallbacks, below-plane behavior, and release when disabling or freeing the main viewport, and refresh after viewport reattachment. It verifies the mirror camera belongs to a different World3D.

| Native result | Positive control |
| --- | --- |
| ![Dry mirror clips the shoreline and preserves props](evidence/compatibility/reflection.png) | ![Unclipped submerged receiver leaks red below the hill](evidence/compatibility/under-hill-unclipped-control.png) |
| **Composed reflection** | **Fallback color** |
| ![Water reflects the dry scene](evidence/compatibility/composed.png) | ![Water with reflection disabled](evidence/compatibility/fallback.png) |

The benchmark uses 12 warmup frames and 32 measured frames per mode. It uses the same native scene at 560 × 360, reflecting at 364 × 234 and a fixed analytical wave time. The moving case follows the same sinusoidal camera displacement for all backends. The measured mirror contained 16 terrain charts at density 16 and two eligible props. Native mirror counters reported 18 visible draws and 8,216 primitives after the last render. Reflection resolution, status and counts remain visible through the stats API.

| Renderer | Cache refreshes / 32 | Live refreshes / 32 | Moving refreshes / 32 | Live mirror CPU p50 / p95 (ms) | Live mirror GPU p50 / p95 (ms) | Moving mirror GPU p50 / p95 (ms) | Cached / live / moving FPS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compatibility | 0 | 32 | 31 | 0.45 / 0.57 | unavailable | unavailable | 120.0 / 119.9 / 120.1 |
| Forward+ | 0 | 32 | 31 | 0.17 / 0.25 | 1.22 / 2.74 | 1.45 / 1.71 | 60.1 / 60.0 / 59.6 |
| Mobile | 0 | 32 | 31 | 0.12 / 0.20 | 1.00 / 1.11 | 1.26 / 1.41 | 60.0 / 60.0 / 60.0 |

Cached frames have zero mirror submissions. They still validate the scene and retain the native texture. Process-wide video memory was approximately 23.4 MB Compatibility, 32.2 MB Forward+, and 23.2 MB Mobile in this fixture. Delivered FPS was display-paced, including the main viewport. Frame-interval percentiles and mirror CPU measurements are in the per-backend reports. Android/Pixel, Intel reference GPUs, Windows/Linux graphics, XR and broader performance certification remain untested for this reflection implementation.

The staged ordinary example and pinned Estragon workbench passed their startup checks with active native reflection submissions. The signed macOS Compatibility export ran the full graphical fixture without Estragon and passed, including the unclipped leak control and reflected scene teardown. The prior optics headless regression also passed. [Export report](evidence/export/report.json), [exported framebuffer](evidence/export/composed.png), [optics regression](evidence/optics-regression.json).

![Native Estragon workbench viewport](evidence/workbench.png)
