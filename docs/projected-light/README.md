# Projected sunlight on Bézier terrain (#20)

The production example and workbench now use [filtered underwater receivers](../filtered-receivers/README.md) for both the composed water view and ground inspection. The additive receiver below remains available as a map diagnostic.

The World Explorer references use a normalized compact radial kernel and 192 × 192 rays with a 384² irradiance map by default. Use the matched original-browser capture, lit/bed probes and native receiver checks when changing the projector. [Visual parity gate and measurements](../visual-parity/README.md).

The shared Godot addon traces refracted directional sunlight from the analytical water surface and accumulates the first terrain hits as additive irradiance splats. The native terrain shader has an opt-in bed inspection view. Launch the ordinary example or staged Estragon workbench with `-- --inspect-light` to hide the water surface and inspect the lit bed. The map and inspection draw are available in an ordinary game with the addon.

## Runtime setup

```gdscript
var projector := BezierProjectedLight3D.new()
projector.water = water
projector.sun = sun
projector.inspect_ground = true
add_child(projector)
water.hide()
```

The water's assigned terrain supplies the scalar receiver. The two nodes must share the same source-to-world transform, with a proper uniformly scaled basis. The optional setup above hides the surface and leaves the body clock and analytical queries active. For gameplay integrations, keep `inspect_ground` off and read `irradiance_texture()` with `projection_stats()`. The stats report the target rectangle as source-space X/Z origin and size and the scale that decodes its red channel to irradiance relative to flat water. An invalid projection returns no texture. The controller allows one inspection owner per terrain, releases its binding on disable/removal and rebinds after a terrain revision. Terrain reflection materials omit the inspection receiver code.

Set `rays_per_axis`, `map_resolution`, `receiver_resolution`, `coverage_radius`, `trace_distance`, `entry_shadows`, `packed_receiver` and `packed_irradiance` independently of terrain and water render LOD. Supported resolutions are 8–320 rays per axis, 32–512 texels per target axis and 17–257 receiver height samples per axis. The projection uses the directional light's orientation, enabled visibility, positive energy and terrain cull mask. Its flux is normalized to incident sunlight at the current elevation.

## Trace and accumulate

1. Sample the terrain's authoritative bicubic Bernstein patches in its source X/Z domain. Texel centers represent closed-domain grid nodes, including both boundaries. The scalar height texture is persistent only for the current terrain revision and sampling/format configuration. It has either a normalized R32F height channel or high/low bytes in RG8. The byte encoding is affine, so bilinear filtering followed by decode interpolates the quantized heights.
2. Place rays on an independent regular grid covering the camera-local target plus a bounded launch guard. The camera focus is projected onto the mean plane, snapped and clamped near the wet domain. The launch footprint expands by the maximum trace distance, then intersects water and receiver extents. Sample the shared wave height, slope, effective amplitude and body time. Reject dry entries and invalid incidence. A 32-step bounded trace toward the sun excludes entries occluded by the terrain height representation.
3. Refract using Snell's law with the frozen prototype's air-to-water ratio of 0.75019. Trace up to the receiver/water boundary, minimum terrain height or configured distance. The first sign-changing interval in 48 steps gets seven bisection iterations. Reject exits, missed intersections and dry hits. A zero-area off-target carrier represents a rejected GPU ray.
4. Rasterize a separable tent with its integral normalized by the launch cell area. Its minimum support is two output texels per axis. Incidence and Fresnel transmission adjust the ray flux relative to flat water. The map is cleared on each update and accumulated by one additive instanced draw in an owned Godot SubViewport. Cache the map while its camera region, receiver, water and sun inputs are fixed.
5. Sample the map in the actual terrain fragment, with a soft transition at the local target margin and a final water-extent and analytical wetness check. The map kernel also rejects dry and outside-domain texels. The target is an irradiance data surface. Godot draws the visible scene and terrain as usual.

