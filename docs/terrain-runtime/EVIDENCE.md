# Terrain runtime acceptance evidence

Runs used Godot `4.7.stable.official.5b4e0cb0f` on Intel macOS 26.7.3 (25G342) with Jolt physics. The native game and workbench used Compatibility on the Radeon Pro 5300M and OpenGL 4.1 ATI-7.1.8. The workbench used Estragon `0.1.0-beta.70`. The [runtime guide](README.md#reproduce-the-verification) has the fixture and export commands.

## Results

- **PASS** Different-sized terrain instances rendered in independent viewport worlds. Shared authored snapshots also worked within one world. A terrain's patch edit changed its analytical query immediately and preserved the shared source and sibling height. The test checked invalid JSON, an unknown placement, stale revisions, layered material settings, and an independent paint upload.
- **PASS** A reload changed one instance from 3 × 3 to 4 × 4 charts while the 7 × 7 instance kept its terrain revision and height. A subsequent same-layout reload reused the renderer and refreshed the coefficients, analytical queries and Jolt proxy. Clearing the active terrain removed renderer submissions and collision shapes.
- **PASS** Each run created and separately reloaded two terrains over 10 cycles, alternating terrain deletion and whole-scene teardown. Weak references to replaced and freed assets, evaluators, renderer nodes, atlas textures, multimeshes, carrier meshes, shader materials and collision shapes cleared. The final run exited with live terrain resources and a reload queued, with no engine leak diagnostics.
- **PASS** The signed macOS game export loaded packaged native resources, loaded and reloaded portable files, and ran the same frame and lifecycle checks. The export check verified absence of the addon editor importer and Estragon.
- **PASS** The headless `yarn native:projects check` smoke and the graphical Gogo/GGX workbench smoke mounted the production terrain node with the native layered material and shadow scene. The graphical smoke used the staged modeler with `--script res://workbench/smoke.gd -- --capture PATH.png`.

## Measurements

| Run | Cycles | Settled node / resource counts | Peak live / settled engine video bytes |
| --- | ---: | ---: | ---: |
| [Headless](evidence/headless.json) | 10 | 2 / 29 | 0 / 0 (headless) |
| [Native Compatibility](evidence/native.json) | 10 | 2 / 29 | 22,101,783 / 21,239,259 |
| [Signed macOS game export](evidence/export.json) | 10 | 2 / 29 | 19,971,591 / 19,109,067 |

The settled allocation count was stable across all 10 cycles in each run. Video bytes are Godot's process-wide renderer counters, including persistent engine allocations. The small and large viewports each read back 384 × 272 pixels. Masking the small viewport changed 5,663 pixels and the other viewport changed zero. After reload, the small renderer reported 256 splats, 512 carrier triangles and one grouped submission. The large renderer reported 784 splats, 1,568 carrier triangles and four grouped submissions. The workload measures isolation and teardown. Backend throughput, delivered FPS, and other physical devices or rendering backends were outside this run.

| 3 × 3 terrain, before reload | 7 × 7 terrain |
| --- | --- |
| ![Small native terrain viewport](evidence/small-viewport.png) | ![Large native terrain viewport](evidence/large-viewport.png) |

![Native production terrain mounted in the Estragon workbench viewport](evidence/workbench-preview.png)
