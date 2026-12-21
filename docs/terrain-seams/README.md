# Terrain carrier seams, coverage and depth

`BezierTerrain3D.surface_mode` defaults to **Joined cells**. It evaluates four Bézier positions for each native quad carrier, with neighboring cells sharing the same corner samples. Godot rasterizes those quads with ordinary triangle depth in the active camera and light passes. The renderer keeps one carrier buffer per density in the adaptive path and the authored data stays a grid of bicubic patches.

The historical **Tangent guard** mode uses a half-width of 0.8 times the sample spacing. Independent planes can intersect where their footprints overlap. At grazing angles a plane can win depth well ahead of the surface, or fail to cover it when its neighbors tilt away. **Narrow tangent guard** shrinks the half-width to 0.55. This reduces overlap, but the close test exposed holes between cells. Away from chart borders, the nominal sum of projected footprints in chart space is 2.56 cell areas with the original guard, 1.21 with the narrow guard and one cell area with joined cells. Screen-space overdraw also depends on camera angle and occlusion.

## Mixed density and diagnostics

At each continuous grid edge shared by two submitted patches, the planner sends both carriers the smaller of their final edge segment counts, after the view and budget have chosen density. Border vertices snap monotonically to that shared lattice. With 7 and 3 cells, for example, both sides still visit every point on the 3-segment edge. Repeated border vertices collapse a triangle where needed, while the remaining triangles join the interior lattice directly. The technique applies to integral densities without requiring one to divide the other. Corners stay fixed. The runtime coordinates edges only when the source edge controls agree. Authored discontinuities retain their own boundary profiles. The existing conservative culling hull also encloses the joined representation.

- **Cell boundaries** shows the sample lattice.
- **Footprint overlap** shows the nominal count of tangent footprints at each chart coordinate. Joined cells have unit coverage within the chart.
- **Surface error** warms the color with the absolute vertical difference between the rasterized carrier and the analytic Bézier at the interpolated UV.
- **Patch edges** marks ordinary edges green and mixed-density edges amber. Red near an edge indicates carrier height deviation, including interpolation along a shared curved boundary.

The shared segment-count policy, monotone snapping and native depth comparisons also apply to regular oriented XYZ charts. The terrain implementation uses implicit X/Z neighbors and unreversed edge parameters. General charts need explicit edge ownership, orientation and parameter reversal, a shared XYZ boundary value, and vector error and fold-over diagnostics. At a crease, positions can share samples while normals remain separate. Those cases belong to #49.

## Reproduce

Use the pinned Godot 4.7 stable and contributor toolchain. Each output directory must be new.

```sh
yarn typecheck
yarn terrain:check "$GODOT" /tmp/bezier-seams seams
yarn lod:check "$GODOT" /tmp/bezier-lod-regression
yarn terrain:check "$GODOT" /tmp/bezier-tangent-regression
yarn native:projects check "$GODOT" "$ESTRAGON_SDK_ZIP" /tmp/bezier-hosts
yarn addon:check "$GODOT" /tmp/bezier-hosts /tmp/bezier-addon
```

The native test uses a continuous 24-unit ridges fixture with 36 patches. At each pose it draws each mode with the same camera, batches, material and lighting, then reads Godot's opaque depth buffer outside the timing window. The comparison surface uses 128×128 samples per patch and evaluates the source Bézier on each vertex. It still interpolates between samples. The grazing comparison also measures convergence from 64 to 128 samples per patch. Linux headless CI covers the live 7-to-3 edge setup, its removal when densities equalize and an authored discontinuity.

The close and grazing poses use 16 cells per axis. The far case uses eight. The two transition frames reuse the same adaptive instance and change its camera position, keeping the density cap at 32 and projected error at 2.4 pixels. The reflected camera mirrors the last pose about the vertical plane X=0 and renders at 400×300 in its own world. The shadow check uses a directional light and an ordinary opaque receiver. Shadow-only terrain geometry lets the receiver show the effect of the native light pass separately from main-view coverage.

## Native measurements

