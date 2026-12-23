# Experimental scene-integrated GPU water

The #92 continuation applies the frozen reference's nearest-depth and single optical-resolve strategy to the shared Godot addon. `BezierWater3D.OpticalMode.GPU_RESOLVED` selects it on a graphical, single-sample Forward+ camera. The production node still defaults to `RESOLVED`. The existing material path remains available without the experiment, including on Compatibility. Mobile, MSAA, XR, reference-triangle mode and a second direct water effect on one camera are outside this prototype. Unsupported configurations expose their reason through `optical_capabilities()`.

## Passes and resources

```mermaid
flowchart LR
  Terrain[Native terrain, shadows and ordinary opaque meshes] --> Scene[Godot scene color and reverse-Z depth]
  Projected[Projected-light ray accumulation] --> Terrain
  Mirror[Clipped adaptive reflection viewport] --> Resolve
  Plan[Existing water culling, density and joined edges] --> Charts[Retained chart buffer and index grids]
  Wave[Shared analytical wave spectrum and phase] --> Depth
  Wave --> Resolve
  Charts --> Depth[Water-only raster depth]
  Scene --> Snapshot[GPU opaque color and depth snapshot]
  Snapshot --> Resolve[One nearest-visible optical triangle]
  Depth --> Resolve
  Resolve --> Attachments[Godot scene color and merged reverse-Z depth]
  Attachments --> Transparent[Ordinary transparent objects and scene post-processing]
```

| Frozen procedure | Shared addon candidate |
| --- | --- |
| `drawWaterTiles` and `waterDepthOnly` submit adaptive displaced carriers | Uses the same water-node cull, density budget, joined boundaries and animated height as the current native path. Explicit indexed raster uses a compact four-integer chart record. The current native indexed surface samples remain the depth geometry, so carrier construction is still a native adaptation of the original tangent tiles. |
| `resolveWater` resolves nearest water against opaque scene depth once | Water-only D32 depth clears to reverse-Z far. One triangle compares nearest water against an immutable snapshot of the real opaque attachments and evaluates optics only on surviving pixels. It writes original raster depth into the engine attachment for subsequent native depth tests. |
| Visible-interface reconstruction and wave, refraction, reflection and attenuation | The RD resolve reconstructs the sampled interface from native depth and the engine's render projection. Native spatial and RD paths share the wave and optical shader kernels. Authoring color, absorption, tint, reflection and sun parameters remain independent. |
| Reflected view, cached shadow map and projected-light trajectories | Reflection stays live and shares the existing clipped, adaptive native mirror path. Godot still owns ordinary scene shadows. Projected receivers retain their ray budget and use the same phase as water. The previous stock Compatibility point-carrier probe failed at shader compilation. |

