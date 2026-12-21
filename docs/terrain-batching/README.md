# Native terrain draw grouping and GPU layout

`BezierTerrain3D` uses grouped draws by default when adaptive rendering is enabled, the surface is in Joined cells mode, and Godot is using Forward+ or Compatibility. Turn off `batch_submissions` to use the per-patch reference with the same view planner, cell budget and materials. Tangent guard modes, fixed density scenes using the fixed renderer, and Mobile use the existing paths. The native depth and light passes remain shared. GPU carrier data is transient and the authored Bézier controls and collision proxy retain their original formats.

## Layout and updates

- Godot submits one indexed MultiMesh per visible **6×6 chunk, density and shadow mode**. The mesh uses the same winding and diagonal as the native joined quad. A template at density N has `(N+1)²` vertex records and `2N²` triangles per chart. Templates are shared across that terrain instance's groups at the same density. A bounded native AABB encloses every submitted chart in a group. Main-view geometry and retained shadow-only casters cannot leak into each other's passes.
- Each chunk packs its Bernstein rows into a 4×36 RGBA32F texture, including padding for a partial edge chunk. Each chart uses four adjacent texels in its row. The shader reads the coefficients at the vertices and passes them flat into the shared analytic shading code. The same coefficients supply displacement, normal shading and the material coordinates in both paths.
- The instance upload uses 16 float32 values per patch, including a 3D transform and four custom lanes. Each lane stores one six-bit edge density and four bits of patch index. All packed integers fit in 0–1023, so the Compatibility renderer's reduced custom-data precision can preserve the values. Batch capacities grow to fit and stay bounded by the 36-patch chunk. The indexed template cap is 64 cells per patch axis. The planner's whole-view cap is 1,048,576 cells.
- Moving the camera changes only dependent groups. The CPU compares chart membership, density and shadow mode with the previous view, including neighbors whose joined edge depends on a changed chart. It sorts the affected groups by chart index and uploads only when their packed payload changes. A static signature leaves the planner and upload state untouched. Same-layout coefficient edits keep the adaptive renderer, refresh changed atlas chunks and update affected bounds and edge metadata. An edited chunk uploads 2,304 coefficient bytes when it is next used. Layout changes rebuild the renderer. Both paths leave collision independent.

