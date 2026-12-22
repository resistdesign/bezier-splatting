# Native nearest-water depth and optical composition (#18)

The shared `BezierWater3D` node now defaults to resolved optical composition. The standalone Estragon workbench and ordinary game mount the same native geometry and optical shaders. See [#17 geometry and queries](../water-geometry/README.md) for the accepted wave field, bounds, adaptive chart grid and historical opaque-geometry evidence.

Use the matched original-browser shoreline views, signed height and native opaque-depth probes when changing wave displacement, clipping or optics. [World Explorer regression guide](../visual-parity/README.md).

## Native pass architecture

Each visible chart shares its GPU-evaluated carrier mesh, wave state, edge lattice and transform between two Godot spatial materials. The first material executes in the transparent queue at priority −100 with native depth writes enabled. Its zero-alpha blend preserves scene color while the Godot depth buffer retains the nearest water sample or any closer opaque geometry. This is a depth-only operation in terms of its effect on the framebuffer. The public spatial shader path still submits a color blend, and its cost is measured.

The second material uses the identical vertex path, priority −99 and native depth testing with depth writes disabled. It samples the opaque scene snapshots from `hint_screen_texture` and `hint_depth_texture`. All water depths are submitted before the optical materials. Optical fragments behind the nearest depth fail the native test, leaving the nearest surface to compose color. Joined cells avoid overlapping interiors at shared chart edges. There is no shader depth override or discard in the optical pass, allowing normal early depth testing. At exact depth ties and MSAA edges, coverage follows the backend's native sample and equality rules. GPU fragment invocation counts are unavailable through these viewport measurements.

Godot owns the active color/depth attachments and their opaque copies, including allocation, resize, render scaling, projection and per-viewport lifetime. The two materials are linked by a native `next_pass`, with global material priority determining pass ordering across batches. No external framebuffer, compositor overlay, scene duplication or shader read/write feedback is required. Render the opaque receiver geometry in the same viewport before the water. Ordinary opaque meshes, the shared Bézier terrain, and future opaque object surfaces all use the same color/depth receiver interface.

The direct reference uses the same optical code and displaced chart geometry with native depth writes in the one optical draw. It permits optical shading of multiple overlapping fragments before the final nearer depth is established. Flat comparison sets wave amplitude to zero. The geometry-only and opaque modes remain available.

## Optical model

- Reconstruct scene view positions using the sampled opaque depth and `INV_PROJECTION_MATRIX`. Reverse-Z clear depth is zero. Compatibility maps raw depth into the [−1, 1] clip range and Vulkan paths use [0, 1].
- Nearest-depth and color sampling use the same normalized opaque texel center. Native depth rejects foreground geometry; an additional view-depth test preserves opaque foreground color at resolved depth boundaries.
- Use the shared analytical wave normal to perturb the screen ray. Refracted samples must be inside the viewport and water footprint, behind the interface in view depth, and on the appropriate side of the analytical water surface in body-local coordinates. Invalid samples fall back to the original opaque receiver.
- Apply an approximate Beer-Lambert view-path attenuation, using the distance between visible interface and receiver, clamped to 12 world units. Color and absorption are configurable. Fresnel mixes the transmitted color with a neutral environment color, using the frozen prototype's 0.06 reflectance floor. Actual reflection textures remain #19. All measurements here have live reflection disabled.
- Two-sided water has a surface-only underside view. The normal is oriented toward the view and an above-interface receiver seen from below has no submerged receiver path. The camera can move through the interface. Eye-side underwater fog, precise air/water transition, total internal reflection, underwater volumes and physically exact refracted paths are follow-up work.

Refraction is a bounded screen-space approximation. Unseen geometry, transparent receivers and off-screen samples are unavailable from the opaque snapshot. Later transparent draws depth-test against the resolved water; a scene that needs translucent objects seen through water has to arrange its own future transparent receiver composition. Other materials that reserve render priorities −100 or −99 can interfere with water queue ordering. The water depth and optical queue is designed for one active camera per viewport and the existing nonoverlapping body contract. XR multiview, complex overlapping fluid volumes and general-object specific interaction remain unverified.

## Runtime controls

```gdscript
water.optical_mode = BezierWater3D.OpticalMode.RESOLVED # default
water.refraction_amount = 1.0
water.tint_enabled = true
water.absorption = Vector3(0.20, 0.07, 0.045)
water.reflection_fallback = Color(0.59, 0.75, 0.79)
print(water.optical_capabilities(), water.rendering_counts())
```

`DIRECT` selects the single optical draw and `OPAQUE` selects the accepted #17 geometry material. `flat` selects constant level in every mode. `geometry_only` continues to select the opaque constant-color silhouette diagnostic. The body exposes requested and effective optical mode, backend and depth availability in `optical_capabilities()`. Its counters include depth/optical/total submissions and total raster triangles across both passes. Existing geometry counts still describe the chart geometry per representation.

Mobile with 3D MSAA enabled uses the opaque geometry fallback, with a reason exposed by the capability API. Set the viewport to `Viewport.MSAA_DISABLED` for optical composition. Compatibility and Forward+ were measured at single sample and 4× MSAA. Changing mode or viewport capability rebuilds only the body's owned chart material chain. All materials and mesh resources release with the node/viewport, without borrowed device RIDs or per-frame readback in the production path.

## Reproduce verification

Pinned Godot `4.7.stable.official.5b4e0cb0f`, Node 24.16.0, Yarn 1.22.22 and Estragon SDK 0.1.0-beta.70. Use new output directories.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:optics-check "$GODOT" /tmp/optics-headless
yarn water:optics-check "$GODOT" /tmp/optics-compat render gl_compatibility
yarn water:optics-check "$GODOT" /tmp/optics-forward render forward_plus
yarn water:optics-check "$GODOT" /tmp/optics-mobile render mobile
yarn water:check "$GODOT" /tmp/optics-geometry-regression
yarn native:projects stage "$GODOT" /tmp/optics-example
yarn native:projects stage "$GODOT" /tmp/optics-modeler /path/to/estragon-0.1.0-beta.70.zip
"$GODOT" --path /tmp/optics-modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --capture /tmp/optics-workbench.png
yarn native:projects export "$GODOT" /tmp/optics-compat/project /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/optics-package
mkdir /tmp/optics-export-run
"/tmp/optics-package/BezierTerrain.app/Contents/MacOS/Bezier Water Optics" --audio-driver Dummy -- /tmp/optics-export-run packaged
```

The optical harness builds two actual SubViewport worlds with native textured terrain, displaced water, opaque red submerged prop, and moving opaque magenta foreground prop. It exercises resize, render scaling, MSAA changes, camera crossing, mode toggles and resource teardown. The exported fixture uses no Estragon SDK or modelling app. Headless lifecycle verification runs in native CI.

## Local acceptance

Physical Intel macOS 26.7.3 (25G342), Radeon Pro 5300M. Compatibility OpenGL 4.1 ATI-7.1.8, Forward+ and Mobile Vulkan 1.2.334. The [headless report](evidence/headless.json), [Compatibility report](evidence/compatibility/report.json), [Forward+ report](evidence/forward/report.json) and [Mobile report](evidence/mobile/report.json) contain no failures.

- **PASS** All three renderers: foreground interior unchanged against the water-hidden capture, zero magenta halo pixels outside the original foreground mask before and after movement. Submerged red prop remains visible, dry shoreline retains native terrain color, and adjacent submerged checker detail retains visible contrast (0.296/0.313/0.310 luminance difference for Compatibility/Forward+/Mobile). Refraction and attenuation toggles independently change the receiver pixels.
- **PASS** A late transparent magenta probe above the terrain but below water is visible without water and occluded with the resolved depth pass, despite the optical material's disabled depth writes. This directly checks the native depth attachment. The direct and resolved output images are pixel-identical (zero mean/max error) at the overhead and self-overlapping grazing views, on all three renderers.
- **PASS** Two independent viewports (640 × 420 and 320 × 240) yield zero changes in the second when the first hides water. Resizing to 512 × 384 and scaling to 0.65 changes 156,760/35,163/36,135 pixels from full scale; direct/resolved output error remains zero on each backend. The planner reports roughly 333 × 250 internal pixels; the upscaled readback remains 512 × 384.
- **PASS** 4× MSAA resolved optical path on Compatibility and Forward+, with visible submerged receiver. Mobile selects the explicit opaque fallback at 4× and restores optics at single sample. Camera crossing and underside surface remain renderable. Flat optical mode, reference switches and teardown verified, no engine/shader error or leak diagnostics in the native logs.

| Opaque receiver snapshot | Resolved water, reflection disabled |
| --- | --- |
| ![Opaque checker and props](evidence/compatibility/opaque-receivers.png) | ![Water over checker and prop](evidence/compatibility/resolved.png) |
| **Moving foreground** | **Grazing resolved, high wave amplitude** |
| ![Moved foreground](evidence/forward/moving-foreground.png) | ![Grazing water](evidence/forward/grazing-resolved.png) |
| **Late transparent probe, water hidden** | **Late transparent probe, water resolved** |
| ![Probe without water](evidence/compatibility/probe-no-water.png) | ![Probe occluded by native depth](evidence/compatibility/probe-resolved.png) |
| **Render scale 0.65** | **4× MSAA, Forward+** |
| ![Scaled water](evidence/forward/scaled-resolved.png) | ![MSAA](evidence/forward/msaa.png) |
| **Underside surface** | **Crossing interface** |
| ![From below](evidence/mobile/underwater-interface.png) | ![Crossing](evidence/mobile/crossing-interface.png) |

## Matched direct versus resolved cost

All comparisons use the 640 × 420 native viewport, same camera path, terrain texture, prop placement, wave time 1.25, amplitude 3, 64 water charts at 32 × 32 cells each (65,536 splats, 131,072 carrier triangles per geometry submission), no dry/view rejection, no live reflections. The grazing perspective camera produces projected self-overlap. A diagnostic-only additive coverage draw with the same vertex shader measures pixels above the maximum flat single-layer red value. It found 11,549/11,547/11,547 such pixels on Compatibility/Forward+/Mobile. Exact optical shader invocation counts are unavailable. Static and sinusoidally moving camera cases each warm 12 frames and measure 40 consecutive native frame completions and viewport CPU/GPU render timing. The water-hidden case measures the same opaque scene. The second viewport is disabled during benchmarks.

| Flat coverage | Overlapping wave coverage |
| --- | --- |
| ![Additive flat diagnostic](evidence/forward/coverage-flat.png) | ![Additive wave diagnostic](evidence/forward/coverage-waves.png) |

| Backend / view | Opaque CPU p50 / p95 (ms) | Direct CPU p50 / p95 (ms) | Resolved CPU p50 / p95 (ms) | Opaque GPU p50 / p95 (ms) | Direct GPU p50 / p95 (ms) | Resolved GPU p50 / p95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Compatibility static | 0.43 / 0.60 | 0.78 / 0.94 | 1.03 / 1.29 | unavailable | unavailable | unavailable |
| Compatibility moving | 0.41 / 0.59 | 0.71 / 1.11 | 0.93 / 1.40 | unavailable | unavailable | unavailable |
| Forward+ static | 0.19 / 0.25 | 0.31 / 0.41 | 0.38 / 0.47 | 1.15 / 2.10 | 2.32 / 3.12 | 2.99 / 4.80 |
| Forward+ moving | 0.17 / 0.20 | 0.27 / 0.33 | 0.31 / 0.38 | 1.27 / 2.60 | 2.75 / 4.14 | 3.28 / 4.06 |
| Mobile static | 0.13 / 0.18 | 0.27 / 0.31 | 0.33 / 0.39 | 0.51 / 2.57 | 1.38 / 1.76 | 2.20 / 3.40 |
| Mobile moving | 0.11 / 0.14 | 0.22 / 0.28 | 0.26 / 0.34 | 0.80 / 1.15 | 1.83 / 2.24 | 2.77 / 3.13 |

Native viewport render timing includes the complete viewport, including the opaque draw and snapshot copies. The water-hidden baseline provides an approximate incremental cost; it does not isolate individual GPU pass timestamps. Resolved submission has 64 depth and 64 optical draws and 262,144 water carrier triangles, while direct has 64 optical draws and 131,072 triangles. The engine reported 18/81/144 visible draws on Compatibility and Forward+, and 18/81/81 on Mobile (Mobile counts the next-pass differently). The recorded visible primitive totals are 32,792/161,816/290,840 across all three. Process-wide video memory was approximately 37.0 MB on Compatibility, 39.6 MB Forward+, and 32.8 MB Mobile for both optical modes, with the second viewport's retained allocations included. Full counts and frame interval percentiles are in the reports.

The median GPU cost of resolved versus direct increased by 0.67 ms static and 0.53 ms moving on Forward+, and 0.82 ms static and 0.95 ms moving on Mobile. Direct wins median GPU and CPU rendering cost in this fixture despite verified overlap. The extra native submission outweighs saved optical shading. Display-paced delivered FPS is roughly 120 Compatibility and 60 Vulkan for both modes. These small samples establish the depth composition behavior and its cost, with no claim of universal speedup or a shipping performance budget. #23 can select measured quality/pass policy; #35 owns broad physical hardware certification.

Android/Pixel hardware, Intel reference adapters, Windows/Linux graphical rendering, XR, and exported Forward+/Mobile application certification remain untested for this optical path. Linux headless CI is separate from GPU support.

**PASS** The ordinary native example and pinned Estragon/GGX headless smoke mounted the resolved water mode and verified depth submissions. The graphical workbench smoke passed with the shared terrain, existing prop and transparent water, [engine log](evidence/workbench.log).

![Actual native Estragon preview viewport](evidence/workbench.png)

**PASS** The official pinned macOS debug template exported the optical fixture to an independent locally signed app. Strict code signature verification passed. Its standalone Compatibility launch ran the same numerical, scene, viewport, overlap, reference and lifecycle harness with the packaged check enabled, including zero direct/resolved image error, zero moving/foreground halo pixels and zero second-view change. [Export report](evidence/export/report.json), [engine log](evidence/export/run.log), [native exported frame](evidence/export/resolved.png).

**PASS** The prior #17 water-geometry headless regression also passed. [Geometry report](evidence/geometry-headless-regression.json).

The prior #17 graphical Compatibility geometry regression passed as well, including flat/displaced silhouettes, indexed geometry comparison and shoreline culling. [Native geometry regression report](evidence/geometry-native-regression.json).
