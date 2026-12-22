# Bézier Splatting

**Mathematical surface modelling and adaptive GPU rendering for Godot.** A PaperCraft Games project progressing from research into a standalone native modelling application and a shared, independently installable Godot runtime addon.

The editor will be a desktop Godot export built with [Estragon](https://github.com/papercraftgames/Estragon) and Gogo/GGX, using the same typed-GDScript/shader runtime as ordinary games. Author Bézier terrain and water first, then arbitrary XYZ patch objects — control nets, extrusion, profile modelling, refinement, sculpting, materials and reusable assets. Authoritative mathematical geometry stays separate from adaptive render samples and independent gameplay collision.

**Current status:** The original browser research and reproducible golden scenes are implemented; native Godot/standalone editor and arbitrary-object production capabilities are planned, not yet shipped. No universal rendering speed or hardware compatibility is claimed.

- [Product architecture](docs/ARCHITECTURE.md) and [decision records](docs/DECISIONS.md)
- [Live development roadmap](https://github.com/resistdesign/bezier-splatting/issues/1) and [dependency-ordered execution plan](docs/EXECUTION_PLAN.md)
- [Contributor guide](CONTRIBUTING.md) and [agent rules](AGENTS.md)
- [Native build, CI and offline packaging](docs/build/README.md)
- [Frozen golden scenes and research evidence](docs/goldens/README.md)
- [Native Godot rendering and Estragon viewport spike](docs/native-rendering/README.md)
- [Portable scene, terrain and geometry contract](docs/asset-format/README.md)
- [Shared bicubic evaluator and numeric verification](docs/geometry/README.md)
- [General XYZ surface native proof](docs/general-surface/README.md)
- [Deterministic native landscape generation](docs/landscape/README.md)
- [Installable terrain addon and import workflow](docs/addon/README.md)
- [Native fixed-density terrain splatting](docs/terrain-rendering/README.md)
- [Camera-adaptive terrain LOD and culling](docs/terrain-lod/README.md)
- [Terrain carrier seams, coverage and depth](docs/terrain-seams/README.md)
- [Native terrain lighting and scene integration](docs/terrain-lighting/README.md)
- [Terrain material layers and painted textures](docs/terrain-materials/README.md)
- [Terrain collision and continuous surface queries](docs/terrain-physics/README.md)
- [Native terrain draw grouping and GPU layout](docs/terrain-batching/README.md)
- [Terrain runtime API, reload and ownership](docs/terrain-runtime/README.md)
- [Analytical water geometry and runtime queries](docs/water-geometry/README.md)
- [Native resolved water optics and depth composition](docs/water-optics/README.md)
- [Filtered underwater sunlight and native receivers](docs/filtered-receivers/README.md)
- [Runtime quality profiles and pass lifecycle](docs/quality-profiles/README.md)
- [Standalone terrain workbench](docs/workbench/README.md)
- [Editable document, undo and portable composition](docs/document-model/README.md)
- [World Explorer browser and native visual regression](docs/visual-parity/README.md)
- [Planar water reflection and cache controls](docs/water-reflection/README.md)
- [Projected sunlight on Bézier terrain](docs/projected-light/README.md)

The production stack is native Godot with typed GDScript and shaders, and Estragon/Gogo/GGX for the standalone editor. Rust acceleration is conditional on measured benefit and owner approval. Contributor verification uses TypeScript ESM, Node 24.16.0 and Yarn 1.22.22. Follow the [native build guide](docs/build/README.md) for routine headless verification. The [golden guide](docs/goldens/README.md#current-contributor-workflow) covers browser and native EGL reproduction from a full checkout.

## Historical browser research

The following historical record is retained, including original experiment commands, settings and measurements. It describes the WebGL prototypes, not the production stack. 

An experimental rendering pipeline for bicubic Bézier heightfield patches, rendered with GPU-generated oriented surface splats at runtime instead of storing a triangulated terrain mesh or baked point cloud.

![Software-rendered prototype](docs/preview.png)

## Try it

Open [Bezier-Splat-Lab.html](Bezier-Splat-Lab.html) locally in a browser with WebGL 2 hardware acceleration enabled. No packages, build step, or server are required. Orbit the camera, zoom, change sampling density and splat radius, compare the splat/triangle modes, and toggle shadows and planar reflections.

## Prototype generations

- [Original lab](Bezier-Splat-Lab.html) — baseline circular splats, procedural triangles, and isolated samples.
- [Uncapped timing lab](Bezier-Splat-Lab-Uncapped.html) — preserves the original rendering modes with asynchronous GPU timer instrumentation and an estimated GPU-only throughput metric.
- [Optimized v1](Bezier-Splat-Lab-Optimized.html) — tiled tangent-plane splats, interpolated analytical normals, front-to-back submission, reflection reuse, and asynchronous GPU timing. Preserved as a separate milestone.
- [Adaptive v2](Bezier-Splat-Lab-Adaptive.html) — adds curvature-aware projected sampling, conservative patch frustum culling, Horner-form Bézier evaluation, and optional water-first depth rejection. V1 and the original baselines remain selectable. The projected error target is a heuristic; tangent splats do not guarantee watertight coverage.

- [Caustics v3](Bezier-Splat-Lab-Caustics.html) — adaptive v2 plus transparent water, a cached submerged terrain color/depth pass, depth reconstruction, animated wave-driven light concentration, depth-dependent absorption and caustic intensity control. The effect approximates refracted sunlight with a small-slope wave Jacobian rather than tracing light paths. Reflection and underwater passes refresh when the view or scene changes, while the water and caustics animate every frame. Both use 70% resolution per axis. Previous prototypes remain separate.

- [Projected light v4](Bezier-Splat-Lab-Projected-Light.html) — physically motivated forward projection of refracted sunlight into a 384 × 384 world-space irradiance texture. A shared procedural wave surface refracts discrete light samples via Snell's law. The light rays intersect a 256 × 256 packed-height texture sampled from the Bézier patches, rejecting dry entry points and applying terrain shadow visibility. Additively accumulated ray splats create concentrated bright light and light-depleted regions. The cached submerged color/depth buffer stores a direct-light fraction so both effects modulate terrain illumination without regenerating the receiver geometry each frame. Independent caustics/depletion controls, light-ray sampling density, and a dry-ground inspection mode are provided.

- [Grounded light v5](Bezier-Splat-Lab-Grounded-Light.html) — moves all underwater receiver lighting into the main terrain material, including projected caustics, wave light depletion, landscape shadow visibility, and wavelength-dependent sunlight attenuation. Both normal and inspection views shade the same terrain. Transparent water reads the already-lit full-resolution scene color and depth, rejects occluded water fragments, and composites mild depth-aware refraction, viewing-path attenuation and planar reflection. The reflection cache stays in place; the former cached unlit underwater buffer is replaced by the full-resolution scene target. Water-first depth rejection works only with opaque water. Water tint and refraction distortion have independent controls.

- [Splatted water v6](Bezier-Splat-Lab-Splatted-Water.html) — adds moving water geometry made of independently generated tangent-plane tile splats, evaluated from the same analytical wave height and slope field as the refracted light samples. The water surface uses its own adaptive curvature/error sampling, conservative dry-patch and frustum rejection, and hardware depth testing between splats plus depth-aware terrain occlusion. Wave amplitude, water sample resolution and error target can be adjusted. Water splats are counted separately from terrain splats. The flat two-triangle surface remains a selectable comparison mode.

- [Resolved water v7](Bezier-Splat-Lab-Resolved-Water.html) — separates transparent displaced-water visibility from optical shading. A depth-only splat pass resolves the nearest water surface, followed by a full-resolution composite that reconstructs the visible water position and evaluates reflection, refraction, and attenuation once per visible water pixel. Direct splat shading and the flat plane remain selectable. Terrain lighting and wave geometry are unchanged.

- [Terrain generator v8](Bezier-Splat-Lab-Terrain-Generator.html) — deterministic seeded landscapes, selectable relief, feature size, detail and Bézier grid density. Rebuilds continuous bicubic heightfield patches and collision samples; exports both as `bezier-terrain-v1` JSON. Retains the resolved-water and projected-light pipeline.

- [World explorer v9](Bezier-Splat-Lab-World-Explorer.html) — world sizes from 24 × 24 to 384 × 384 units (up to 256× the original area), up to 96 × 96 patches and 147,456 height coefficients, scalable water and height-receiver maps, localized caustic projection, terrain culling, and ground-plane camera panning (Shift+drag, middle/right drag, or two-finger pan). Export includes coordinate-system metadata, the patch coefficients, and independent heightfield collision samples. Blender and Godot would require a compatible renderer/importer; the JSON is not a native renderer or a mesh.

### World explorer v9 verification

JavaScript syntax and mocked WebGL/DOM integration tests passed for all five world sizes, continuity, collision sample consistency, panning, camera reset, reflection cache invalidation and JSON export. Recorded rendering calls were replayed successfully in native Mesa GLES for 24- and 96-unit worlds, including water modes and panning. The maximum world size was exercised in the JavaScript test, not benchmarked on physical hardware. Large overview views can be more expensive; localized caustics trade distant coverage for nearby detail.

The [golden scene guide](docs/goldens/README.md) pins the historical prototypes and provides reproducible terrain exports, analytic samples, browser and native software captures, and a matched splat/triangle comparison.

### Resolved water v7 verification

All 15 GLSL programs compiled and linked with native Mesa EGL. The Node mock tests verify both water rendering paths, unchanged sample counts, cache behavior, and independent GPU timing. Fixed 900 × 650 view, cached planar reflection, 57,168 terrain splats, identical water geometry and animation phase, median of seven interleaved timed frames per method:

| Wave amplitude | Water splats | Direct shading | Resolved shading | Frame-time reduction |
| --- | ---: | ---: | ---: | ---: |
| 1 | 26,960 | 65.87 ms | 48.71 ms | 26% |
| 3 | 51,200 | 80.57 ms | 65.02 ms | 19% |

Mean absolute RGB error between the paired images was below 0.003 on a 0–255 scale. These are software-renderer measurements (LLVMpipe), not physical Intel GPU results. The new full-resolution depth target adds memory and rasterization overhead; the net benefit depends on coverage, overlap, and hardware. Experimental more aggressive dry-tile culling is not included.

### Splatted water v6 verification

All thirteen production shader programs compile and link in Mesa EGL. Native rendering confirms the animated water and submerged lighting. A constant-color geometry-only test with identical patch coverage and fixed sampling changed 1,401 silhouette pixels when wave amplitude changed from zero to three, and 2,758 silhouette pixels between two animation times. Thus the water geometry actually displaces independently of reflection or normal shading. The mock WebGL/DOM test verifies the new sampling controls, flat baseline, inspection and reflection-cache behavior. Software-rendered water geometry increases the workload compared with a flat plane; real UHD 610 testing is needed. Planar reflection is still approximated at the mean water level, even when the wave geometry is displaced, and the error target is a sampling heuristic, not a watertightness guarantee.

### Grounded light v5 verification

All twelve GLSL programs compile and link in native Mesa EGL. A fixed-view 900 × 650 software render confirms brightened, darkened, animated and tinted terrain receiver pixels in the dry inspection view, and lighting changes that remain visible through transparent water. The mock WebGL/DOM test confirms the receiver is lit in both visual modes, the opaque-water path remains selectable, and reflection caching is independent of the light controls. The extra work of shading the submerged terrain at full resolution and compositing the scene may increase GPU time; physical UHD 610 measurements have not yet been made for this revision. The wave shadows are refractive light depletion rather than geometric wave occlusion; attenuation and refraction are approximate.

### Projected light v4 verification

All thirteen shader programs compiled and linked on Mesa LLVMpipe, and a native EGL render with the water hidden confirmed that both brightening and darkening affect the actual ground. At 900 × 650, comparing identical camera views with independent light toggles and the default 192² ray grid, 29,267 receiver pixels brightened by more than five RGB intensity levels on average, 68,274 darkened by more than five, and 89,884 changed by more than five (mean absolute RGB difference) between two animation times. These are software-rendering validation measurements, not hardware performance results. The Node mock test verifies the new controls, cache independence, and scheduling.

The projection approximates single-bounce sunlight using a discretized heightfield and finite ray-marching steps; wave light depletion is refractive redistribution, not geometric self-shadowing of opaque waves. The water silhouette remains planar. The texture is normalized and clamped, and does not model exact optical energy conservation or fully correct refracted viewing rays. All earlier prototypes are retained for comparison.

### Caustics v3 verification

All twelve shader programs compiled and linked in a Mesa LLVMpipe EGL context. Native renders with caustics on/off and at different animation times confirmed the underwater effect; a mock WebGL/DOM test verified all five representations, water-pass cache invalidation, inverse view-projection math, and independent timer scheduling. The native experiment uses a cached reflection and submerged-depth pass; its elapsed times are software-renderer measurements, not an Intel UHD 610 GPU benchmark. Physical hardware testing is still needed.

### Adaptive v2 physical GPU observation

December 19, 2026 — Intel UHD Graphics 610 (Comet Lake-S integrated graphics, i915), Ubuntu, Chrome/WebGL 2, full render resolution (100% quality setting).

| Metric | Observed value |
| --- | ---: |
| Display FPS | **60** |
| GPU time per frame | **12.38 ms** |
| GPU-only throughput estimate | **81 FPS** |
| Main-pass splats | **105,488** |
| Visible patches | 35 / 36 |
| Height coefficients | 576 (2.25 KiB of coefficient data) |

Settings: max sample resolution 64, tile half-width 0.80, projected height-error target 0.35 px, interpolated analytical normals, adaptive sampling, offscreen patch culling, water-first depth rejection, terrain shadow mapping, and planar water reflections all enabled. Reflection reuse was enabled; the observation was taken with the reflection texture cached and water animated.

This is a real-hardware screenshot observation reported by the tester, not a controlled timed benchmark. The GPU-only FPS estimate excludes CPU and presentation overhead. Full resolution refers to the canvas's 100% render-quality setting, not a verified framebuffer dimension. Moving the camera or changing the scene forces the planar reflection to update.

### Adaptive v2 native software test

December 19, 2026. Same 900 × 650 camera view, maximum sample resolution 64, tile half-width 0.80, 630 × 455 continuously refreshed planar reflection and cached terrain shadow map. Mesa LLVMpipe (OpenGL ES 3.2); median of three timed frames following warmup. The harness does not cull patches or cache the reflection, so these numbers isolate the new sampling, polynomial evaluation, and water-first ordering in a limited software test.

| Mode | Main-pass splats | Median frame time |
| --- | ---: | ---: |
| Optimized v1 | 63,808 | 71.99 ms |
| Adaptive v2 (0.35 px target) | 33,488 | 47.59 ms |

The v2 test submitted approximately 48% fewer splats and used 34% less frame time in this configuration. This is not a physical-GPU benchmark or a guaranteed quality/performance advantage.

## Prototype architecture

- 36 bicubic Bézier heightfield patches, derived from a shared Catmull–Rom grid (C1 continuity).
- 16 single-precision height coefficients per patch (576 coefficients; 2.25 KiB for the coefficient values alone).
- The vertex shader evaluates parametric positions and derivatives and creates oriented elliptical splats using instanced quad carriers; the fragment shader masks their footprints and evaluates surface normals, material texture, and lighting.
- The hardware depth buffer resolves overlapping splats and other scene geometry.
- Per-patch distance-based sampling and adjustable footprint size.
- Planar water reflection and cached terrain shadow map; both render the same mathematical geometry.
- Independent 13 × 13 collision heightfield data (not a physics simulation).
- A procedurally generated triangle baseline for comparison; neither method stores a high-resolution terrain mesh.

## Initial benchmark

December 19, 2026. Mesa LLVMpipe software rendering (OpenGL ES 3.2), AMD EPYC 9V74 host, 9 logical CPUs exposed. No physical GPU was available. Native EGL harness, 900 × 650 main framebuffer, 630 × 455 reflection framebuffer. Fixed sample count per patch; terrain shadow map cached. Six timed frames per mode after warmup, median elapsed frame time including GPU/renderer completion.

| Samples per patch axis | Splats (main only) | Triangles (main only) | Splats (with reflection and water) | Triangles (with reflection and water) |
| --- | ---: | ---: | ---: | ---: |
| 16 | 10.80 ms | 7.12 ms | 14.09 ms (~71 FPS) | 8.31 ms (~120 FPS) |
| 32 | 23.52 ms | 17.31 ms | 32.69 ms (~31 FPS) | 22.46 ms (~45 FPS) |
| 64 | 54.75 ms | 35.15 ms | 105.51 ms (~9.5 FPS) | 74.00 ms (~13.5 FPS) |

Splatting was slower than the triangle baseline in this small software test. These numbers are not hardware GPU measurements or evidence of a general performance advantage. The current method uses two carrier triangles per splat, trading persistent geometry storage for procedural evaluation and overlapping fragment coverage.

## Historical headless experiments (archived tooling)

Use the current [Yarn commands](docs/goldens/README.md#current-contributor-workflow) for golden verification. The commands below describe the earlier standalone experiments at the [pre-#45 snapshot](https://github.com/resistdesign/bezier-splatting/blob/5f381ec44f58b2fdb69ecf7c484a52fc9bf8a2ed/README.md#headless-experiments). PR #45's separate Python/CommonJS golden harness has its own [pinned checkout and instructions](https://github.com/resistdesign/bezier-splatting/blob/751ecbf379b93b9894eec0970536b19b63017dea/docs/goldens/README.md#reproduce-from-a-checkout).

From this repository's root, on Linux with EGL/GLESv2 (Mesa), Python 3, NumPy and Pillow installed:

```sh
python3 experiments/egl_test.py
python3 experiments/egl_bench.py
python3 experiments/egl_adaptive_bench.py
python3 experiments/egl_caustics_bench.py
node experiments/test-lab-caustics.cjs
python3 experiments/egl_projected_light.py
node experiments/test-lab-projected.cjs
python3 experiments/egl_grounded_light.py
node experiments/test-lab-grounded.cjs
python3 experiments/egl_splatted_water.py
node experiments/test-lab-water-splats.cjs
python3 experiments/egl_resolved_water.py
node experiments/test-lab-resolved-water.cjs
```

The native harnesses compile and link GLSL programs extracted from the HTML, verifies all 60 shared patch boundaries for C1 continuity, and renders the splat, triangle, and isolated-sample modes. The initial benchmark compares both baseline renderers; the adaptive benchmark compares the tiled splat generations. The caustics benchmark renders opaque, transparent, and animated underwater lighting variants and writes PNG previews to the system temporary directory. The Node script mocks WebGL and the DOM to test scheduling and cache transitions. These scripts use a native EGL context, not a browser; the browser JavaScript was syntax-checked but not end-to-end tested in the initial environment.

## Original research follow-ups (historical)

- Run controlled physical-GPU benchmarks with fixed camera views and quality settings, profiling vertex work, fragment overdraw and shadow/reflection passes separately.
- Improved screen-space coverage, splat depth accuracy and elimination of tangent-plane artifacts.
- Adaptive sampling by projected footprint and curvature rather than distance alone.
- Procedural volumetric gradient ellipsoid splats.
- Approximate curved reflections with normal-directed sampling or clustered reflection planes.

This is a research prototype, not a production renderer or a claim of novelty.