Global density-only groups would submit still fewer draws, but each group would span more of the world and Godot would have less spatial information for pass culling. Per-chunk groups preserve that information. The comparison uses the native CPU planner and its per-patch baseline. The runner also reports whether Godot exposes a RenderingDevice and an indirect command-buffer API. An indirect compute path would add renderer-specific view, visibility and shadow synchronization where the CPU path already submits bounded native batches. The tested implementation uses native MultiMesh submission on both backends. [Godot MultiMesh buffers](https://docs.godotengine.org/en/stable/classes/class_renderingserver.html#class-renderingserver-method-multimesh-set-buffer) · [Godot MultiMesh custom data](https://docs.godotengine.org/en/stable/classes/class_multimesh.html)

## Reproduce

Use the repository's pinned Godot and contributor toolchain. Output directories must be new.

```sh
yarn typecheck
yarn lod:check "$GODOT" /tmp/bezier-batch-core core
yarn terrain:check "$GODOT" /tmp/bezier-batch-forward batching
yarn terrain:check "$GODOT" /tmp/bezier-batch-compat batching-compat
yarn terrain:check "$GODOT" /tmp/bezier-batch-materials materials-compat
yarn terrain:check "$GODOT" /tmp/bezier-batch-lighting lighting
yarn native:projects check "$GODOT" "$ESTRAGON_SDK_ZIP" /tmp/bezier-batch-hosts
yarn addon:check "$GODOT" /tmp/bezier-batch-hosts /tmp/bezier-batch-addon
```

The harness draws a 24-unit ridges scene with 36 patches and a 384-unit lake with 9,216 patches. Both representations use the same viewport, camera, lighting, geometry and cell settings. Static views hold density constant and submit the complete worlds. A separate 12-pose moving path uses adaptive density and the same camera movement in each mode. Static timing uses 12 frames after ten warm-up frames. Motion timing samples each pose without framebuffer readback in the timed loop. Render GPU timings can lag the pose submission. Post-draw cadence excludes display presentation. A separate interpolated-normal run probes fragment normal work without changing the default analytic-normal setting.

The tests capture native color and, on Forward+, resolved opaque depth outside timed loops. An independent mirrored viewport exercises reflected placement and native shadow-only batches. A view-stable coefficient edit and an explicit no-op regroup verify upload accounting and the actual framebuffer.

## Results

Godot 4.7.stable.official.5b4e0cb0f on an Intel i7-9750H Mac, macOS 26.7.3 (25G342), Radeon Pro 5300M. Forward+ used Vulkan API 1.2.334 and Compatibility used OpenGL 4.1 ATI-7.1.8. Main frames are 480×320 and the mirror is 400×300. Each table entry shows per-patch → grouped values. These measurements describe this device and fixture.

| Backend and static scene | Cells in both modes | Actual visible draws | Viewport CPU median ms | Viewport GPU median ms | First submission update ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Forward+, 24 units | 20,736 | 36 → 1 | 0.185 → 0.062 | 1.244 → 0.889 | 33.3 → 33.3 |
| Forward+, 384 units | 589,824 | 9,216 → 256 | 11.260 → 0.487 | 17.035 → 4.026 | 400.2 → 183.2 |
| Compatibility, 24 units | 20,736 | 36 → 1 | 0.434 → 0.088 | — | 8.6 → 9.3 |
| Compatibility, 384 units | 589,824 | 9,216 → 256 | 84.425 → 5.688 | — | 382.4 → 230.5 |

| Backend and moving scene | Actual draws median | Planner median ms | Complete view update median ms | Viewport CPU median ms | Viewport GPU median ms | Post-draw interval median ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Forward+, 24 units | 36 → 1 | 0.418 → 0.393 | 0.617 → 0.505 | 0.129 → 0.069 | 1.046 → 0.911 | 2.01 → 2.42 |
| Forward+, 384 units | 3,250.5 → 272.5 | 27.890 → 26.895 | 47.114 → 39.732 | 4.633 → 0.671 | 8.880 → 5.388 | 64.68 → 46.89 |
| Compatibility, 24 units | 36 → 1 | 0.373 → 0.333 | 0.535 → 0.429 | 0.509 → 0.076 | — | 1.41 → 0.82 |
| Compatibility, 384 units | 3,250.5 → 272.5 | 25.478 → 24.950 | 42.447 → 42.140 | 32.184 → 4.487 | — | 85.47 → 52.57 |

Native sort time in the large Forward+ path was 0.655 → 0.637 ms. Most remaining planner time went to the surrounding visibility and density work. Large moving updates still exceed 16.67 ms. The small Forward+ post-draw interval increased in this run despite lower viewport timings. For the large overview, interpolated normals measured 16.842 → 3.903 ms GPU versus 17.035 → 4.026 ms with exact normals. Compatibility reported zero viewport GPU time and zero separately counted shadow draws, so comparisons there use CPU timings and actual pixels.

Both backends produced pixel-identical static, final moving and mirrored color captures. Forward+ depth matched exactly at 51,335 and 40,791 shared static pixels, 61,074 and 115,570 moving-view pixels, and 109,610 mirrored-view pixels. The mirrored Forward+ shadow pass submitted 36 → 2 native draws and produced the same image. [Small overview](evidence/small-static-grouped.png) · [Large per-patch overview](evidence/large-static-patches.png) · [Large grouped overview](evidence/large-static-grouped.png) · [Large moving view](evidence/large-moving-grouped.png) · [Mirrored shadow view](evidence/mirror-shadow-grouped.png)

The large static overview uploaded 589,824 bytes of coefficients in both modes. Grouping also allocated and filled 1,048,576 bytes of instance data. In the 12-pose large Forward+ path the patch reference replaced 22,976 bytes of logical coefficient values. The grouped path reused the resident coefficient textures and uploaded 491,648 bytes of dirty instance buffers. These figures are client payload sizes. Godot owns backend buffer placement and allocation. A single control edit uploaded one 2,304-byte atlas and zero instance bytes, visibly changing the local surface. An unchanged regroup repacked zero batches and uploaded zero bytes. [Before the edit](evidence/large-before-edit.png) · [After the edit](evidence/large-after-edit.png)

In the large Forward+ overview the sampled engine buffer count fell from 12.06 MB to 8.67 MB and texture memory rose from 4.84 MB to 5.43 MB. In Compatibility the sampled peak across the large static and moving runs was 10.74 → 11.72 MB for buffers and 2.66 → 3.46 MB for textures. These counters include native renderer resources and do not expose driver high-water allocations. The Forward+ run exposed a RenderingDevice and the indirect API. Compatibility exposed the API symbol without a RenderingDevice. Mobile and other physical GPUs remain unverified. [Forward+ report](evidence/forward-report.json) · [Compatibility report](evidence/compatibility-report.json)

The signed macOS debug export of the material regression used grouped Compatibility rendering in the authored scene and reproduced both material test frames pixel for pixel. The packaging and launch commands are in the material guide. [Export procedure](../terrain-materials/README.md#reproduce) · [Export report](evidence/export-report.json)