Forward+ and Mobile request an RGBA16F HDR 2D target by default. Compatibility and the explicit packed option encode the irradiance red channel into RGBA8 with a decode scale of four. This bounds packed highlights and makes its quantization observable. The GPU path uses Godot canvas instancing and viewport textures without CPU readback or a compute extension. [Canvas instancing API](https://docs.godotengine.org/en/4.7/tutorials/shaders/shader_reference/canvas_item_shader.html), [HDR 2D viewport contract](https://docs.godotengine.org/en/4.7/classes/class_viewport.html#class-viewport-property-use-hdr-2d).

### Limits

The receiver is a bounded, interpolated terrain height grid. Steep or narrow blockers, sub-texel relief and discontinuous patch edges can be softened or missed. The bounded marching steps find the first bracket they sample. Exact terrain intersections and arbitrary geometry entry shadows would need additional representation. The current entry visibility is terrain-only. The projector traces to scalar terrain, with no curved or arbitrary object receivers. The map interface separates the trace, accumulation and receiver material so future generalized receivers can use their own hit representation. The bed inspection draw is additive. Light depletion, filtered receiver materials and production optical composition are #21. Curved object receivers are #44 or later. This is a single interface approximation of direct sunlight.

## Reproduction

Use the pinned Godot 4.7 stable binary, Node 24.16.0, Yarn 1.22.22 and Estragon SDK 0.1.0-beta.70. Use a new directory for each runner output.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:light-check "$GODOT" /tmp/light-headless
yarn water:light-check "$GODOT" /tmp/light-compat render gl_compatibility
yarn water:light-check "$GODOT" /tmp/light-forward render forward_plus
yarn water:light-check "$GODOT" /tmp/light-mobile render mobile
yarn native:projects stage "$GODOT" /tmp/light-example
"$GODOT" --headless --path /tmp/light-example --quit-after 120 -- --smoke --inspect-light
yarn native:projects stage "$GODOT" /tmp/light-modeler /path/to/estragon-0.1.0-beta.70.zip
"$GODOT" --path /tmp/light-modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --inspect-light --capture /tmp/light-workbench.png
yarn native:projects export "$GODOT" /tmp/light-compat/project /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/light-package
mkdir /tmp/light-export-run
"/tmp/light-package/BezierTerrain.app/Contents/MacOS/Bezier Projected Light" --audio-driver Dummy -- /tmp/light-export-run packaged
```

The graphical fixture uses GPU readback only for assertions, captures and numerical reports. Its test shader calls the production trace include for individual rays. It compares flat and oblique hits to analytic Snell results and a fixed-time wave hit to the shared CPU evaluator. The ridge fixture compares terrain entry shadows on and off. The native terrain captures show the actual lit bed and the fallback with inspection disabled.

## Acceptance and measurements

The physical GPU runs used Godot 4.7 stable on Intel macOS 26.7.3, Radeon Pro 5300M, OpenGL 4.1 ATI-7.1.8 for Compatibility and Vulkan 1.2.334 for Forward+/Mobile. All three passed the native fixture and shader checks. See the [Compatibility](evidence/compatibility/report.json), [Forward+](evidence/forward/report.json), [Mobile](evidence/mobile/report.json) and [headless](evidence/headless.json) reports.

- **Fixed rays and boundaries.** Vertical and oblique flat rays and the fixed-time wave ray agreed with analytic/CPU reference positions within 0.012 source units, including diagnostic readback quantization. A ray exiting the domain before hitting the bed, a dry entry, and an entry shadowed by a terrain ridge all rejected. Switching entry shadowing off restored the last ray. The dry-side target peak was zero on each renderer.
- **Flux and actual terrain.** Mean flat-frame flux at 64 × 64 and 96 × 96 rays was 1.0039 and 1.0031 on Compatibility and 1.0000 and 0.9994 on the two Vulkan modes. With waves the Compatibility fixture brightened 69,751 native framebuffer pixels over the unprojected bed. A changed sun direction affected 117,242 pixels, a changed wave time affected 91,087, and the different bed depth changed 64,670 irradiance texels. The Vulkan results are in the reports.
- **Storage precision.** On the sampled slope, maximum reconstructed RG8 height error was 0.00000152 source units across a 0.2-unit span. Mean irradiance difference for packed versus float receiver height was roughly 0.0000043. For a shallow-bed frame, packed accumulation differed from HDR by 0.0071 mean and 0.0445 peak normalized flux on both Vulkan modes. Under stronger focusing, the floating map reached 8.41 while the packed map reached its cap of 4 at 981 texels out of 65,536. Strong-frame mean error was 0.0219, with a 4.41 peak error. Compatibility used the packed target and reached its cap at 977 texels.
- **Lifecycle.** Moving the overhead camera moved the local texture window without changing ray count. Changing terrain LOD kept ray count fixed. Installing new authored terrain rebuilt the height texture once. Clearing/reinstalling terrain and disabling/restoring the source sun retired and then restored the active irradiance. The receiver packing/float build pair at 65 × 65 took about 36–39 ms on this host, separate from per-frame tracing.

| Native bed without projected light | Projected bed at wave time 1.25 |
| --- | --- |
| ![Native terrain without projected light](evidence/compatibility/bed-unlit.png) | ![Animated refracted sunlight on the bed](evidence/compatibility/bed-time-125.png) |
| **Shallow receiver** | **Wet and dry shore** |
| ![Shallow bed](evidence/compatibility/bed-shallow.png) | ![Wet and dry shoreline](evidence/compatibility/bed-shoreline.png) |

The timed fixture used the 480 × 420 native scene, a 256 × 256 irradiance target, a 65 × 65 float receiver height texture, 4,096 rays, at most 8,192 submitted carrier triangles and one additive batch. Each format used ten warmup frames followed by the same 32 fixed wave times. Camera and sun were held fixed. Target GPU timings include the Godot canvas viewport work. Delivered rates are whole-frame, display-paced measurements, and target GPU times are unavailable on Compatibility.

| Backend / target | Target CPU p50 / p95 (ms) | Target GPU p50 / p95 (ms) | Delivered FPS | Frame interval p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Compatibility RGBA8 | 0.12 / 0.26 | unavailable | 120.0 | 13.75 |
| Forward+ RGBA16F | 0.04 / 0.06 | 1.00 / 1.09 | 60.0 | 19.64 |
| Forward+ RGBA8 | 0.04 / 0.06 | 0.94 / 2.00 | 60.0 | 20.24 |
| Mobile RGBA16F | 0.04 / 0.06 | 0.97 / 1.16 | 60.1 | 17.56 |
| Mobile RGBA8 | 0.04 / 0.06 | 1.01 / 1.15 | 60.1 | 17.79 |

Target payload was 256 KiB packed and 512 KiB HDR, excluding engine attachments and caches. Process-wide video memory was about 24.6 MB Compatibility, 36.3 MB Forward+ HDR and 26.6 MB Mobile HDR. Float retained brighter focused peaks with similar median GPU cost in this fixture. The results cover one GPU and scene. Android hardware, Intel graphics, XR, Windows/Linux graphics and larger performance workloads remain unverified for this pass.

Both ordinary-example smoke modes passed. The pinned graphical Estragon workbench rendered ground inspection in its shared native viewport, and the signed standalone macOS Compatibility game fixture passed the numerical and native rendering checks without Estragon. The headless #19 reflection regression passed. [Workbench log](evidence/workbench.log), [export report](evidence/export/report.json), [reflection regression](evidence/reflection-regression.json).

![Native Estragon ground-inspection capture](evidence/workbench.png)