[World Explorer v9 pass scheduling](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L806-L881) · [Earlier resolved-water implementation](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-Resolved-Water.html#L652-L679) · [Compatibility point probe](pacing.md#reference-point-primitive-probe)

The camera-local effect publishes immutable chart and parameter snapshots from the scene thread. The render callback creates and frees device resources on the rendering thread. It uploads the chart table only when the retained submission changes and reuses index buffers by density. Scene attachment RIDs are borrowed during the callback, and size or attachment replacement rebuilds private framebuffer state. The device schedules dependencies between snapshot, depth and optical draws through the declared sampled and attachment resources. There is no runtime GPU-to-CPU readback. The GPU snapshot is an explicit raster copy because stock single-sample scene attachments do not carry transfer-source flags, and sampling the same attachment being written would create texture feedback. Forward+ uses the engine's single-sample render projection with reverse-Z and jitter already applied. MSAA would require a tested rule for both the multisample depth attachment and the opaque resolve, so it selects the existing path. [Godot compositor](https://docs.godotengine.org/en/stable/tutorials/rendering/compositor.html) · [Pinned scene callback order](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L2367-L2428) · [Pinned texture usages](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp#L795-L835) · [Pinned projection implementation](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/storage_rd/render_scene_data_rd.cpp#L42-L68).

## Repeat the checks

Use the [pinned Godot and Estragon staging and signed export commands](README.md#reproduce-the-timed-runs). Launch the two binaries individually. Use the modeler's actual maximized subviewport size for the game and for the pinned v9 browser. Append `--performance-sustained` after `owner` for three 90-frame repeats. For a same-backend control omit `--performance-gpu-water`. For the Compatibility control omit the renderer and driver overrides as well.

```sh
yarn water:optics-check "$GODOT" "$ROOT/gpu-optics" render forward_plus
yarn visual:native "$GODOT" "$FIXTURES" "$ROOT/gpu-visual" forward_plus generated gpu-water
yarn visual:compare "$BROWSER_CAPTURES" "$ROOT/gpu-visual/captures"
mkdir "$ROOT/gpu-modeler" "$ROOT/gpu-game"
"$ROOT/modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- --performance-proof "$ROOT/gpu-modeler" '' --performance-gpu-water
"$ROOT/game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --rendering-method forward_plus --rendering-driver vulkan --resolution 2720x1796 --audio-driver Dummy -- --performance-proof "$ROOT/gpu-game" '' --performance-gpu-water
```

## Large-world allocation

The existing near-first allocator reserves the minimum density for every surviving chart, then spends the remaining cells in stable depth order. The large-world trace shows that the budget binds. Once distant charts can no longer spend an extra cell, reusing the current integer density cap skips recalculating the same square root for the budget-limited suffix. Density quantization, caster retention, tie order, seams and the hard cell budget are preserved. The focused native probe uses the actual generated 384-unit landscape and renders no frames during the measured planner calls. Run it against both staged revisions.

```sh
"$GODOT" --headless --path "$ROOT/projects/example" --script res://performance/planner_probe.gd
yarn lod:check "$GODOT" "$ROOT/lod" core
```

This change does not replace native terrain submission. The large-world readout attributes the main planner, group update, mirror and projected receiver costs separately. The main planner remains the dominant measured CPU component. Native shadows still render ordinary scene casters, and the point-trajectory optimization was not adopted. Moving that work to shader buffers would also need a depth, materials and shadow submission contract with the native scene. The current compositor does not schedule custom terrain into Godot's shadow passes.

In two quiet headless runs per revision, the baseline planner medians were 15.43 and 12.33 ms and the retained-cap medians were 13.90 and 12.89 ms. All 240 selection hashes were identical across the four runs. Timing variation overlaps, so the probe establishes equivalent allocation and fewer repeated cap calculations rather than an isolated speedup. [First baseline run](evidence/direct-gpu/bezier92-direct-planner-quiet-1-before.json) · [First retained-cap run](evidence/direct-gpu/bezier92-direct-planner-quiet-2-cap.json) · [Second retained-cap run](evidence/direct-gpu/bezier92-direct-planner-quiet-3-cap.json) · [Second baseline run](evidence/direct-gpu/bezier92-direct-planner-quiet-4-before.json).

## Visual and native integration results

On the Radeon, the 640 × 420 Forward+ test preserved foreground mesh color, projected the submerged red mesh through the water, rejected a later transparent mesh behind the GPU-written depth, and left the other viewport independent. The orthographic experimental image differed from the native material pass by mean normalized RGB error 0.00000480. The perspective grazing comparison measured 0.000000219. The suite also exercised the explicit MSAA fallback and resource teardown. The mirror input uses the same sRGB texture view as a Godot `source_color` sampler, which corrected a visible reflection tint error during development. Combining arbitrary camera and world-environment compositor chains was outside this validation. [Numeric optics report](evidence/direct-gpu/optics.json) · [Native depth and grazing captures](evidence/direct-gpu/scene-integration.jpg).

The unchanged browser comparison accepted all 16 fixtures on the experimental Forward+ path and the current Compatibility baseline. The experimental small-scene close views measured 12.23 and 15.44 RGB levels of mean absolute error against their limit of 32. The generated Mobile visual baseline and Compatibility reflection, projected light, filtered receivers and quality tests passed. Compatibility had no direct GPU trial because it has no global RenderingDevice compositor. Mobile, other GPUs and other platforms were not validated for the experimental execution path. [Experimental visual comparison](evidence/direct-gpu/visual-candidate-comparison.json) · [Compatibility comparison](evidence/direct-gpu/visual-compat-comparison.json) · [Mobile baseline](evidence/direct-gpu/visual-mobile.json.gz).

The signed game also ran the dedicated close path under Instruments. Host intervals in that instrumented run were 16.66 / 17.02 / 17.46 ms (p50 / p95 / p99). Four consecutive central display-wide buckets recorded 60, 59, 60 and 59 surface swaps. The client-presented-handler table supplied no per-app rows. These display-wide observations include benchmark transitions, so they do not establish app-specific presentation percentiles. [Display table](evidence/direct-gpu/display-swaps.xml) · [Client table](evidence/direct-gpu/client-presentation.xml) · [Instrumented host report](evidence/direct-gpu/presentation.json.gz).

## Signed Radeon timing

Both signed hosts used Vulkan on the Radeon Pro 5300M and the same 2720 × 1796 framebuffer. The modeler was maximized. The comparison uses the existing native optical pipeline on Forward+ as the same-backend control. Compatibility at `2b6a70e` and the frozen v9 physical browser are separate comparisons. The host figures below are render-completion intervals in milliseconds (p50 / p95 / p99).

| Workload | Forward+ modeler baseline | Experimental modeler | Forward+ game baseline | Experimental game |
| --- | ---: | ---: | ---: | ---: |
| Overview orbit, sustained | 16.66 / 16.94 / 17.32 | 16.66 / 17.07 / 17.31 | 16.66 / 17.18 / 17.31 | 16.65 / 17.25 / 17.45 |
| Close orbit, sustained | 19.39 / 20.34 / 20.54 | 17.95 / 19.18 / 19.46 | 17.52 / 18.39 / 18.56 | 16.66 / 17.09 / 17.37 |
| Pan and zoom, sustained | 16.65 / 17.23 / 20.40 | 16.65 / 17.02 / 17.32 | 16.65 / 17.19 / 17.37 | 16.66 / 17.18 / 17.36 |
| Original basin orbit | 16.65 / 17.07 / 17.45 | 16.65 / 17.09 / 17.39 | 16.64 / 17.07 / 17.71 | 16.66 / 17.06 / 17.19 |
| Seeded lake orbit | 16.63 / 17.04 / 17.09 | 16.65 / 16.98 / 17.21 | 16.65 / 17.17 / 17.45 | 16.67 / 17.11 / 17.27 |
| Large-world orbit | 55.83 / 61.98 / 64.89 | 53.45 / 55.38 / 56.72 | 52.53 / 57.59 / 58.75 | 52.53 / 55.09 / 55.70 |

The experimental sustained close run averaged 17.82 ms in the modeler and 16.66 ms in the game across 270 samples each. Fresh frozen v9 averaged 16.67 ms per refresh-paced callback on the same close path with p50 / p95 / p99 of 16.60 / 18.00 / 18.70 ms. Its GPU timer and browser callbacks are different metrics from native host intervals. The largest first moving interval in the experimental overview, close and pan repeats was 16.86 ms. Compatibility at `2b6a70e` measured close p50 / p95 / p99 of 13.28 / 17.92 / 30.31 ms in the modeler and 13.29 / 18.01 / 31.35 ms in the game, with longer tails. [Prior Compatibility measurements](pacing.md#sustained-owner-motion).

The experimental game close orbit used median GPU timestamp intervals of 0.60 ms for the opaque snapshot, 0.13 ms for water depth and 1.73 ms for the single optical resolve. In the large orbit those intervals were 0.86, 1.19 and 1.51 ms. Large-orbit main terrain planning cost 19.47 ms out of 24.54 ms inclusive update, versus 19.79 and 24.57 ms in the same-backend control. The mirror update cost 4.36 ms inclusive. These counters do not isolate native shadow GPU cost. The browser averaged around a refresh interval even in large-world orbit, so the direct water pass does not close the large-world gap. The effect retains three full-size private attachments for the snapshot and water depth and uses one snapshot, one resolve, and one indexed draw per active density for depth.

The experimental modeler and game had comparable main viewport close-orbit GPU medians of 11.62 and 11.85 ms. The modeler allocated about 525.5 MB of reported video memory versus 470.1 MB in the game. The remaining host timing difference is outside the measured direct resolve itself. The measurements do not isolate a single workbench or presentation bottleneck.

- [Signed modeler baseline](evidence/direct-gpu/modeler-baseline-matched.json.gz) · [Experimental modeler](evidence/direct-gpu/modeler-candidate-matched.json.gz) · [Baseline sustained](evidence/direct-gpu/modeler-baseline-sustained.json.gz) · [Experimental sustained](evidence/direct-gpu/modeler-candidate-sustained.json.gz)
- [Signed game baseline](evidence/direct-gpu/example-baseline-matched.json.gz) · [Experimental game](evidence/direct-gpu/example-candidate-matched.json.gz) · [Baseline sustained](evidence/direct-gpu/example-baseline-sustained.json.gz) · [Experimental sustained](evidence/direct-gpu/example-candidate-sustained.json.gz)
- [Browser owner](evidence/direct-gpu/web-owner.json.gz) · [Browser sustained](evidence/direct-gpu/web-sustained.json.gz) · [Browser original basin](evidence/direct-gpu/web-original-basin.json.gz) · [Browser seeded lake](evidence/direct-gpu/web-seeded-lake.json.gz) · [Browser large-world](evidence/direct-gpu/web-large-world.json.gz)

The contact sheets show the frozen browser and the stock Forward+ modeler on top, with the experimental modeler and game below. [Overview](evidence/direct-gpu/owner-orbit.jpg) · [Close shore](evidence/direct-gpu/owner-close-orbit.jpg) · [Pan and zoom](evidence/direct-gpu/owner-pan-zoom.jpg) · [Original basin](evidence/direct-gpu/original-basin-orbit.jpg) · [Seeded lake](evidence/direct-gpu/seeded-lake-orbit.jpg) · [Large world](evidence/direct-gpu/large-world-orbit.jpg) · [Full-size image errors](evidence/direct-gpu/modeler-native-rgb-mae.txt).

## Disposition

Keep the direct GPU resolve opt-in. It preserves the scene-depth integration and recovers the reference's single visible-surface optical draw. It brings the signed game's sustained close path to the refresh cadence in host timings. The maximized modeler and the large-world orbit still miss #92's performance gate. Retain the native production default and do not use the direct prototype as a reason to change backend support. Further recovery needs evidence on the modeling application's remaining overhead and the large-world terrain planner and submission path before choosing another material renderer substitution.

The Linux headless material check and a fresh local reproduction hit a Godot editor UI thread error after importing two raw GLSL probes from other terrain suites. The material test project now stages its own scene and script with the full addon. Other suites keep their GLSL fixtures, and the material checks retain their import steps and strict error handling.
