# Exact main and reflected view planning

Issue [#96](https://github.com/resistdesign/bezier-splatting/issues/96) starts from `f6c25c5`, the merged [#94 ordered execution checkpoint](ordered-execution.md). The shared native addon retains the original [World Explorer v9 source procedures](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L693-L754).

| Source procedure | Native execution |
| --- | --- |
| `viewPatch` | Retain radial centres, radius and curvature in packed arrays. Use the same native `distance_squared_to`, near clamp, square root, division, upward quantization and density limit. |
| `outsideFrustum` | Retain the merged native parent hull classification. On intersecting chunks, prove redundant individual plane comparisons using actual stored chart centres and unexpanded half sizes. Remaining chart comparisons use the original margin and native plane/dot operations. |
| `renderTerrain` | Traverse the same chunk ranges and slot order. The existing stable distance sort, selection, adjacent ordered draw grouping and indirect/direct packet contracts are retained. |

[Shared planner](../../addons/bezier_splatting/rendering/world_explorer_plan.gd) · [Terrain submission](../../addons/bezier_splatting/rendering/terrain_lod.gd) · [Water consumer](../../addons/bezier_splatting/runtime/water_node.gd) · [Mirror camera](../../addons/bezier_splatting/rendering/planar_reflection.gd).

The plane reduction uses a bound on the original operands rather than an approximate rejection rule. For each chunk, the extrema of the stored hull centres and the componentwise minimum unexpanded half size are retained. Given a plane normal, choose the centre extremum along each component in the direction that maximizes its contribution to the dot product. The native plane distance at this point bounds every chart centre distance from above. The native dot of the absolute plane normal and the minimum half size bounds every chart radius from below. The curvature margin is nonnegative for the supported geometry, so adding it cannot reduce the radius. Monotonicity of each signed product after choosing its extremum, addition and subtraction preserves the inequalities through native rounding. If the upper distance is at most the lower radius, no chart can satisfy the original strict outside comparison for that plane. Otherwise the plane stays in the chart test. This requires no new tolerance. Intersecting chunks retain source order, and ambiguous comparisons execute the original operation.

Packed geometry is rebuilt with the existing revision invalidation. Each planner has independent scratch storage and returns a fresh selection and order. Camera capture reads transforms, viewport and frustum on the scene thread. The numeric evaluator accepts only those captured values and its own retained geometry.

## Scheduling and measurement scopes

Terrain batches run their normal scene-thread `_process` callback and synchronize the camera signature. Water runs at process priority 50, plans its visible tiles and refreshes the independent reflection viewport. Reflection refresh synchronizes its own terrain after assigning the current reflected camera projection and pose. Both terrain planners and the water planner execute synchronously before their current-frame draw packets are published. The projected light node runs at priority 70. The compositor records each view's opaque draw on the render thread. The main and mirror `planning_usec` counters include numeric evaluation and packet publication; the new numeric and publish timers isolate those scopes. Water separately reports planning and submission; frame completion includes process and rendering waits. The main and mirror scope timers do not establish a summed frame-critical path.

The paired numeric probe runs the merged and candidate algorithms with identical native camera inputs. It also measures an independent-view worker experiment by capturing the reflected camera on the scene thread, dispatching its pure numeric evaluator on a worker with independent retained geometry and scratch storage, evaluating the main input on the calling thread and joining before examining either packet. It repeats this without queuing work across frames and joins before freeing the views. The production scene paths remain synchronous because compact serial evaluation recovered near-refresh pacing on the signed large-world workloads. The worker experiment demonstrates an independent numeric scheduling opportunity but does not measure integration across the actual host callbacks. Leaving runtime scheduling in its current synchronous form avoids extra lifetime and synchronization requirements for this milestone.

## Reproduction

Use the [pinned staging/export procedure](README.md#reproduce-the-timed-runs) and [ordered execution workload commands](ordered-execution.md#reproduction). For the signed example, add `--resolution 2720x1796` before `--`. The modeler must use its maximized 3584 × 2116 window with 2720 × 1796 actual scene pixels. The user arguments for a sustained large orbit are:

```sh
--performance-proof "$OUT" large-world --performance-v9-port --performance-gpu-water --performance-v9-order --performance-sustained --performance-path=orbit
```

Use an empty workload argument and omit the sustained and path flags for the matched set. Use `owner` and `--performance-sustained` for the full owner motion paths. Record `pmset -g therm` before and after each run. Replay both native submission paths with the [ordered terrain commands](ordered-terrain.md#reproduce), appending `--performance-v9-direct` to select direct submissions. The interactive exported modeler and example accept `--reference-v9-order` and optionally `--reference-v9-direct` after `--`.

To run the deterministic same-frame probe, stage the candidate, then supply the immutable baseline planner in the staged project. This source copy is required only by the test.

```sh
git show f6c25c5:addons/bezier_splatting/rendering/world_explorer_plan.gd > "$PROJECT/performance/merged_planner.gd"
"$GODOT" --headless --path "$PROJECT" --script res://performance/v9_planner_probe.gd
"$GODOT" --headless --path "$PROJECT" --script res://performance/v9_same_frame_check.gd
node tools/performance-summary.ts REPORT ...
```

The two isolated variants are available as [packed chart operands with all planes](evidence/exact-planning/packed-only.patch) (apply to a candidate staged project) and [plane reduction with the prior chart objects](evidence/exact-planning/prune-only.patch) (apply to a merged baseline staged project). Apply each patch from its staged project root with `git apply --unidiff-zero`. Both retain the outside-only per-chart decision. Run the same planner probe against each version, and export staged projects for the isolated signed run.

Local signed apps for owner verification:

- `/tmp/bezier96-signed-modeler/BezierModeler.app`
- `/tmp/bezier96-signed-example/BezierTerrain.app`

Launch the actual executables from the terminal:

```sh
"/tmp/bezier96-signed-modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --rendering-method forward_plus --rendering-driver vulkan -- --reference-v9-order
"/tmp/bezier96-signed-example/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --rendering-method forward_plus --rendering-driver vulkan --resolution 2720x1796 -- --reference-v9-order
```

The directories are local staging outputs for owner review.

## Exact outputs and native interoperability

Both ordered submission paths reproduced the 28 frozen main, reflection and water pass lists, including chart IDs, density and sequence. The main and mirror lists are replayed from the actual compositor draw packets. The original 180 native planner fingerprints matched. The main/mirror probe also checks selections, cells, exact order and packed chart/command/run words on each current-frame serial, worker and merged planner result. Its inputs include large orbit, near and grazing camera positions, reflected clipping, different framebuffer and projection inputs, transforms, quality changes, exact equal-distance traversal ties, density-boundary cases and geometry rebuilds. Binary asset reload and independent view resource teardown are covered by the graphical fixture.

The two signed hosts produced identical baseline and combined captures for every matched, owner sustained and large sustained phase. Both direct and indirect graphical fixtures passed. Every capture was byte-identical to the corresponding #95 fixture and to the other submission path. Native opaque and transparent depth occlusion, ordinary moving mesh caster, adapted receiver, the retained static terrain shadow cache, camera/wave movement, sun and geometry edits and binary reload all passed. The unmodified native material control retains its existing behavior. The 16 unchanged browser-native visual comparisons cover both original-basin and seeded-lake reference controls including close shore, animated light/waves, reflection and optical variations.

[Actual replay records](evidence/exact-planning/) · [Indirect fixture](evidence/exact-planning/interop-indirect.json) · [Direct fixture](evidence/exact-planning/interop-direct.json) · [Pixel comparison results](evidence/exact-planning/pixel-delta.txt) · [Visual comparison](evidence/exact-planning/visual-comparison.json).

## Initial signed full-quality timing

Tested on macOS 26.7.3 with official Godot 4.7 stable and Radeon Pro 5300M (Vulkan 1.2.334). Both signed apps used 2720 × 1796 scene pixels, with the native modeler maximized at 3584 × 2116. The device display remained approximately 60 Hz with VSync enabled and no explicit frame cap. The measured scene, settings, camera and wave time are the same as #95. The initial baseline repeats used the signed #95 apps whose runtime planner, ordered renderer and reflection files match merged `f6c25c5`. All six baseline runs began and ended with reported CPU speed limits of 100%.

Entries below give host render-completion intervals at p50 / p95 / p99, in milliseconds. The owner sustained rows use 270 frames; basin and lake use 60 and large stationary uses 24. The initial combined modeler matched and sustained owner runs ended with CPU speed limits of 91% and 71%, respectively. Cooled repeats are recorded separately.

| Workload | Game baseline | Game combined | Modeler baseline | Modeler combined |
| --- | ---: | ---: | ---: | ---: |
| Owner stationary | 16.65 / 17.07 / 17.16 | 16.64 / 17.09 / 17.29 | 16.67 / 17.12 / 17.24 | 16.65 / 17.12 / 17.28 |
| Owner overview orbit | 16.66 / 16.96 / 17.30 | 16.66 / 17.12 / 17.27 | 16.67 / 16.90 / 17.16 | 16.67 / 17.02 / 17.26 |
| Owner close stationary | 16.67 / 17.05 / 17.14 | 16.69 / 17.06 / 17.18 | 16.67 / 17.15 / 17.25 | 16.67 / 17.09 / 17.16 |
| Owner close orbit | 16.66 / 17.14 / 17.25 | 16.66 / 17.11 / 17.24 | 16.69 / 17.08 / 17.22 | 16.68 / 17.13 / 17.32 |
| Owner pan and zoom | 16.67 / 16.96 / 17.20 | 16.68 / 17.11 / 17.28 | 16.65 / 16.97 / 17.20 | 16.66 / 17.02 / 17.17 |
| Original basin orbit | 16.64 / 17.34 / 17.40 | 16.66 / 17.17 / 17.24 | 16.66 / 16.93 / 17.31 | 16.66 / 17.10 / 17.24 |
| Seeded lake orbit | 16.65 / 16.99 / 17.44 | 16.65 / 17.11 / 17.23 | 16.66 / 17.09 / 17.13 | 16.65 / 17.06 / 17.33 |
| Large-world stationary | 16.64 / 17.08 / 17.29 | 16.60 / 17.14 / 17.42 | 16.63 / 17.01 / 17.06 | 16.63 / 17.06 / 17.16 |

The first owner pan/zoom frame in each of three repeats measured 16.59, 16.11 and 16.68 ms in the baseline game, and 16.83, 16.56 and 16.30 ms combined. The initial modeler sequence was 16.18, 16.55 and 16.70 ms baseline, and 16.72, 16.11 and 16.66 ms combined. The complete first-frame and over-budget counters for every path are included in the timing bundle.

Additional matched and sustained modeler runs both started and ended at 100% CPU speed limit. The sustained owner medians ranged from 16.65 to 16.69 ms, with p95 from 17.11 to 17.28 ms. The repeated pan/zoom first intervals were 16.46, 15.98 and 16.07 ms. In the matched run, basin and lake orbit medians were 16.60 and 16.65 ms. Its large stationary median was 16.63 ms. These confirm that the initial small-scene recovery holds in comparable thermal conditions. [Cooled matched modeler](evidence/exact-planning/repeat-combined-modeler-matched.json.gz) · [Cooled sustained owner modeler](evidence/exact-planning/repeat-combined-modeler-sustained.json.gz).

The fresh frozen source ran in Chrome WebGL 2 through ANGLE Metal on the same Radeon at 2720 × 1796 pixels. Its 270-frame sustained large orbit recorded 16.70 / 17.50 / 17.70 ms animation callbacks and a 12.19 ms median rolling GPU timer. Median main and reflected browser planning times were 2.60 and 1.90 ms. Browser callback pacing, browser GPU timers, host render-completion intervals and native scoped viewport/pass timers measure different stages. [Browser owner](evidence/exact-planning/browser-owner.json.gz) · [Browser large orbit](evidence/exact-planning/browser-large-world.json.gz).

## Sustained large-world orbit

Three 90-frame repeats at the full 384-unit / 96 × 96 scene. The median and tails improved while preserving the same selection and GPU work. The isolated packed variant uses the packed data and outside-only chart loop with all original planes.

| Execution | Game p50 / p95 / p99 (ms) | Over budget | Modeler p50 / p95 / p99 (ms) | Over budget |
| --- | ---: | ---: | ---: | ---: |
| Merged #95 baseline, fresh | 18.14 / 20.56 / 22.74 | 219/270 | 18.53 / 21.36 / 35.68 | 235/270 |
| Packed chart data, all planes | 16.66 / 17.15 / 17.55 | 131/270 | 16.70 / 18.04 / 21.51 | 154/270 |
| Packed and exact plane reduction | 16.66 / 16.94 / 17.30 | 132/270 | 16.66 / 16.93 / 18.85 | 131/270 |

The initial combined mean host intervals correspond to 60.01 and 60.03 render completions per second in the game and modeler. Both started at 100% CPU speed limit, ending at 86% and 95%. The isolated packed trials started at 100% and ended at 86% and 71%. These thermal readings are retained with the reports, and the controlled repeated full candidate and baseline measurements below provide independent pacing evidence. [Thermal snapshots](evidence/exact-planning/thermals.txt).

| Cooled repeat | Game p50 / p95 / p99 (ms) | Over budget | Modeler p50 / p95 / p99 (ms) | Over budget |
| --- | ---: | ---: | ---: | ---: |
| Merged baseline | 17.74 / 19.63 / 24.63 | 217/270 | 18.09 / 20.62 / 26.11 | 222/270 |
| Combined | 16.67 / 16.96 / 17.56 | 139/270 | 16.66 / 16.92 / 18.12 | 133/270 |

Both repeat pairs began at 100%. The game runs both ended at 97%, and the modeler runs both ended at 100%. Main/mirror inclusive planner medians fell from 6.40/6.53 to 4.71/4.01 ms in the game and from 6.47/6.57 to 4.64/3.96 ms in the modeler. Both combined repeats averaged 60.02 host render completions per second. The repeat p95 gaps to the target are 0.29 ms and 0.25 ms, and p99 gaps are 0.89 ms and 1.45 ms. [Repeat game baseline](evidence/exact-planning/repeat-baseline-example-large.json.gz) · [Repeat game combined](evidence/exact-planning/repeat-combined-example-large.json.gz) · [Repeat modeler baseline](evidence/exact-planning/repeat-baseline-modeler-large.json.gz) · [Repeat modeler combined](evidence/exact-planning/repeat-combined-modeler-large.json.gz).

The strict 16.67 ms budget is still exceeded by roughly half of samples due to variation around refresh cadence. The initial combined p95 exceeds that budget by 0.27 ms in the game and 0.26 ms in the modeler, with p99 gaps of 0.63 and 2.18 ms. Native completion rate is distinct from per-client physical display presentation timestamps, which are not measured in this report. The results support near-refresh native completion cadence for the tested paths. Full #92 acceptance still requires the remaining native material interoperability and owner review.

### Scoped CPU and GPU work

| Median (ms) | Game baseline | Game combined | Modeler baseline | Modeler combined |
| --- | ---: | ---: | ---: | ---: |
| Main planner (inclusive) | 6.47 | 4.73 | 6.54 | 4.70 |
| Mirror planner (inclusive) | 6.58 | 4.03 | 6.74 | 4.04 |
| Main chart cull/density | 4.55 | 2.65 | 4.59 | 2.62 |
| Mirror chart cull/density | 5.24 | 2.66 | 5.35 | 2.68 |
| Main distance sort/assembly | 0.67 | 0.72 | 0.67 | 0.72 |
| Mirror distance sort/assembly | 0.47 | 0.49 | 0.48 | 0.49 |
| Water planner | 1.48 | 1.04 | 1.52 | 1.07 |
| Main viewport GPU | 8.95 | 9.16 | 8.98 | 9.00 |
| Main opaque GPU | 4.70 | 4.55 | 4.32 | 3.92 |
| Mirror opaque GPU | 1.61 | 1.51 | 1.52 | 1.46 |

An instrumented baseline staged game using the merged planner and candidate timing counters reproduced a median 18.13 ms host completion. Its main and mirror numeric plans took 5.38 and 5.88 ms, and packet publication took 1.20 and 0.85 ms. The combined signed game measured 3.42 and 3.17 ms numeric planning and 1.30 and 0.87 ms publication. The modeler measured 3.39 and 3.20 ms numeric planning and 1.31 and 0.87 ms publication. Thus the reduction is in the numeric work, most of it chart culling and density, with the existing packet construction cost still visible. The remaining largest individual CPU scopes are main and mirror numeric evaluation. Each view owns its retained geometry and independently captures its projection. The instrumented baseline game median time to the process signal was 0.18 ms, with 17.85 ms from that signal through draw completion. The combined signed game recorded 0.19 and 16.35 ms. These elapsed frame measurements include synchronization and renderer work, and do not isolate a standalone render-thread wait. No cross-frame task or deferred plan is used.

Both hosts retained the median 2,718 main and 1,756 reflected ordered runs and one draw-list API call per view. Main/mirror opaque submission CPU medians remained 0.07/0.08 ms. The same median 1,043,456 main splat cells, 70,124 main and 45,796 reflected upload bytes and reported game/modeler video memory of 504,503,600/558,374,704 bytes were retained. The candidate main/mirror reduction eliminated 5,508/11,808 potential plane comparisons per moving frame at the median. These are omitted candidates, since the original chart loop could exit early on another plane. The packed immutable chart payload uses three native Vector3 values, two binary64 scalars and one int32 ID (56 bytes per chart on the pinned single-precision build), plus independent scratch storage and chunk metadata. Stationary chart and command uploads remain zero after warmup.

[Instrumented merged game](evidence/exact-planning/instrumented-baseline.json.gz) · [Full scope counters and repeat distributions](evidence/exact-planning/timing-summary.json.gz).

### Independent numeric optimization and worker probe

The four cooled headless probe runs each started and ended at 100% CPU speed limit. All 180 fingerprints matched across all four variants. Median microsecond samples are converted to milliseconds below.

| Variant | Complete planner | Cull/density | Sort/assembly |
| --- | ---: | ---: | ---: |
| Merged #95 | 3.96 | 3.48 | 0.46 |
| Chart objects with exact plane reduction | 3.21 | 2.77 | 0.42 |
| Packed chart operands with all planes | 2.56 | 2.12 | 0.42 |
| Combined | 2.33 | 1.87 | 0.43 |

The separate numeric improvements are reproducible, including the extra reduction in the packed planner from eliminating redundant plane comparisons. The explicit sort and IEEE tie rule remain the merged procedure. [Merged probe](evidence/exact-planning/planner-baseline-repeat.json) · [Plane reduction only](evidence/exact-planning/planner-prune-repeat.json) · [Packed only](evidence/exact-planning/planner-packed-repeat.json) · [Combined](evidence/exact-planning/planner-candidate-repeat.json).

The same-frame test matched 540 main/mirror results and their ordered packet words, with separate density-threshold, distance-tie, geometry-edit and empty-rebuild cases. The final independent-view test measured 8.97 ms elapsed for the two merged planners, 4.77 ms for the two serial compact planners and 2.69 ms for the independent worker/calling-thread pair at the median. The median join wait was 0.002 ms. This experiment includes worker dispatch and join in elapsed time and intentionally excludes scene-tree synchronization, draw publication and the renderer. Even though the numeric pair can run concurrently, the serial signed route already approaches 60 Hz. There are no runtime worker tasks to cancel or retain across frame or asset changes. [Same-frame test](../../tests/performance/v9_same_frame_check.gd) · [Numeric timing records](evidence/exact-planning/same-frame.json).

## Verification and owner review

- Pinned TypeScript and native project staging passed, including schema/geometry, ordinary game smoke, Gogo/GGX workbench and document transactions. Both macOS exports were locally signed and verified.
- LOD invariants, Forward+ water optics, Compatibility filtered receivers, runtime reload/teardown and landscape generator checks passed. The generator's 30-case settings matrix and eight independent-process fixtures matched.
- All 88 recorded fixed-pose pixel checks had zero changed pixels, including signed host repeats, direct/indirect graphical fixtures and the corresponding #95 baseline images. Fresh browser-native visual comparisons all passed the unchanged limits.
- The frozen source, golden fixtures and prior measured evidence have identical bytes to the merged base. The opt-in route retains the selectable direct ordered submission alternative and existing platform support conditions.

[Regression results](evidence/exact-planning/regression-status.txt) · [Game capture](evidence/exact-planning/example-large-orbit.jpg) · [Maximized modeler capture](evidence/exact-planning/modeler-large-orbit.jpg).
