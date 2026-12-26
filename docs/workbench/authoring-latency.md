# Terrain authoring latency

This report follows [#103](https://github.com/resistdesign/bezier-splatting/issues/103), the control-edit follow-up to [#27](https://github.com/resistdesign/bezier-splatting/issues/27) before [#28](https://github.com/resistdesign/bezier-splatting/issues/28). The source of truth remains the authored patch coefficients held by the document. The workbench installs candidates through the existing terrain node. The browser procedures, shaders and GPU submission algorithms are unchanged.

## Where the pause came from

The original pinned signed modeler reproduced 38.3 ms commit time for 6 × 6 and 8.46 s for 96 × 96. The previews installed in 0.32 ms and 27.0 ms respectively. A separate instrumented source run reproduced 8.45 s on the same 96 × 96 scene. The graphics backend, 1496 × 1092 native preview, coefficients and edit stencil matched. [Signed small](evidence/authoring-latency/baseline-small.json) · [Signed large](evidence/authoring-latency/baseline-large.json) · [Instrumented phase log](evidence/authoring-latency/baseline-stages.txt).

| Unchanged 96 × 96 release phase | Wall time |
| --- | ---: |
| Build candidate record, begin, put | 35.9 ms |
| Encode draft and current for no-op comparison | 2.641 s |
| Validate and encode revised draft | 1.281 s |
| Read canonical binary64 text and validate again | 3.160 s |
| Publish history and check dependency existence | 4.64 ms |
| Return from changed listeners, including full dirty encoding | 1.297 s |
| Sync the preview's document snapshot and refresh bounds | 13.6 ms |

The coefficient transaction canonicalizes changed rows with the original codec and keeps unchanged canonical records shared. It validates affected seams with the full validator's physical error calculation and checks the transformed hull and dependency availability. It adjusts history bytes by exact on-wire field lengths and retains the existing byte and revision limits. The workbench uses revision identity for dirty and undo/redo state queries. Ordinary grouped commands and persistence still use full validation. Full grouped validation and file writes use one detached job with a main-thread publication step. [Document contract](../document-model/README.md#document-and-runtime-contract).

## Signed result

On the Intel Mac with a Radeon Pro 5300M, the cooled pairs started at a reported CPU speed limit of 100%. At 1496 × 1092, the 6 × 6 release callback fell from 39.7 to 1.27 ms and the 96 × 96 callback from 8.61 s to 44.2 ms for the same edit stencil. The corresponding large preview installation fell from 27.6 to 17.5 ms. The small pair's runtime files matched byte for byte and both fixed-pose renders matched pixel for pixel. The exported coefficients reopened in the addon-only game. [Small baseline](evidence/authoring-latency/cooled-baseline-small.json) · [Small result](evidence/authoring-latency/cooled-final-small.json) · [Large baseline](evidence/authoring-latency/cooled-baseline-large.json) · [Large result](evidence/authoring-latency/cooled-final-large.json) · [Game round trip](evidence/authoring-latency/game-roundtrip.log).

| 96 × 96 series interval | p50 | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Release to accepted revision | 41.3 ms | 44.9 ms | 49.8 ms |
| Release to workbench callback return | 56.1 ms | 60.0 ms | 66.8 ms |
| Release to next process frame | 231.6 ms | 253.2 ms | 253.5 ms |
| Release to completed host draw | 1,429.5 ms | 1,459.3 ms | 1,495.8 ms |
| Undo/redo to callback return | 29.0 ms | 30.9 ms | 30.9 ms |
| Undo/redo to next process frame | 46.2 ms | 208.1 ms | 208.1 ms |

All 36 releases published once, and the 12 history actions restored the exact scene. The series ended at a reported CPU speed limit of 84%. Peak sampled Godot static allocations were 347.6 MB. History retained ten revisions totaling 31,303,909 encoded bytes, including 3,130,394 bytes for the current revision. [Timing, memory and revision records](evidence/authoring-latency/cooled-final-large.json) · [Thermal limits](evidence/authoring-latency/thermal-limits.txt) · [Native large edit](evidence/authoring-latency/large-edit.jpg).

The document met the 250 ms release-to-revision target. The workbench missed the 100 ms responsiveness target when a geometry revision invalidated the renderer's derived data. An instrumented source run measured 213 ms of main-thread shadow geometry preparation on the edited revision, about 12 ms for adaptive terrain refresh and about 4 ms to recreate the shadow pipeline on the render thread. The 1.50 s longest wait for a completed draw includes downstream rendering and synchronization. This follow-up leaves the ordered renderer's invalidation strategy intact and requests owner disposition on the remaining latency before sculpting. [Derived rebuild timings](evidence/authoring-latency/derived-rebuild-stages.txt).

## Regression gates

Linux and local pinned checks cover document transactions, addon installation, geometry, terrain materials, generator, LOD, collision, runtime and the water services. The document tests compare canonical bytes and history size against the full codec, exercise C0/C1 and placed bounds, and verify no-op, stale rejection, undo/redo, branching, background cancellation, save conflicts and export. [Document tests](evidence/authoring-latency/document-tests.json) · [Local suites](evidence/authoring-latency/headless-suites.txt).

Both ordered submission paths matched 28 browser lists each. All 180 original planner fingerprints and 540 paired views matched, and all 16 browser/native visual comparisons passed. The fixed-pose rerun matched 50 of 52 local #27 captures pixel for pixel. Both geometry-only deltas fall within the previously recorded independent-launch variation. The dry and wet #98 fixtures also passed on both paths. [Direct](evidence/authoring-latency/replay-direct.json) · [Indirect](evidence/authoring-latency/replay-indirect.json) · [Planner](evidence/authoring-latency/planner.json) · [Paired views](evidence/authoring-latency/paired-views.json) · [Visual comparisons](evidence/authoring-latency/browser-native.json) · [Fixed poses](evidence/authoring-latency/fixed-pose-comparison.txt).

The inactive signed game and modeler averaged 60.01–60.03 host render completions per second at 2720 × 1796 over 270 samples per workload. The owner p95s were 17.02 ms in the game and 17.05 ms in the modeler. The large-world p95s were 16.92 ms and 16.89 ms. The corresponding signed game and modeler orbit frames matched pixel for pixel. These are full-quality checkpoint runs. [Game owner](evidence/authoring-latency/example-owner.json.gz) · [Modeler owner](evidence/authoring-latency/modeler-owner.json.gz) · [Game large-world](evidence/authoring-latency/example-large-world.json.gz) · [Modeler large-world](evidence/authoring-latency/modeler-large-world.json.gz) · [Host comparison](evidence/authoring-latency/signed-host-pixels.txt).

## Reproduce

Use the pinned official Godot 4.7 stable and Estragon beta.70. Build both hosts from the selected revision. On the Intel Mac, scope each run to one foreground graphical process using Forward+ on Vulkan. Record the adapter, framebuffer and pre/post `pmset -g therm`. The proof bundle used a separate application name to isolate its user data and driver cache.

```sh
yarn typecheck
yarn native:projects check "$GODOT" "$ESTRAGON_SDK" "$STAGED"
yarn native:projects export "$GODOT" "$STAGED/modeler" "$TEMPLATES" "$MODEL_PACKAGE"
yarn native:projects export "$GODOT" "$STAGED/example" "$TEMPLATES" "$GAME_PACKAGE"

"$MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --reference-v9-order --control-net-proof "$SMALL_RUN"
"$MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --reference-v9-order --control-net-proof "$LARGE_RUN" --control-net-large --control-net-latency-series
"$GODOT" --path "$STAGED/example" --rendering-method forward_plus --rendering-driver vulkan \
  --script res://performance/control_roundtrip.gd -- --scene "$SMALL_RUN/edited.runtime.json" "$SMALL_RUN/report.json"

"$MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --performance-proof "$CHECKPOINT" large-world --performance-v9-order --performance-v9-port \
  --performance-gpu-water --performance-sustained --performance-path=orbit \
  --performance-framebuffer=2720x1796
```

Use a fresh output directory for each run. For the unchanged baseline at `b3c0430`, omit the series flag. The final series records 36 releases through the real workbench controller, starting from the same generated terrain and view as the single-edit proof. It alternates drag and numeric input across a tangent row, shared edge and four-chart corner, then runs six undos and six redos plus no-op and cancel checks. Release-to-revision, callback return, next process frame and next completed draw are independent observations. The test measures host render completions.
