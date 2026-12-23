# PR #93 continuation on the Radeon Pro 5300M

The first PR #93 review candidate at `11e7a9e` remains the continuation baseline. The earlier [performance guide](README.md) records both that candidate and the #26 baseline. This continuation keeps the existing terrain and water paths and runs the same scene in the signed modeler and ordinary game.

## First stationary-to-motion transition

The pre-change Compatibility source-project game reproduced the stall with capture disabled. On the first owner overview movement, 989.36 ms elapsed from `process_frame` through `frame_post_draw`, with just 0.21 ms before `process_frame`. Neither terrain planner created batches on that frame and the projected receiver spent about 0.08 ms. A macOS process sample across warmup and first movement contained synchronous `glCompileShaderIncludeARB_Exec` and `glLinkProgramARB_Exec` stacks. Instanced drawing also entered AMD OpenGL hardware shader compilation. The stack sample covers an interval and does not identify individual shader variants. [Trace excerpt](evidence/continuation/first-motion-trace.txt).

The mirror could schedule a cached draw while its terrain rebuild was still deferred. By the stationary measurement the terrain's CPU groups were resident, but the cached mirror had not drawn those groups. The first movement requested the next mirror draw. The mirror now completes pending terrain before scheduling its first valid refresh. The graphical reflection test checks that the first scheduled frame already includes terrain. The ordinary game still incurs native shader initialization when it first displays the scene. The benchmark records first movement in every repeat and includes it in the percentiles.

## Planner and submission

World Explorer v9 rejects chunks conservatively before planning their charts, orders visible terrain by near priority, and computes reflected terrain using the reflected eye and framebuffer. It builds a fresh visible list per draw with unit-scale Taylor error. The previous native planner rebuilt candidate and submission tables for both views on motion, including visiting offscreen minimum-density casters and looping over unchanged groups. Its transforming error bound used the Frobenius norm, which overestimates unit orthogonal stretch by √3. [Frozen v9 terrain planner](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L694-L752).

The continuation keeps a packed selection indexed by authored chart ID, using the sign to encode shadow-only submissions. When the budget can reserve the full minimum, whole rejected chunks inherit that shadow allocation without per-chart projection. Submission reads that selection and rebuilds only dirty chunk membership and affected neighboring edges. It preserves the near-to-far allocation when the budget binds and retains the existing reference path. When the budget fits, a fully visible chunk can reuse its last allocation only if conservative near-side depth bounds keep all its chart densities within the existing hysteresis interval. The check accounts for camera translation and rotation, each hull's extents and the near plane. Any changed view, projection multiplier, culling result, geometry or budget that invalidates the bound leads to a fresh plan. The transform error uses a conservative bound on the largest eigenvalue of BᵀB, so the unit-scale result matches v9 and sheared/scaled transforms keep a conservative error bound. Configured densities, projected pixel error and cell budgets stay the same. The deterministic planner test compares actual signed selections and counts with the always-replanned reference through perspective changes, partial visibility and tight budgets.

## Optical resolve and shadows

V9 submits its nearest-water depth tiles and shades the visible surface in one screen-space triangle. The native Compatibility path submits batched water depth, then depth-tested optical carriers against native viewport color and depth. An accepted refracted receiver now carries its computed local position and height into the tint calculation, eliminating duplicate work on that optical path. The independent direct-water diagnostic exercises the same waves and optical kernel without the nearest-water prepass; it can shade overlapping geometry differently at grazing views and stays diagnostic. The pass counters report submitted cells and triangles. They do not tell how many fragment invocations survive the driver depth test. Browser pass timings measure CPU planning and WebGL submission, not the isolated GPU cost. [V9 resolve source](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L851-L881).

V9 rebuilds its directional terrain shadow map when dirty and samples the texture across views. The native Compatibility renderer builds the directional atlas and renders shadow passes with the active scene and camera. Godot's public compositor is supported on Forward+ and Mobile. Compatibility does not expose that compositor path, and the pinned macOS export decision records its Forward+ drawable-acquisition blocker. Replacing native scene shadows with a private terrain texture would need a compatible receiver contract for ordinary geometry and owner review. The no-shadows diagnostic isolates a combined shadow and caster-planner delta. It does not specify which native shader or driver stage consumes that difference. The full-quality runs keep scene shadows, reflected terrain, water optics and projected light active. [Frozen v9 shadow scheduling](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L806-L835) · [Pinned Godot GLES3 directional shadow rendering](https://github.com/godotengine/godot/blob/4.7-stable/drivers/gles3/rasterizer_scene_gles3.cpp#L1944-L1987) · [Godot compositor support](https://docs.godotengine.org/en/stable/tutorials/rendering/compositor.html) · [Repository renderer decision](../DECISIONS.md#adr-0002--native-heightfield-draws-and-optional-renderingdevice-passes).

