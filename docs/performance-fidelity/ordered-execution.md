# Ordered terrain execution on Radeon

[#94](https://github.com/resistdesign/bezier-splatting/issues/94) optimizes the opt-in [ordered World Explorer renderer](ordered-terrain.md) delivered in #93. The frozen source's [chart bounds, adaptive density and draw sequence](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L693-L754) run in the shared addon in both native hosts.

| Source operation | Execution change |
| --- | --- |
| Frustum rejection in `outsideFrustum` | Cache source hull centres and half sizes on geometry rebuild. Compute absolute plane normals once for each view, then apply the same distance and extent comparisons. |
| Radial error in `viewPatch` | Reuse the view's near-distance clamp. Each camera retains its own eye, frustum, projection and framebuffer inputs. |
| Near-first draw sequence in `renderTerrain` | Retain compact distance and traversal arrays. Nonnegative single-precision distances widened to binary64 have 29 zero mantissa bits. Pack traversal rank into those bits for a native integer sort and use a full-precision stable comparison if a distance uses them. |
| Consecutive equal-density instances | Pack chart IDs and densities into a retained chart buffer. The indexed indirect commands use one index buffer whose prefix matches each run's index count, and first-instance selects the run's start in chart order. |

Only the verified Radeon Pro 5300M on macOS with Vulkan 1.2.334 selects indirect submission. Godot 4.7's public RenderingDevice API exposes the command but has no indirect-first-instance capability query. Other configurations use ordered direct draws, as does the Radeon if the indirect buffer cannot be allocated or uploaded. Use `--reference-v9-direct` with `--reference-v9-order` in the interactive hosts or `--performance-v9-direct` in the benchmark. The renderer's existing opt-in, attachment and feature checks still apply.

The scene thread publishes immutable chart and command bytes. The compositor owns each view's buffers, retains them until they grow or that view is released, updates each independently when its bytes change and binds them as RenderingDevice draw resources. The command buffer is marked for indirect use so the render graph tracks the command read along with chart-buffer access. Replay decodes the submitted packet on the CPU. [Pinned RenderingDevice implementation](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/rendering_device.cpp#L6159-L6261).

## Reproduction

Use [the pinned staging and signed export commands](README.md#reproduce-the-timed-runs) on the candidate and on main checkpoint `065977a`. The example needs `--resolution 2720x1796` before `--`. Maximize the modeler and confirm that the report records 2720 × 1796 in the actual scene, irrespective of its larger window size.

```bash
# Standalone game
HOST="$ROOT/game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example"
WINDOW_ARGS=(--resolution 2720x1796)
# For the maximized modeler, use the lines below instead.
# HOST="$ROOT/modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler"
# WINDOW_ARGS=()
mkdir "$OUT"
"$HOST" --rendering-method forward_plus --rendering-driver vulkan "${WINDOW_ARGS[@]}" \
  --audio-driver Dummy -- --performance-proof "$OUT" large-world \
  --performance-v9-port --performance-gpu-water --performance-v9-order \
  --performance-sustained --performance-path=orbit
```

Pass an empty workload string and omit the last two flags for the matched owner, basin, lake and large-world runs. Pass `owner --performance-sustained` for the full sustained owner set, with the same rendering switches. Append `--performance-v9-direct` in the candidate to isolate planner changes. To isolate submission, stage copies of the candidate projects, replace only `addons/bezier_splatting/rendering/world_explorer_plan.gd` in each with its `065977a` contents and export those copies. Use the same launch arguments for baseline, submission-only and combined measurements. Record `pmset -g therm` before and after each signed run. Summarize frame records with `node tools/performance-summary.ts REPORT ...`.

Use [the replay and visual commands](ordered-terrain.md#reproduce) for each workload. Repeat the native replay and the graphical ordered terrain fixture with `--performance-v9-direct` appended after `--`. To compare planner work and exercise repeated geometry builds, near poses, projection, viewport and transform changes, copy [the deterministic probe](../../tests/performance/v9_planner_probe.gd) into the baseline staged project's `performance/` directory and run this on both versions.

```sh
"$GODOT" --headless --path "$PROJECT" --script res://performance/v9_planner_probe.gd
CHROME="$CHROME" node tools/performance-browser.ts large-world 2720 1796 "$BROWSER_OUT" sustained
```

## Ordering and scene checks

All 28 frozen browser pass comparisons matched on each submission path across the owner, original basin, seeded lake and large-world workloads. The terrain and reflection replay comes from the ordered rendering callback. The water replay also matched. The fixture checks the packed chart and command words with interleaved densities and a 64-density run. Main and reflected views both reported zero chart and command uploads for the unchanged stationary packet.

The headless planner probe matched 180 baseline selection and order fingerprints. Within each revision, repeated geometry rebuilds preserved exact arrays across the same orbit, near camera, projection, viewport and transform inputs. Median planner time changed from 4.81 to 3.81 ms, including 4.10 to 3.35 ms for culling and density and 0.55 to 0.42 ms for sort and order assembly. These are planner-only measurements. [Baseline probe](evidence/ordered-execution/planner-baseline.json) · [Candidate probe](evidence/ordered-execution/planner-combined.json).

The 12 graphical fixture captures were byte-identical between indirect and direct. Opaque and transparent props behind terrain stayed occluded. The foreground prop stayed visible. The moving caster reduced the target terrain luminance by 0.155, and the adapted mesh receiver lost 0.126 of its luminance across the measured shadow transition. The main view, mirror and projected sunlight shared the retained shadow resource. Moving the camera and waves reused it, moving a mesh refreshed only its dynamic layer, and edits and sun changes refreshed the static resource. A binary resource reload of the edited asset reproduced the fixed-pose image on both submission paths. [Indirect fixture](evidence/ordered-execution/interop-indirect.json) · [Direct fixture](evidence/ordered-execution/interop-direct.json).

The 16 unchanged visual cases passed. The signed game and maximized modeler captures were byte-identical to the matched ordered baseline for all 22 phase captures. [Visual comparisons](evidence/ordered-execution/visual-comparison.json) · [Signed host pixel comparisons](evidence/ordered-execution/pixel-delta.txt).

TypeScript, the pinned native stage and both signed exports passed. The stage ran schema, geometry, standalone scene, Gogo/GGX workbench and document transactions. Focused LOD invariants, Forward+ water optics, Compatibility receivers, runtime reload/teardown and the landscape generator's 30-case matrix passed. The generator reproduced eight fixtures across independent processes. [Regression exit codes](evidence/ordered-execution/regression-status.txt).

## Owner and small-world timing

The signed game and modeler ran at 2720 × 1796 actual scene pixels. The modeler used its maximized 3584 × 2116 window. Both used Radeon Pro 5300M, Vulkan 1.2.334, Godot 4.7 stable, a 60 Hz display, VSync and the same authored data, projected light, optical, reflection and shadow settings. All starting and ending CPU speed limit snapshots for these matched and owner sustained runs were 100%.

Native values are host render-completion intervals in milliseconds at p50 / p95 / p99. The owner rows have 270 samples per host and variant. Basin and lake rows have 60, and the large stationary row has 24.

| Workload | Game baseline | Game combined | Modeler baseline | Modeler combined |
| --- | ---: | ---: | ---: | ---: |
| Owner stationary | 16.65 / 17.13 / 17.20 | 16.66 / 17.15 / 17.31 | 16.62 / 17.40 / 17.48 | 16.65 / 17.15 / 17.31 |
| Owner overview orbit | 16.66 / 16.93 / 17.23 | 16.66 / 16.95 / 17.38 | 16.65 / 16.91 / 17.11 | 16.66 / 16.93 / 17.23 |
| Owner close stationary | 16.65 / 17.12 / 17.29 | 16.65 / 17.20 / 17.40 | 16.64 / 17.37 / 17.47 | 16.65 / 17.07 / 17.32 |
| Owner close orbit | 16.66 / 17.19 / 17.31 | 16.70 / 17.23 / 17.35 | 16.67 / 17.28 / 17.55 | 16.67 / 17.23 / 17.39 |
| Owner pan and zoom | 16.67 / 16.94 / 17.24 | 16.66 / 17.01 / 17.30 | 16.66 / 16.87 / 17.12 | 16.66 / 16.96 / 17.15 |
| Original basin orbit | 16.67 / 17.13 / 17.22 | 16.66 / 16.99 / 17.32 | 16.64 / 17.00 / 17.13 | 16.59 / 17.32 / 17.67 |
| Seeded lake orbit | 16.66 / 17.20 / 17.53 | 16.66 / 17.16 / 17.31 | 16.67 / 17.11 / 17.38 | 16.66 / 17.08 / 17.39 |
| Large-world stationary | 16.58 / 17.06 / 17.28 | 16.62 / 17.18 / 17.32 | 16.60 / 17.17 / 17.19 | 16.66 / 16.97 / 16.98 |

First-motion owner pan/zoom intervals across the three candidate repeats were 16.42, 16.09 and 15.91 ms in the game and 16.01, 15.98 and 16.73 ms in the modeler. The modeler basin orbit p99 increased by 0.54 ms with its median near 60 Hz. The 24-sample matched modeler large orbit had a lower median (21.68 → 16.77 ms) and a higher p95 (30.13 → 34.85 ms). The separate 270-sample run below measured the sustained path. [Full per-phase timing, first samples and workload counters](evidence/ordered-execution/timing-summary.json.gz).

The fresh frozen browser runs used Chrome WebGL 2 through ANGLE Metal on the same Radeon at 2720 × 1796. In the sustained large orbit, browser animation callbacks were 16.70 / 18.40 / 18.70 ms at p50 / p95 / p99, the browser GPU timer median was 12.38 ms, and main and reflected planner medians were 2.80 and 2.00 ms. Browser callbacks track refresh scheduling. The sampled GPU timer, native viewport timer and native completion interval cover different work. [Browser large orbit](evidence/ordered-execution/browser-large-world.json.gz) · [Browser owner paths](evidence/ordered-execution/browser-owner.json.gz).

## Sustained large-world orbit

Each entry covers three 90-frame repeats. The baseline uses the signed #93 ordered builds, measured again for this task. The #93 builds predate the final mirror telemetry read after draw, so the raw baseline mirror counters may reflect the preceding frame. The signed combined path and the isolated variants used the same launcher and full-quality scene. The modeler stayed maximized throughout.

| Execution path | Game p50 / p95 / p99 (ms) | Game over 16.67 ms | Modeler p50 / p95 / p99 (ms) | Modeler over 16.67 ms |
| --- | ---: | ---: | ---: | ---: |
| Ordered baseline | 25.76 / 36.34 / 41.60 | 270 / 270 | 26.45 / 40.83 / 47.20 | 270 / 270 |
| Planner only, forced direct | 22.91 / 30.61 / 38.88 | 270 / 270 | 23.00 / 27.15 / 38.72 | 270 / 270 |
| Indirect submission only | 20.48 / 22.51 / 32.47 | 268 / 270 | 20.76 / 22.88 / 25.04 | 270 / 270 |
| Planner and indirect submission | 17.68 / 20.04 / 21.37 | 220 / 270 | 18.26 / 21.99 / 26.04 | 228 / 270 |

Table runs started and ended at a reported 100% CPU speed limit, except the isolated game submission trial, which ended at 97%. The other cooled game submission trial started at 100% and ended at 97%, with a 20.45 ms median. The report bundle retains the earlier thermally limited runs too. [Thermal snapshots](evidence/ordered-execution/thermals.txt) · [Per-phase timing and raw reports](evidence/ordered-execution/).

Fresh signed exports from the exact merged commit `065977a` confirmed the large-orbit result. The game repeat at a 100% start and end limit measured 25.01 ms on main and 17.66 ms combined. In the modeler, a pair starting at 100% and ending at 95% measured 25.89 ms on main and 18.15 ms combined. A separate combined modeler repeat ended at 97% and measured 18.00 ms. Its p99 was 26.21 ms, compared with 35.26 ms in the 95% combined run. [Exact main game](evidence/ordered-execution/repeat-main-example-2.json.gz) · [Exact main modeler](evidence/ordered-execution/repeat-main-modeler-2.json.gz) · [Combined game repeat](evidence/ordered-execution/repeat-combined-example-1.json.gz) · [Combined modeler repeats](evidence/ordered-execution/repeat-combined-modeler-1.json.gz), [second run](evidence/ordered-execution/repeat-combined-modeler-2.json.gz).

The combined orbit reduced median render completion time by 31% in each host. The p50 gap to 16.67 ms is 1.01 ms in the game and 1.59 ms in the modeler. The earlier main/mirror ordered callback pair for the signed game was 2.66/1.78 ms at p50 and 2.68/1.81 ms in the modeler.

On the combined sustained orbit, both hosts retained median counts of 2,718 main and 1,756 reflected ordered runs. The median main view rendered 1,043,456 splat cells. Each view issued one RenderingDevice call. The measured median main/mirror callback CPU times were 0.07/0.08 ms in each host. The chart packet cost 15,588/10,812 bytes at the median and the new command packet cost 54,360/35,120 bytes. The largest observed chart and command uploads fit in retained 16 KiB and 64 KiB buffers per view. This trades additional moving-view upload bytes for fewer CPU draw calls. Stationary packets incurred zero chart or command uploads after warmup.

Combined main/mirror planner medians were 6.42/6.53 ms in the game and 6.49/6.60 ms in the modeler. Of those times, culling and density accounted for 4.51/5.23 ms in the game and 4.55/5.26 ms in the modeler. Total main viewport GPU medians were 8.93 ms and 8.88 ms. Explicit main/mirror opaque GPU intervals were 4.68/1.58 ms and 4.34/1.50 ms, with each interval covering its own view. Reported total video memory was 504,503,600 bytes in the game and 558,374,704 bytes in the modeler at the median. Both completed the orbit with one static shadow update, a retained shadow resource and zero engine shadow draws for the matched workload. Main and reflected chart/density evaluation remains the largest measured CPU cost.

[Game orbit capture](evidence/ordered-execution/example-large-orbit.jpg) · [Maximized modeler orbit capture](evidence/ordered-execution/modeler-large-orbit.jpg).
