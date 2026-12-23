# Close-orbit pacing continuation

This round starts from PR #93 commit `c54722e`. Its [continuation report](continuation.md) records the first-motion fix, prior matched runs and the remaining close-orbit pacing gap. The benchmark uses the same frozen World Explorer v9 source, authored seed and paths, full-quality controls, and measured 2720 × 1796 maximized viewport on the Radeon Pro 5300M.

## What the trace shows

The prior signed game reproduced the pacing gap with screenshots disabled. During a four-second sample taken around the first close-orbit repeat, the main thread was observed in native instanced draws and in the macOS OpenGL drawable flush. The latter included AppKit waiting in `NSWaitUntilHostTime`. These are sampled stacks and do not give a GPU time for either the terrain or the water pass. A separate Xcode Game Performance capture produced display-wide swap counts of 60, 49, 58 and 59 in the four complete one-second buckets. That table does not identify the application's individual surfaces and is kept as display-wide context. Neither data source supports transferring browser callback timing to native display FPS. [Trace excerpt](evidence/pacing/close-orbit-trace.txt).

## Equivalent work removed

- The mirror tests expanded terrain hulls against the clipping plane when terrain, transform, density floor or mean plane changes. A carrier is omitted only if the maximum signed distance of its conservative hull is below the reflected plane. Intersecting hulls still use the original shader clip. The clip shader also runs for native shadow depth, so wholly clipped carriers cannot contribute to those shadows. The main camera and ordinary geometry keep their existing paths. [Frozen v9 CPU clip test](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L711-L747) · [Pinned GLES3 shadow material selection](https://github.com/godotengine/godot/blob/4.7-stable/drivers/gles3/rasterizer_scene_gles3.cpp#L259-L289).
- A chart crossing between visible and shadow-only groups keeps the same joined edge data if its density stays the same. The grouped submission path caches each chart's complete instance row and updates neighboring edges only when the density or connectivity affects them. It reuses uploaded buffers for groups whose membership and edge data did not change. Terrain coefficients remain the authored Bernstein data and the renderer keeps the same transformed bounds and native draw modes.
- Terrain height and first derivatives share the same evaluated Bernstein rows. The procedural palette bypasses layer sampling only with zero overlays and no base normal map, where the palette already replaces color and specular and the base contributes two constant coefficients. Custom layers and normal maps retain their path.
- Projected light precomputes the affine ray-to-receiver texture coordinates so taps along a ray share the coordinate transform. The entry and receiver sample counts, trace distances, radial kernel and wave spectrum are unchanged. Unshaded water carriers evaluate wave height in the vertex stage, with analytical normals still evaluated where the optical shader uses them. Terrain receiver shading skips wave sampling on receivers provably above the entire wave envelope.

A source-project diagnostic with mirror rejection and palette specialization cut over-budget close-orbit samples from 126 to 21 out of 270 compared with the separate pre-change capture-free signed run. It omitted 474 wholly clipped mirror charts and reduced the median mirror update from about 4 ms to about 3 ms. The diagnostics differ in host packaging and the pre-change run was sampled. Use the matched signed runs below for acceptance. A diagnostic 8×8 grouping trial cut draw counts further but worsened the close p95 compared with the 6×6 candidate. The production group size remains 6×6.

## Reference point primitive probe

The frozen v9 irradiance pass evaluates one trajectory per `gl.POINTS` vertex. The native radial pass still rasterizes the same kernel with a four-vertex carrier. A native CanvasItem probe submitted one `Mesh.PRIMITIVE_POINTS` vertex to a 128 × 128 viewport with `void vertex() { POINT_SIZE = 7.0; }` and a white fragment. Pinned Godot Compatibility failed to compile the vertex shader because `point_size` was undeclared. The target contained zero lit pixels. The same pinned GLES3 canvas template conditionally declares and writes point size, and the material compiler's `POINT_SIZE` mapping generated the undeclared identifier. The probe used the public canvas shader API with the stock engine. The production code retains the working kernel and ray budget. [Frozen v9 point draw](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L760-L774) · [Godot CanvasItem shader reference](https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/canvas_item_shader.html#vertex-built-ins) · [Pinned GLES3 canvas template](https://github.com/godotengine/godot/blob/4.7-stable/drivers/gles3/shaders/canvas.glsl#L228-L262) · [Probe excerpt](evidence/pacing/canvas-point-probe.txt).

## Regression checks

The pinned TypeScript, deterministic LOD and document checks passed. The LOD test now exercises a tilted reflection plane, moving terrain and a changing plane. Compatibility optics, reflection, projected sunlight, receiver and quality-profile render checks passed. The generated-scene checks passed on Compatibility, Forward+ and Mobile on the Radeon. The unchanged visual comparison passed all 16 limits. The frozen HTML and golden data are byte-identical to the issue baseline. [Visual comparison](evidence/pacing/visual-comparison.json) · [Compatibility](evidence/pacing/visual-gl_compatibility.json.gz) · [Forward+](evidence/pacing/visual-forward_plus.json.gz) · [Mobile](evidence/pacing/visual-mobile.json.gz).

## Signed matched runs

Both signed native hosts and the pinned browser rendered at 2720 × 1796 on the Radeon Pro 5300M. The modeler was maximized. Values are p50 / p95 / p99 in milliseconds. Native values are host intervals between render-completion signals. Browser values are refresh-paced callback intervals.

| Path | Previous signed modeler | Current signed modeler | Current signed game | Frozen v9 |
| --- | ---: | ---: | ---: | ---: |
| Owner overview orbit | 11.69 / 16.40 / 28.53 | 10.99 / 25.37 / 27.64 | 9.16 / 24.18 / 25.81 | 16.60 / 17.80 / 18.60 |
| Owner close orbit | 13.90 / 19.50 / 29.39 | 12.78 / 16.35 / 29.89 | 10.83 / 14.02 / 15.93 | 16.50 / 18.40 / 18.70 |
| Owner pan and zoom | 10.80 / 13.56 / 14.67 | 9.55 / 13.35 / 26.25 | 8.64 / 10.95 / 13.60 | 16.60 / 17.90 / 18.70 |
| Original basin orbit | 5.19 / 12.98 / 13.55 | 7.22 / 12.95 / 13.19 | 4.15 / 13.99 / 14.12 | 16.60 / 17.90 / 18.50 |
| Seeded lake orbit | 6.18 / 12.45 / 13.14 | 5.94 / 12.78 / 12.92 | 7.27 / 13.88 / 14.09 | 16.60 / 17.80 / 18.50 |
| Large-world orbit | 66.74 / 70.00 / 75.62 | 62.49 / 67.22 / 67.94 | 55.74 / 68.67 / 72.70 | 16.70 / 18.30 / 18.30 |

The large orbit remains 70% faster by median interval than the pre-fix signed modeler's 205.18 ms. Small-scene medians varied in both directions. Their native p95 and p99 remained within one 60 Hz interval. The overview p95 rose despite a lower median. The browser rolling GPU timer measured 5.55 ms in short overview, 7.53 ms in short close orbit and 10.70 ms in large orbit. Compatibility did not report comparable GPU-only readings.

## Sustained owner motion

Three repeats of 90 frames cover each path. “Over budget” is a native host timing count above 16.67 ms. It is not a count of displayed drops.

| Path | Signed modeler p50 / p95 / p99 | Modeler over budget | Signed game p50 / p95 / p99 | Game over budget | Frozen v9 p50 / p95 / p99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Overview orbit | 11.07 / 24.82 / 27.36 | 20/270 | 8.91 / 24.46 / 25.98 | 15/270 | 16.60 / 17.80 / 18.60 |
| Close orbit | 13.28 / 17.92 / 30.31 | 22/270 | 13.29 / 18.01 / 31.35 | 25/270 | 16.60 / 18.40 / 18.70 |
| Pan and zoom | 11.46 / 17.21 / 28.30 | 16/270 | 11.17 / 24.66 / 28.16 | 24/270 | 16.60 / 17.80 / 18.40 |

Close-orbit native over-budget counts fell from 97 to 22 in the modeler and from 69 to 25 in the game. The modeler's median close-orbit terrain update fell from 4.78 to 4.06 ms and the median mirror update from 4.18 to 2.49 ms. The mirror omitted 474 wholly clipped charts, submitted a median 157,200 cells from 197,216, and issued 96 visible draws from 124. The median main terrain repacks fell from 34 to 19. The full water path still submitted one depth and one optical draw. The first moving interval in every owner repeat was at most 14.32 ms across the two signed hosts. The overview p95 was worse on both hosts on this run. Its slower modeler intervals of roughly 24–28 ms occurred even with main and mirror script work typically around 0.4 and 0.6 ms. The CGL trace shows additional rendering and presentation work outside those script counters. Individual slow frames have no isolated GPU attribution on Compatibility.

### Signed renderer alternatives

The same signed game ran the close path with stock renderer flags. Every run kept the same authored inputs, framebuffer and effect controls. The two Vulkan repeat runs completed with full timing reports. The first Forward+ trial timed out at 42 seconds. Its process sample included Vulkan pipeline cache and Metal shader compilation work. A longer trial completed and logged MoltenVK pipeline cache write errors. These observations do not establish a single cause for the earlier initialization delay.

| Renderer | Host p50 / p95 / p99 (ms) | Intervals over 16.67 ms | Main viewport GPU p50 (ms) | Mirror viewport GPU p50 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Compatibility, OpenGL | 13.29 / 18.01 / 31.35 | 25/270 | Unavailable | Unavailable |
| Forward+, Vulkan | 17.83 / 18.66 / 23.89 | 260/270 | 13.15 | 3.50 |
| Mobile, Vulkan | 52.92 / 56.29 / 57.70 | 270/270 | 15.66 | 13.51 |
| Compatibility, ANGLE Metal | 81.08 / 95.83 / 101.71 | 270/270 | Unavailable | Unavailable |

These GPU values come from separate viewport queries and must not be added as a whole-frame timer. Mobile used the existing per-chart terrain path (2,304 batch submissions in the main plan). Forward+ used grouped terrain and reduced the largest intervals relative to the Compatibility game, but its typical interval exceeded the budget. The stock ANGLE driver selected the same GPU and translation backend family as the browser, but the native renderer took 81.08 ms at the median with the same visible draw counts as native OpenGL. The pinned export rejected the native `metal` driver option. [Forward+ report](evidence/pacing/stock-forward_plus.json.gz) · [Mobile report](evidence/pacing/stock-mobile.json.gz) · [ANGLE report](evidence/pacing/stock-angle.json.gz) · [Driver logs](evidence/pacing/stock-driver-probes.txt).

A launch-to-exit Instruments capture of the current Compatibility game ran the 270-frame close test with screenshots disabled. The five complete one-second buckets following the initial five seconds contained 54, 51, 60, 57 and 47 display-wide swaps. Those buckets include benchmark setup or transitions as well as motion. Instruments adds overhead and cannot attribute these counts to an individual app surface. The uninstrumented signed report is the primary host timing evidence. [Display-wide swaps](evidence/pacing/display-swaps.xml) · [Instrumented host timings](evidence/pacing/diagnostic-presentation.json.gz).

### Commands and captures

Use the [pinned staging and signed export commands](README.md#reproduce-the-timed-runs). Run the modeler maximized and verify its reported actual framebuffer before matching the game and browser to it. Run the hosts separately. For the full sustained benchmark, leave out `--performance-path=close-orbit`.

```sh
mkdir "$ROOT/modeler-close" "$ROOT/game-close"
"$ROOT/modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --performance-proof "$ROOT/modeler-close" owner --performance-sustained --performance-path=close-orbit --performance-trace
"$ROOT/game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --resolution 2720x1796 --audio-driver Dummy -- --performance-proof "$ROOT/game-close" owner --performance-sustained --performance-path=close-orbit --performance-trace
node tools/performance-browser.ts owner 2720 1796 "$ROOT/web-sustained" sustained
node tools/performance-summary.ts "$ROOT/modeler-close/report.json" "$ROOT/game-close/report.json" "$ROOT/web-sustained/report.json"
```

The contact sheets pair frozen v9 and the previous signed modeler in the top row and the current signed modeler and game in the bottom row. The signed modeler before/after RGB mean absolute error, measured on the full-size PNGs, was below 0.001 levels out of 255 across the seven matched captures. The #87 numerical comparison separately exercises the original fixture cameras and gates. [Before/after image metrics](evidence/pacing/modeler-before-after-mae.txt) · [Existing native depth, shadow and receiver fixtures](README.md#regression-verification).

- [Overview orbit](evidence/pacing/owner-orbit.jpg) · [Close shore orbit](evidence/pacing/owner-close-orbit.jpg) · [Pan and zoom](evidence/pacing/owner-pan-zoom.jpg) · [Stationary reflection](evidence/pacing/owner-stationary.jpg)
- [Original basin](evidence/pacing/original-basin-orbit.jpg) · [Seeded lake](evidence/pacing/seeded-lake-orbit.jpg) · [Large world](evidence/pacing/large-world-orbit.jpg)
- [Signed modeler short](evidence/pacing/modeler-matched.json.gz) · [Signed game short](evidence/pacing/game-matched.json.gz) · [Signed modeler sustained](evidence/pacing/modeler-sustained.json.gz) · [Signed game sustained](evidence/pacing/game-sustained.json.gz)
- [Frozen v9 owner short](evidence/pacing/webgl-owner.json.gz) · [Frozen v9 sustained](evidence/pacing/webgl-sustained.json.gz) · [Original basin timings](evidence/pacing/webgl-original-basin.json.gz) · [Seeded lake timings](evidence/pacing/webgl-seeded-lake.json.gz) · [Large-world timings](evidence/pacing/webgl-large-world.json.gz) · [Thermal checks](evidence/pacing/thermals.txt)

### Remaining gate

The same-quality close-orbit improvement is measurable on both signed hosts. The full sustained moving gate is still open. The host tails extend beyond one refresh period and individual presentation timestamps are unavailable for the Compatibility game. The browser maintained approximately 60 refresh-paced callbacks per second throughout the matched paths, with a shorter tail. The large world still fell behind the original substantially. Small-scene host medians changed in both directions, so the measurements do not establish an across-the-board no-regression result.

The pinned Compatibility backend lacks the native compositor callback needed to port the source's single screen-space nearest-water resolve through the tested Godot API. Its CanvasItem point path also failed the stock compile probe. The measured Vulkan alternatives expose different rendering capabilities but did not meet the pacing gate in the existing shared renderer. The earlier direct-water and no-shadows experiments quantify lower work with changed behavior and remain diagnostics. A feature-equivalent RenderingDevice resolve experiment, with ordinary mesh depth and visual proof, or a different engine/backend baseline requires owner disposition before changing the approved rendering path. The current results provide no physical performance claim for other GPU or platform configurations.