Godot 4.7.stable.official.5b4e0cb0f, Forward+ on a Radeon Pro 5300M, Vulkan API 1.2.334, Intel Core i7-9750H, macOS 26.7.3 (25G342). The main framebuffer is 480×320. Timings cover 12 native viewport frames after eight warm-up frames per mode. Camera poses are held for each timing sample. The reported post-draw cadence has VSync disabled and does not measure display-delivered FPS.

| Pose | Cells | Joined missing / extra pixels | Joined mean / p95 / max depth error | Original guard mean depth error | Narrow guard mean depth error | GPU ms joined / original / narrow / dense |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Close | 7,680 | 39 / 15 | 0.01327 / 0.01458 / 14.317 | 0.04586 | 0.01700 | 0.886 / 1.109 / 0.971 / 3.772 |
| Far | 2,304 | 33 / 17 | 0.04067 / 0.05904 / 24.345 | 0.13747 | 0.05276 | 0.711 / 0.712 / 0.569 / 3.185 |
| Grazing | 9,216 | 69 / 4 | 0.00662 / 0.00831 / 14.337 | 0.02034 | 0.00786 | 0.817 / 0.961 / 0.947 / 2.197 |
| Transition | 32,288 | 11 / 7 | 0.00087 / 0.00211 / 6.457 | 0.00207 | 0.00079 | 1.431 / 1.484 / 1.313 / 2.314 |
| Next pose | 33,904 | 1 / 2 | 0.00044 / 0.00144 / 0.062 | 0.00073 | 0.00036 | 1.247 / 0.915 / 0.715 / 2.192 |
| Mirrored | 35,216 | 15 / 0 | 0.00407 / 0.00472 / 11.234 | 0.01273 | 0.00491 | 1.190 / 1.312 / 1.220 / 1.717 |

Errors are view-axis distances in scene units over pixels occupied in both renders. A missing pixel counts as interior when its four immediate neighbors have dense-reference depth. Joined cells had zero interior misses in all six views. The narrow guard missed 60 interior pixels in the close view. With edge coordination disabled for the otherwise identical first transition frame, two interior pixels disappeared. The camera move retained 23 mixed-density edges and resized six existing batches. The captures show [close joined cells](evidence/close-joined.png), [close narrow guard](evidence/close-narrow.png), [far](evidence/far-joined.png), [grazing](evidence/grazing-joined.png), [first transition](evidence/transition-joined.png), [next transition](evidence/transition-next-joined.png) and the [mirrored view](evidence/mirror-joined.png).

The largest depth difference was 24.345 units at the far pose. A small silhouette or occlusion boundary change can select a different visible layer. At the grazing pose even the 64-to-128 reference comparison had a 14.278-unit maximum with five coverage disagreements, despite mean error of 0.00044 units. Use denser carriers or a smaller projected error when silhouettes or intersections need closer agreement. At a mixed edge, the coarser lattice also sets the local interpolation error on the fine side. Joined carriers still approximate the surface between corners and can change silhouette when density changes.

The [receiver capture](evidence/shadow-joined.png) used 36 native shadow draws and 28 mixed-density edges. The dense caster shadow covered 15,930 pixels, thresholded by a drop of more than 30 in the 8-bit red channel from an unshadowed receiver. Joined cells missed five pixels and added one. The original guard missed two and added nine. The narrow guard missed four and added five. This measures the visible shadow on the receiver with Godot's bias and filtering. Reflection composition and independent light-space density tuning remain outside this test.

Each joined cell submits two carrier triangles. The dense reference submits 1,179,648 triangles before Godot culling. Joined viewport CPU medians ranged from 0.085 to 0.147 ms, and the two transition plans took about 0.38 ms each before batch updates. GPU time improved in some views and increased by about 0.33 ms at the next transition compared with the original guard. End-of-run engine memory counters were 6.12 MB for buffers and 38.39 MB for textures, including the shadow resources. The [raw report](evidence/report.json) includes exact per-mode counts, p90, opaque depth and shadow comparisons. [Compatibility startup](evidence/compatibility-smoke.txt) passed on the same Mac. The depth and timing comparisons cover Forward+ on this GPU.
