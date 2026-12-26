# World Explorer execution and performance reference

The [reported lake investigation](reported-lake.md) records #100’s matched irradiance captures, interactive pacing tails and owner disposition items.

The [exact main and reflected planning report](exact-planning.md) covers #96's compact CPU planner, exact plane reduction and signed full-quality pacing after the [#94 ordered execution report](ordered-execution.md).

The [compatible materials report](compatible-materials.md) covers the water-independent shadow provider and stock-engine receiver contract. Use official pinned Godot and supported public APIs only. The modeler authors shared Bézier Splatting materials for terrain, XYZ surfaces and supported ordinary meshes. These materials opt independently into compatible light and effect services. Ordinary unmodified Godot materials retain native behavior. Cached shadow lighting is independent of water.

The [ordered terrain and retained shadow report](ordered-terrain.md) covers the opt-in explicit draw path and shared terrain shadow cache.

The [World Explorer v9 algorithm port](algorithm-port.md) traces the frozen procedures into the shared addon and records the signed Radeon results and remaining acceptance gates for #92.

The [direct GPU water report](direct-gpu.md) covers the opt-in scene-integrated RenderingDevice candidate authorized in #92.

The latest [close-orbit pacing report](pacing.md) contains the signed full-resolution comparisons, sustained runs, GPU-path probes and remaining acceptance gap.

