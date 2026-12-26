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
