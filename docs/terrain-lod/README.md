# Camera-adaptive terrain LOD and culling

Enable `adaptive_lod` on an imported `BezierTerrain3D` in a running Godot scene. The renderer uses the viewport's active Camera3D, render scale, framebuffer dimensions, projection and clipping planes. `projected_lod` and `view_culling` independently control density selection and CPU frustum rejection. `minimum_density` and `density` set the preferred lower and upper cell counts per patch axis. `pixel_error` controls the projected positional error heuristic. The default remains the fixed-density renderer for existing scenes. `reference_triangles` selects the existing indexed comparison path.

`cell_budget` limits total submitted cells. The maximum is 1,048,576, and the effective budget always allows at least one cell per authored patch. The planner reserves minimum coverage for every eligible patch. If the requested minimum exceeds the budget, it lowers the minimum uniformly and allocates additional cells from near to far. `rendering_counts()` reports submitted and culled patches, cells, carrier triangles, tested chunks and patches, achieved density, budget pressure, framebuffer size and the most recent CPU planning and update times.

## View planning

The [shared planner](../../addons/bezier_splatting/rendering/view_plan.gd) takes chart hulls and local error bounds. The terrain specialization derives each height hull from its Bézier control points and the Taylor remainder from bounded second derivatives. It groups patches into 6×6 chunks. The planner expands each hull using the lowest possible density for that plan, transforms it to world space, and builds chunk bounds from the expanded hulls. Frustum-plane tests keep intersecting boxes and skip individual tests inside fully visible chunks. Near-side depth comes from the closest support point of each surviving world box along the camera's forward axis. Its order controls budget priority and batch creation. Godot sorts and submits the actual draw calls.

The density scales with the square root of estimated projected Taylor error, using the v9 safety factor of 1.5. Perspective uses the closest positive depth, with maximum requested density when the hull intersects the near plane. Orthographic scale depends on the viewport axis and camera size. Density is grouped in four-cell increments with a 12% hysteresis band. Each viewport renderer retains its own history and replans when the camera, framebuffer, transform or controls change.

For a reflection rendered with its own Camera3D, put a terrain instance referencing the same asset in an isolated SubViewport world. That instance plans against the reflection camera. The [second viewport capture](evidence/alternate-view.png) exercises this path with an independent orthographic camera at 640×480. Planar reflection composition and ReflectionProbe integration remain future work. Set `preserve_shadow_casters` to retain off-camera patches as shadow-only geometry at the budgeted minimum. Godot's light pass decides which retained patches to draw. The native check retained 10 off-camera batches and recorded 11 shadow-pass draws. Shadow density currently uses the camera-selected or minimum density. Light-specific projected shadow error is unmeasured.

The pixel error is a density heuristic. It bounds neither final silhouette error nor shading changes at patch boundaries, and the near-plane and budget rules can override its estimate. Object-specific XYZ curvature and tangent/depth policy are covered by #49.

## Reproduce

Use the repository's pinned Node/Yarn and Godot 4.7 stable. Each output directory must be new.

```sh
yarn typecheck
yarn lod:check "$GODOT" /tmp/bezier-lod-core core
yarn lod:check "$GODOT" /tmp/bezier-lod-native
yarn native:projects check "$GODOT" "$ESTRAGON_SDK_ZIP" /tmp/bezier-lod-hosts
yarn addon:check "$GODOT" /tmp/bezier-lod-hosts /tmp/bezier-lod-addon
```

The headless planner check covers 24, 48, 96, 192 and 384-unit worlds in both projections. It checks near-first order, budget pressure, unchanged-view stability, framebuffer scaling and 192,336 reconstructed tangent carrier vertices from rejected patches under a translated, sheared and reflected basis. The graphical run renders all five sizes. Coverage comparisons found zero missing foreground pixels across 104,896 near-plane ridge pixels, 130,021 orthographic ridge pixels and 121,175 lake pixels. The captures show the [near-plane comparison](evidence/near-culled.png), [orthographic edge comparison](evidence/ortho-culled.png) and [384-unit adaptive lake](evidence/large-adaptive.png). Fixed references and frame-by-frame data are in [the evidence directory](evidence/).

## Native measurements

Intel Core i7-9750H, macOS 26.7.3 (25G342), Radeon Pro 5300M, Vulkan API 1.2.334, Forward+, Godot 4.7.stable.official.5b4e0cb0f. The rendered viewport was 480×320. Each fixed/adaptive comparison holds the camera, material, lighting, scene and density cap constant. Viewport CPU/GPU values are medians from eight frames after eight warm-up frames. CPU plan and update values measure the configuration change immediately preceding each steady-state run. Update includes planning and native batch churn.

| World | Mode | Submitted patches | Cells | Visible draws | Viewport CPU ms | GPU ms | Plan / update ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 24 | Fixed, CPU culling off | 36 | 36,864 | 36 | 0.148 | 2.165 | 0.29 / 0.99 |
| 24 | Fixed, CPU culling on | 36 | 36,864 | 36 | 0.151 | 2.226 | 0.41 / 0.50 |
| 24 | Adaptive, CPU culling on | 36 | 29,264 | 36 | 0.121 | 1.834 | 0.43 / 0.75 |
| 384 | Fixed, CPU culling off | 9,216 | 589,824 | 2,858 | 3.534 | 6.441 | 70.16 / 303.55 |
| 384 | Fixed, CPU culling on | 2,863 | 183,232 | 2,858 | 3.783 | 6.355 | 27.78 / 166.38 |
| 384 | Adaptive, CPU culling on | 2,863 | 139,744 | 2,858 | 3.739 | 6.243 | 22.92 / 37.36 |

The 384-unit comparison lowered submitted cells by 76.3%. Godot's own frustum culling remains active in all modes, which accounts for the identical visible draw counts. Mean absolute RGB difference from fixed density was 0.0018 out of 255 for the 24-unit adaptive frame. At 384 units it was 0.0206 against the fixed frame with matching culling. RGB averages summarize these frames and can hide localized differences.

The five-pose lake path used a cap of 32 and 0.35 pixel error. It submitted 312,960–347,984 cells. After the initial configuration change, 0–10 retained patches changed resolution per step. Camera changes took 28.46–34.54 ms for planning plus batch updates, exceeding 16.67 ms on this run. The path frames were sampled after rendering settled at each pose. Render-thread and post-draw measurements therefore describe those frames. Display-delivered FPS and other desktop/mobile GPUs remain untested. End-of-run memory counters were 9.4 MB of buffers and 38.4 MB of textures for the engine, including shadow allocations. The [native report](evidence/report.json) includes per-pose timings, carrier counts, p90 and post-draw cadence. The [headless report](evidence/planner.json) records all projection cases.