The [PR #93 continuation report](continuation.md) covers the first-motion fix, retained terrain planning and the subsequent signed Radeon runs. The original before/after run below remains the first PR #93 checkpoint.

The pinned World Explorer v9 implementation defines the execution strategies as well as the scene inputs used for comparison. The full quality gate requires the actual reference browser output and matched native modeler and ordinary-game runs on the same physical device. Sample-count and elapsed-time reports annotate differences in native backend capabilities, cache behavior and pass design. [World Explorer v9 source](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html) · [#87 visual baseline](../visual-parity/README.md).

| Pass | Pinned implementation | Native baseline |
| --- | --- | --- |
| Adaptive terrain | Power-basis height evaluation, guarded tangent quads, conservative chunk/patch tests, near-side projected Taylor bound, four-step density quantization and front-to-back ordering. The fast normal path interpolates analytical vertex normals. [v9 planning and drawing](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L694-L752) | Shared adaptive planner and spatial MultiMesh groups preserve conservative coverage and joined analytical carriers. Godot submits opaque terrain, casts native shadows and integrates other scene geometry. Exact or interpolated normal selection remains available. Layered shading can evaluate the analytical jet per fragment. |
| Shadow | Cached terrain shadow texture refreshed after relevant scene/configuration changes. [v9 shadow scheduling](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L797-L835) | Godot owns scene shadows and keeps off-camera casters where required. The native camera and scene determine shadow submission, including ordinary meshes. |
| Reflection | A separate reflected pass uses its own projection and texture at 0.7 scale, with clipping and camera/scene cache keys. [v9 reflection target and refresh](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L679-L689) | A separate native viewport mirrors the camera and watches scene participants and materials. Baseline mirror terrain uses a fixed 16-or-lower grid with a cell budget. |
| Water | Independent wave grid and projected error with dry/frustum tests. Resolve nearest water depth, then sample the opaque scene and shade the surviving surface. [v9 water tiles and resolve](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L775-L881) · [Resolved Water v7](https://github.com/resistdesign/bezier-splatting/blob/28b926fd9822899d379ccbb968d5ed9ca066c05d/Bezier-Splat-Lab-Resolved-Water.html) | Joined wave cells use native depth-only transparent priority before the optical pass. The latter depth-tests against the nearest water and opaque depth. Baseline submits one node/material pair per active chart and refreshes wave and reflection inputs across them. |
| Projected light | One analytical wave phase, refracted sun rays through a bounded source-aligned window, additive compact receiver kernel and ground concentration/depletion. [v9 light](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L760-L773) · [Grounded Light v5](https://github.com/resistdesign/bezier-splatting/blob/127f64bf4a9fbf2f3197be52262db1e0c76f59ec/Bezier-Splat-Lab-Grounded-Light.html) | Native receiver height texture and camera region cache feed per-phase light projection. The default benchmark keeps 192² rays, a 384² target, the compact kernel and native dry/shadow/reflection exclusion. |

## Reproduce the timed runs

Run one graphical process at a time with the app visible. The benchmark maximizes the workbench and records the actual rendered pixel size of its native `SubViewport`. Pass that pixel size to the ordinary game and browser. The game uses the same addon, scene parameters and camera script. The browser uses the frozen source, its actual render function and timer extension, with only the existing golden harness instrumentation and scripted inputs. A high-performance WebGL context selects the discrete adapter on dual-GPU Macs. The runner verifies the reported adapter and drawing buffer.

To reproduce the before measurements, stage the harness-only commit `9d91bd1`, which is based on the accepted #26 merge `a086858`. Stage the reviewed branch for the after measurements. The export command verifies the pinned template and produces locally ad-hoc-signed macOS debug apps.

```sh
yarn install --frozen-lockfile
GODOT=/path/to/pinned/godot
SDK=/path/to/estragon-0.1.0-beta.70.zip
TEMPLATES=/path/to/Godot_v4.7-stable_export_templates.tpz
CHROME='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
export CHROME
ROOT=$(mktemp -d)
yarn native:projects check "$GODOT" "$SDK" "$ROOT/projects"
yarn native:projects export "$GODOT" "$ROOT/projects/modeler" "$TEMPLATES" "$ROOT/modeler"
yarn native:projects export "$GODOT" "$ROOT/projects/example" "$TEMPLATES" "$ROOT/game"
mkdir "$ROOT/modeler-proof" "$ROOT/game-proof"
"$ROOT/modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --performance-proof "$ROOT/modeler-proof"
"$ROOT/game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --resolution 2720x1796 --audio-driver Dummy -- --performance-proof "$ROOT/game-proof"
for workload in owner original-basin seeded-lake large-world; do
  node tools/performance-browser.ts "$workload" 2720 1796 "$ROOT/web-$workload"
done
node tools/performance-summary.ts "$ROOT/modeler-proof/report.json" "$ROOT/game-proof/report.json" "$ROOT/web-owner/report.json"
```

Append a workload name to the native benchmark flag to run a single workload. Use `--performance-interpolated-normals` after the workload name for the diagnostic normal comparison. The acceptance runs use the native default and the frozen WebGL controls. The browser uses interpolated terrain normals. The native default evaluates exact terrain normals and the World Explorer palette still uses exact height and slope in either mode. Browser timers report the reference's rolling asynchronous GPU value. The Compatibility native timer reported no nonzero GPU-only readings. Native `host_ms` is wall time between host `frame_post_draw` signals, including process and submission time. Browser `raf_ms` is presentation-paced callback timing. Neither records physical presentation timestamps. Differences between the two metrics and the two graphics drivers constrain throughput comparisons.

The owner workload uses seed 312, 48 × 48 patches across 48 units, relief and feature scale 1, detail 0.4 and water level 0.15. The timed script warms each path and runs two repetitions of 30 frames, or 12 frames per repeat in the large scene. Camera azimuth advances 0.015 radians per frame. The close owner orbit has a 3.2-unit distance and 0.15-radian elevation through the shore region. Pan/zoom adds a sinusoidal pivot and distance change. The wave advances by 1/60 second per benchmark frame. Both implementations keep animated light, wet optics, reflections with live refresh on motion and 192² rays into a 384² irradiance target. The projected light and reflection checks separately exercise stationary reuse, ordinary mesh depth/shadow, invalidation and receiver filtering. Timed samples avoid image readback. Screenshots are taken after the first repetition. Stationary snapshots repeat the last native terrain-plan costs because the camera does not replan. Use the view-update counter to distinguish cached state from a new plan.

The Radeon Pro 5300M on the Intel Mac used macOS 26.7.3, Godot 4.7 Compatibility (`4.1 ATI-7.1.8`), the native default VSync mode and an approximately 60 Hz display. Chromium 159 identified ANGLE Metal on the same Radeon, with a 2720 × 1796 drawing buffer and DPR 1. The native modeler viewport and game window both rendered 2720 × 1796. Thermal limits were 100% and macOS reported no warnings at the sampled host checks. [Raw measurements](evidence/).

## Native execution changes

- Terrain retains conservative world-space chart bounds, one candidate per chart and the selected density across camera updates. Visible candidates still receive near-to-far allocation. When every potential caster fits at minimum density, offscreen casters keep that allocation without projection or sorting. Unchanged groups and neighboring edge payloads stay resident. Independent terrain reference modes remain available.
- The mirror plans against the reflected camera immediately before a native viewport refresh. It shares the authored asset and material resource references, keeps its own mutable view state and instance buffers, and uses the existing maximum reflected density and near-plane clipping. The reflected viewport preserves native shadow casters and its resource/camera cache. The mirror has its own CPU plan because its projection and visible terrain differ from the main view.
- Water groups charts into one indexed MultiMesh per selected density. The carrier uses the same quad winding, diagonal, analytical wave and joined edges. Four exact instance integers carry the chart index and neighboring densities. Membership and edge changes alone upload instance buffers. Depth and optical materials are shared by the group. The native resolved path still writes water depth and then shades depth-tested optical geometry in the same world as ordinary 3D meshes. World Explorer v9's single screen-space optical triangle is a remaining execution difference. The native triangle comparison remains available.
- Projected light keeps the same analytical wave phase, ray/map budget and receiver inputs. A phase-only change updates the phase on the terrain materials. A changed receiver region, transform, texture or optical control republishes the full binding. Native shadow rendering remains engine-managed. Reusing the browser's cached shadow-map algorithm would require evidence for native cameras, movable lights and ordinary shadow-casting geometry.

The raw measurements include observed draw calls, per-plan counts, submitted cells, uploads and memory. Native visible and shadow draws come from separate viewport counters. The browser draw wrapper counts calls to the source's draw entry points. The native water CPU measurement includes the reflection refresh and planner, so adding those figures would double-count that time.

## Regression verification

- `yarn typecheck`, `yarn golden:fixtures`, `yarn native:projects check` and both `native:projects export` runs passed with the pinned toolchain. The staging check includes the standalone workbench and document lifecycle, including save/load and runtime composition. `yarn landscape:check` passed the generator invariants. The frozen laboratories and golden data are byte-identical to the base.
- `yarn lod:check "$GODOT" … core`, `yarn terrain:check "$GODOT" … materials-core`, `yarn water:check`, `yarn runtime:check`, `yarn physics:check` and `yarn addon:check` passed. Relative to the existing optics assertion, the grazing coverage fixture now supplies the production chart-column uniform and continues to assert real overlapping water coverage.
- The Compatibility graphics checks `water:optics-check`, `water:reflection-check`, `water:receivers-check`, `water:light-check` and `water:quality-check` passed with `render gl_compatibility`. [Native integration captures](evidence/native-integration.jpg). Top row shows reflection, a moved ordinary prop and the restored clipping plane. Bottom row shows grazing resolved water, a moving foreground receiver and shadowed caustics.
- The unchanged `visual:compare` passed all 16 browser-to-native Compatibility comparisons of original basin and seeded lake. Basin and lake close views measured 28.66 and 23.41 RGB MAE against the existing limit of 32. These use the original #87 camera and image sizes. The maximized performance proof separately uses v9 at 2720 × 1796 for every scene, including the large world. The ancillary large-world SwiftShader run was stopped after the small-scene references were captured. [Compatibility visual report](evidence/native-visual-compatibility.json.gz).
- `visual:native` with `generated` geometry also passed on the Radeon with Forward+ and Mobile. These are graphical correctness checks using the local Mac and driver. They do not establish Android, Intel integrated graphics, Windows or Linux physical performance. [Forward+ visual report](evidence/native-visual-forward-plus.json.gz) · [Mobile visual report](evidence/native-visual-mobile.json.gz) · [Unchanged comparison thresholds and results](evidence/visual-comparison.json).

## Maximized Radeon results

Each entry is p50 / p95 / p99 in milliseconds. Native figures are host render-completion intervals. WebGL figures are refresh-paced callback intervals. The rows share authored inputs, the scripted camera path, full effect settings and the measured 2720 × 1796 framebuffer. The original native run uses the old renderer with the benchmark hooks. The scripted close orbit reproduces a slowdown. The owner's manual observation of about 11 FPS was a separate camera path and timing method.

| Workload and path | Modeler before | Modeler after | Frozen v9 WebGL |
| --- | ---: | ---: | ---: |
| Owner stationary | 10.82 / 16.49 / 25.32 | 10.14 / 16.45 / 26.59 | 16.70 / 17.60 / 17.70 |
| Owner overview orbit | 80.28 / 94.19 / 101.65 | 36.34 / 49.98 / 796.93 | 16.70 / 17.40 / 17.60 |
| Owner close shore orbit | 39.30 / 48.28 / 50.02 | 32.51 / 35.16 / 36.76 | 16.70 / 17.60 / 17.70 |
| Owner pan/zoom | 75.63 / 95.98 / 108.44 | 41.93 / 51.83 / 57.11 | 16.70 / 17.50 / 17.70 |
| Original basin orbit | 5.66 / 12.58 / 14.66 | 5.86 / 13.09 / 13.33 | 16.70 / 17.50 / 17.60 |
| Seeded lake orbit | 8.63 / 16.75 / 25.21 | 7.20 / 11.86 / 12.28 | 16.70 / 17.40 / 17.60 |
| Large world orbit | 205.18 / 214.93 / 215.01 | 145.93 / 162.87 / 185.25 | 16.70 / 17.50 / 17.50 |

The 796.93 ms overview sample occurred on the first moving frame of the first repeat after the stationary pass. An intermediate build had a similar first-frame stall. The measured script update and viewport CPU values do not account for the stall, so its cause remains open. The overview figures retain it. The basin's orbit median rose 0.20 ms and stationary median rose from 5.33 to 7.13 ms. Basin p95 stayed below one 60 Hz refresh interval in both modeler runs.

In the owner overview, median main-terrain planning fell from 15.68 to 9.71 ms. Main-terrain update time fell from 22.20 to 12.90 ms. The mirror's visible draw count fell from 4,608 to 274. The adaptive mirror added a median 13.24 ms to the mirror update, which includes planning and grouping. In the close orbit, terrain planning fell from 15.87 to 6.90 ms, and the mirror visible draw count fell from 922 to 79. In the large orbit, main planning fell from 66.21 to 31.18 ms, mirror visible draws fell from 2,240 to 114, and water depth plus optical submissions fell from 1,160 to 2. The large adaptive mirror update still consumed a median 54.22 ms. These are observed counters and inclusive CPU times, so the reported per-pass changes do not sum to delivered frame time.

The browser's rolling GPU timer medians were 5.59 ms in owner overview orbit, 7.64 ms in owner close orbit and 10.90 ms in large orbit. The native Compatibility reports contain no comparable GPU-only timing. The source meets the roughly 60 Hz callback rate on both owner orbits. The signed native renderer misses the issue's 60 FPS gate. The lower draw counts and faster close and large paths establish partial recovery. The remaining dual-view CPU plan, Godot's native shadow/optical execution differences, and the first-motion stall need explicit owner disposition before #92 closes or successor authoring begins.

The ordinary game showed the same owner and large-world improvement at 2720 × 1796. Its first overview-motion sample also stalled, at 823.57 ms.

| Game path | Before p50 / p95 / p99 | After p50 / p95 / p99 |
| --- | ---: | ---: |
| Owner overview orbit | 80.83 / 93.72 / 97.13 | 36.67 / 44.79 / 823.57 |
| Owner close orbit | 39.67 / 46.71 / 53.13 | 32.33 / 37.14 / 42.90 |
| Owner pan/zoom | 82.79 / 94.78 / 119.37 | 42.75 / 55.93 / 57.93 |
| Original basin orbit | 6.99 / 11.47 / 12.36 | 5.58 / 13.39 / 13.78 |
| Seeded lake orbit | 8.60 / 13.80 / 24.26 | 6.73 / 11.76 / 12.08 |
| Large world orbit | 203.63 / 216.34 / 218.39 | 148.81 / 160.11 / 170.29 |

The modeler reported identical median main-terrain and water cell counts before and after on owner overview (261,408 terrain, 91,200 water) and large orbit (1,048,560 terrain, 928,000 water). The Godot video memory monitor went from 213.8 to 177.3 MB in owner overview and from 271.4 to 191.0 MB in large orbit. The main viewport reported 448 to 336 visible draws in owner overview and 1,546 to 448 in large orbit. The separate Compatibility shadow-draw counter returned zero. Native shadow behavior was verified with ordinary receivers, and the counter supplies no isolated shadow cost. Projected-light CPU updates fell from 1.19 to 0.27 ms in owner overview and remained near 3 ms in large orbit.

The interpolated-normal diagnostic measured 38.91 ms median in overview and 32.51 ms close, compared with 36.34 and 32.51 ms using the exact default. It did not provide a repeatable motion improvement across the two paths. The layered palette still evaluates analytical height and slope for color, and the default normal mode remains in place. [Diagnostic timings](evidence/after-interpolated.json.gz).

Full-resolution owner capture RGB MAE was below 0.001 of 255 levels between native before and after for overview, close orbit and pan/zoom. The signed after-modeler and after-game images were pixel-identical in these three captures. Comparison against the original v9 browser gave 10.95, 25.35 and 12.15 RGB MAE on those paths, respectively. The source and native use different shadow and optical pipelines and terrain normal defaults. The separate #87 comparison above uses its existing cameras and limits.

The contact sheets show actual captures. The top row shows the browser and the native modeler before the changes. The bottom row shows the maximized modeler and the ordinary game after the changes. Use the launch commands above for the full-resolution PNGs.

- [Owner close orbit](evidence/owner-close-orbit.jpg) · [Owner overview orbit](evidence/owner-orbit.jpg) · [Owner pan/zoom](evidence/owner-pan-zoom.jpg)
- [Original basin orbit](evidence/original-basin-orbit.jpg) · [Seeded lake orbit](evidence/seeded-lake-orbit.jpg) · [Large world orbit](evidence/large-world-orbit.jpg)