## Repeat the benchmark

Use the [signed export commands](README.md#reproduce-the-timed-runs) and run the GPU workloads individually. The benchmark maximizes the modeler and reports the actual subviewport dimensions. The ordinary game and v9 browser use those pixels. Append `owner --performance-sustained --performance-trace` to the native proof command and `sustained` to the owner browser command to run three repeats of 90 frames per path. `--performance-no-captures` is available to isolate image readback. The `--performance-diagnostic-direct-water` and `--performance-diagnostic-no-shadows` modes use the staged ordinary game and write separate labelled reports. These diagnostics are outside the full-quality comparison.

## Matched short runs

These runs used the measured **2720 × 1796** framebuffer across signed modeler, signed ordinary game and original v9 WebGL. The modeler was maximized. All used the Radeon Pro 5300M, with the native Compatibility ATI OpenGL driver and Chromium ANGLE Metal. Each cell is p50 / p95 / p99 in milliseconds. Native figures are host render-completion intervals. Browser figures are refresh-paced callback intervals.

| Path | First PR #93 signed modeler | Continued signed modeler | Continued signed game | Frozen v9 |
| --- | ---: | ---: | ---: | ---: |
| Owner overview orbit | 36.34 / 49.98 / 796.93 | 11.69 / 16.40 / 28.53 | 9.63 / 16.52 / 25.73 | 16.60 / 18.40 / 18.70 |
| Owner close orbit | 32.51 / 35.16 / 36.76 | 13.90 / 19.50 / 29.39 | 12.19 / 18.09 / 28.76 | 16.70 / 18.50 / 18.70 |
| Owner pan/zoom | 41.93 / 51.83 / 57.11 | 10.80 / 13.56 / 14.67 | 9.13 / 14.42 / 25.67 | 16.60 / 18.30 / 18.60 |
| Original basin orbit | 5.86 / 13.09 / 13.33 | 5.19 / 12.98 / 13.55 | 4.36 / 13.91 / 14.40 | 16.50 / 18.60 / 18.70 |
| Seeded lake orbit | 7.20 / 11.86 / 12.28 | 6.18 / 12.45 / 13.14 | 4.84 / 13.85 / 14.41 | 16.70 / 18.50 / 18.60 |
| Large-world orbit | 145.93 / 162.87 / 185.25 | 66.74 / 70.00 / 75.62 | 64.08 / 75.30 / 76.86 | 16.60 / 17.80 / 18.50 |

The signed modeler's first overview-motion interval fell from 796.93 to 8.04 ms. The signed game's fell from 823.57 to 13.09 ms. The first moving frames of the second repeats were 13.14 and 8.58 ms, respectively. Close-orbit frame pacing still differed from the pinned source even though the typical host completion interval fit a 60 Hz budget.

| Workload | V9 main / mirror CPU planner | Continued native main CPU planner | Continued native mirror CPU update, including its planner |
| --- | ---: | ---: | ---: |
| Owner overview | 1.00 / 1.00 ms | 0.37 ms | 0.56 ms |
| Owner close | 0.30 / 0.30 ms | 2.36 ms | 3.14 ms |
| Owner pan/zoom | 0.90 / 1.00 ms | 0.37 ms | 0.55 ms |
| Large orbit | 1.40 / 1.20 ms | 19.67 ms | 7.64 ms |

V9 CPU planner timing includes candidate construction, culling, density and sorting, before terrain draws. Native mirror update includes synchronization, planning and submission. The first PR #93 large orbit's native main planner and mirror update were 31.18 and 54.22 ms. Native owner overview main and mirror submitted 178,720 and 155,136 median cells. V9 submitted 175,056 and 122,960. Native cells include the conservative shadow-caster allocation. The large native run still budgeted about 1.05 million main cells and 618,300 mirror cells. V9 drew about 1.01 million and 603,232, respectively. Grouped native water issued one depth and one optical submission in the median owner and large orbits. V9 tiled the water depth and issued one optical triangle. Its rolling total GPU timings were 5.50 ms overview, 7.51 ms close and 10.74 ms large. The native Compatibility GPU-only query and isolated shadow counter supplied no comparable samples.

## Sustained owner motion

Each row has 270 samples across three repeats. This extended path continues the same scripted camera progression for 90 frames per repeat. “Over budget” counts native host intervals above 16.67 ms. This count does not measure displayed drops. The browser mean callback intervals were 16.67 ms on all three moving paths.

| Path | Signed modeler p50 / p95 / p99 | Modeler over budget | Signed game p50 / p95 / p99 | Game over budget | Frozen v9 p50 / p95 / p99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Overview orbit | 11.78 / 16.46 / 28.56 | 12/270 | 10.73 / 24.51 / 25.86 | 14/270 | 16.80 / 18.40 / 18.60 |
| Close orbit | 16.33 / 18.89 / 30.39 | 97/270 | 15.62 / 21.57 / 30.83 | 69/270 | 16.70 / 18.60 / 18.70 |
| Pan/zoom | 12.18 / 17.78 / 28.40 | 19/270 | 10.96 / 18.25 / 27.35 | 17/270 | 16.70 / 18.50 / 18.70 |

The close-orbit native medians fit the 60 Hz budget and the approximately 0.8 s first-motion stall no longer reproduces. The slow close-orbit tail remains material. The continued evidence does not meet the entire #92 gate for sustained responsive moving performance. #92 remains open for owner disposition. The large orbit is more than twice as fast as the first PR #93 review candidate and still exceeds the refresh budget. The observed 19.67 ms large-world main planner cost by itself leaves that path above the budget. Preserve the measured native depth and shadow behavior while evaluating any replacement path.

## Controlled alternatives and regression checks

The signed ordinary-game short close orbit measured 12.19 / 18.09 / 28.76 ms with full settings. The direct-water-only diagnostic measured 12.06 / 14.10 / 28.51 ms and issued one water submission rather than two. The fixture's overlap check still exercises genuine grazing overlap, so the shorter path does not establish equivalent nearest-surface shading. The no-shadows diagnostic measured 10.07 / 15.89 / 26.60 ms. Its mirror update fell from 3.15 to 2.58 ms and main planner from 2.30 to 2.21 ms. Those differences do not isolate the remaining draw and synchronization costs. The diagnostic also changes visible shadows, so it cannot count toward acceptance. [Direct-water evidence](evidence/continuation/direct-water.json.gz) · [No-shadows evidence](evidence/continuation/no-shadows.json.gz).

Local verification passed with the pinned toolchain. `yarn typecheck`, `yarn lod:check … core`, `yarn native:projects check` and both signed exports passed. The document and generator checks use the existing shared runtime and frozen coefficient inputs. Compatibility optics, reflection, filtered receivers, projected light and quality render checks passed, including first-frame reflection readiness and grazing depth behavior. The generated-scene graphical checks passed in Compatibility, Forward+ and Mobile on the Radeon. All 16 unchanged browser comparison limits passed. The original basin and seeded lake close images measured 28.20 and 23.22 RGB MAE against the existing limit of 32. [Comparison data](evidence/continuation/visual-comparison.json) · [Compatibility](evidence/continuation/visual-gl_compatibility.json.gz) · [Forward+](evidence/continuation/visual-forward_plus.json.gz) · [Mobile](evidence/continuation/visual-mobile.json.gz).

The contact sheets show the same scripted camera and wave phase. The top row shows frozen v9 and the first signed PR #93 modeler. The bottom row shows the continued signed modeler and signed game. The original research and golden bytes are unchanged.

- [Owner overview orbit](evidence/continuation/owner-orbit.jpg) · [Owner close shore orbit](evidence/continuation/owner-close-orbit.jpg) · [Owner pan/zoom](evidence/continuation/owner-pan-zoom.jpg) · [Owner stationary reflection](evidence/continuation/owner-stationary.jpg)
- [Original basin](evidence/continuation/original-basin-orbit.jpg) · [Seeded lake](evidence/continuation/seeded-lake-orbit.jpg) · [Large world](evidence/continuation/large-world-orbit.jpg)
- [Signed modeler timings](evidence/continuation/modeler.json.gz) · [Signed game timings](evidence/continuation/game.json.gz) · [Sustained modeler](evidence/continuation/modeler-sustained.json.gz) · [Sustained game](evidence/continuation/game-sustained.json.gz) · [Sustained frozen v9](evidence/continuation/webgl-sustained.json.gz) · [Thermal checks](evidence/continuation/thermals.txt)

Full-resolution owner captures were identical in RGB between the continued modeler and game on overview orbit, close orbit and stationary. Relative to the first PR #93 candidate, native RGB MAE was 0.005, 0.015 and 0.010 on those paths at 255 levels. The close browser-to-native RGB MAE was 25.35 at the maximized resolution. That full-size comparison uses the performance camera. The unchanged #87 gate uses its own fixture camera and image dimensions.
