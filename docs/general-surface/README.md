# General XYZ Bézier native surface proof (#40)

This foundation experiment consumes the existing runtime JSON contract and evaluator. The deterministic fixture has six curved faces enclosing a volume, 56 unique controls, 12 shared creased edges and an explicitly reversed chart. Two instances share the authored object, including a reflected, nonuniform and sheared transform. A vertical line can encounter both the upper and lower faces, so a single scalar height is insufficient.

## Reproduce

From the repository root, with the pinned Godot 4.7 executable, Node and Yarn (see [toolchain](../../spikes/native-rendering/toolchain.json)):

```sh
yarn typecheck
yarn general:check /path/to/godot /tmp/general-surface-new
yarn geometry:check /path/to/godot /tmp/general-regression-new
```

Use unused output directories and a graphical session with Forward+ Vulkan. The runner stages the shared addon, native project and generated asset, checks the exact engine version, imports shaders and produces PNG framebuffer captures and a JSON report. A nonzero exit or nonempty failures array fails the check. No SDK or network is needed for the ordinary Godot scene.

## Implementation and measurement

- Shared CPU evaluator and shader include provide tensor-product Bernstein evaluation and analytic partials. Each chart uploads 192 bytes of float32 XYZ coefficients; source JSON preserves binary64 data. The scalar comparison uses the same carrier shader with only the height channel evaluated. Each cell produces a tangent quad, clamped to the unit domain with 6% overlap. Indexed procedural triangles evaluate the same surface at grid vertices with the same normals, material, camera and lights.
- The convex hull bounds the exact surface. The second derivative Taylor remainder bounds deviation of a tangent carrier, so inflate the displaced local AABB by that remainder (plus a small numerical margin). Godot transforms the bounds and handles depth and shadow passes. The check exercises every adaptive carrier corner and transformed analytic normal against the local bound and transformed tangents.
- The adaptive experiment uses an orthographic screen scale, a conservative Frobenius bound for the instance basis, and a 0.25-pixel tangent error heuristic with a resolution clamp of 8–64. This selects per-chart uniform density. It does not implement production edge stitching, perspective screen-error bounds or temporal LOD.
- The opaque depth probe uses the same pre-transparent RenderingDevice integration demonstrated by #3, with asynchronous full float32 readback outside timing windows. Reverse-Z orthographic depth differences are converted to view-space units. The ID captures isolate charts and use a separate ordinary mesh intersection to witness visibility in both directions.
- Each measurement warms 12 frames, then measures 12 static or moving frames (camera orbit increments of 0.0125 radians). GPU and CPU times are Godot viewport measurements. Frame waits are CPU wall-clock intervals between post-draw notifications, with vsync disabled; they do not establish delivered FPS. The report counts visible and shadow draws and primitives. Both representations remain allocated to avoid changing cache state. Global GPU memory counters include both, viewport and renderer allocations.

## Production extension points

| Issue | Contract or boundary |
| --- | --- |
| #48 | Retain tagged XYZ topology v1, stable control/patch/edge IDs, material references and affine instance transforms. Explicit oriented incidence, validated regularity and continuity constraints. |
| #49 | Reuse shared shader basis, native carriers and bounds; coordinate edge subdivisions, adaptive density, cache revisions, culling and fallback. |
| #50 | Separate world ray query and independent collision proxy, with bounded refinement and nearest-root handling. |
| #51 | Parametric UV, chart orientation, material references and explicit two-sided/mirrored shading rules. |
| #52 | Stable control and patch selection; editor state separate from runtime asset. |
| #53 | Validated topology transactions for primitives, joining and extrusion. |
| #54 | Profile/revolve/sweep/loft only where representable within the regular chart subset; poles require explicit handling. |
| #55 | Refine via subdivision with stable reference remapping; crease and smooth constraint validation; measured bevel/fillet subset. |
| #56 | Control edits invalidate derivative bounds, render caches and independent proxies; atomic continuity-aware operations. |
| #57 | Material and UV references remain independent of transient sample density. |
| #58 | Export authoritative nets/topology and instances, with separately optional derived artifacts and schema validation. |
| #59 | Matched-quality physical device benchmarks, moving views, mixed terrain/object play and lifecycle checks. |
| #60 | Standalone authoring and ordinary game runtime packaging with owner-reviewed supported operations. |

The untrimmed chart subset permits overhangs and closed shells. Trimmed holes, complex topology and general self-intersection checks belong to #61. Animation/deformation beyond the authoring operations belongs to #62. See [ADR-0004](../DECISIONS.md) for C0/G1/C1, orientation, query and collision semantics.

## Recorded acceptance run

Godot 4.7.stable.official.5b4e0cb0f, Forward+ Vulkan 1.2.334 (Godot-reported API), AMD Radeon Pro 5300M, Intel i7-9750H, macOS 26.7.3 (25G342), 640 × 480 single-sample viewport. Vsync off, 1024 directional shadow map. This is a physical GPU run. Other hardware, Mobile, Compatibility and exported applications have not been tested for this spike. The [raw report](evidence/report.json) contains all measured values and an empty failures array.

![Native splat shell and ordinary geometry](evidence/splats.png)

| Case | Cells | Carrier triangles | Draws including shadows | GPU median / p90 ms | CPU median / p90 ms | Observed post-draw events/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| XYZ splats static | 19,200 | 38,400 | 25 | 2.396 / 3.184 | 0.177 / 0.202 | 189 |
| XYZ triangles static | 19,200 | 38,400 | 25 | 2.040 / 3.175 | 0.131 / 0.162 | 368 |
| XYZ splats moving | 19,200 | 38,400 | 23 | 2.271 / 2.526 | 0.172 / 0.196 | 244 |
| XYZ triangles moving | 19,200 | 38,400 | 23 | 1.528 / 1.592 | 0.109 / 0.119 | 515 |
| XYZ adaptive static | 4,590 | 9,180 | 25 | 1.626 / 1.940 | 0.117 / 0.123 | 549 |
| Scalar terrain splats static | 1,600 | 3,200 | 4 | 1.550 / 1.798 | 0.102 / 0.128 | 564 |
| Scalar terrain triangles static | 1,600 | 3,200 | 4 | 1.837 / 2.643 | 0.186 / 0.228 | 324 |

Observed post-draw rates include wall-clock time for the short measurement window. They are uncapped render event throughput; display presentation and sustained delivered FPS remain unmeasured. GPU timings and event rates vary between runs. The scalar case has a single chart and serves as a shader specialization comparison; the XYZ case has twelve chart instances and different screen coverage. Fixed triangle rendering wins the static comparison in this run. Adaptive splats use 76% fewer cells than fixed splats and have additional silhouette/depth errors. A shared indexed grid makes the triangle reference particularly competitive.

| Fidelity relative to fixed procedural triangle reference | Fixed XYZ | Adaptive XYZ | Scalar |
| --- | ---: | ---: | ---: |
| Mean RGB absolute channel error (0–255) | 0.0422 | 0.0866 | 0.0433 |
| RGB pixels with sum of channel errors > 36 | 51 | 128 | 41 |
| Shared opaque depth pixels | 62,740 | 62,737 | 36,082 |
| Silhouette mismatch pixels | 4 | 19 | 16 |
| Mean shared depth error (world/view units) | 0.000258 | 0.000597 | 0.000717 |
| Maximum shared depth error | 2.40151 | 2.49713 | 0.00614 |
| Shared pixels with depth error > 0.02 | 5 | 14 | 0 |

The large XYZ depth outliers are consistent with grazing/edge visibility switching between different faces through tiny coverage gaps. Mean depth accuracy alone would hide this problem. Production must resolve edge coverage or choose a better representation in those regions. The adaptive near/default/far resolutions were 29/21/15 for the identity charts and 25/18/13 for the transformed charts. Only the default view is rendered at adaptive density in this run. The comparison uses one camera direction for fidelity and a short orbit for moving performance.

The shell-ID visibility captures count 62,735 isolated face pixels hidden by another chart and 62,743 retained in the combined draw. Ordinary mesh overlap has 4,102 mesh-over-shell pixels and 6,088 shell-over-mesh pixels. The edge test passes with zero C0 error, 12 creases (maximum C1 difference 2), and two reversed edges. A separate planar smooth pair has raw transverse derivative mismatch 1 and scaled C1 error below 4e-16. The degenerate partial test returns an empty CPU normal; the shader drops singular carriers. The 18,360 adaptive corners fit their declared AABBs and the minimum dot between transformed analytic normal and oriented transformed tangent cross is 0.99999982. The material shader applies explicit view-facing two-sided lighting independently of carrier winding.

A separate 8 × 8-per-chart triangle proxy (768 triangles for the closed object) intersects all six faces and selects the nearest hit of a center ray; distance error against the analytical front face is zero within the float32 representation. This is a bounded example of query approximation. General ray refinement, dynamic collision shapes, inside/outside classification and certified error on arbitrary rays remain #50.

Memory accounting:

- 672 bytes for 56 XYZ float32 control triples (1,344 bytes at binary64), excluding IDs and serialization; 2,304 bytes of logical XYZ coefficient uniforms across twelve chart instances. A scalar chart needs 64 logical coefficient bytes.
- Fixed MultiMesh transform payload estimate 921,600 bytes (48 bytes × 19,200), adaptive 220,320 bytes, scalar 76,800 bytes. The transforms are identity; they are required by this public instancing path.
- The shared 40 × 40 indexed reference grid has 72,020 bytes of source position/UV/int32 index arrays; actual engine vertex/index packing may differ. The same grid is reused by all fixed charts including the scalar chart. These are payload estimates, excluding batching, alignment and engine overhead.
- Global Godot counters at the end of the run report 11,509,876 buffer bytes and 10,850,560 texture bytes. Those include renderer resources, both geometry representations and the diagnostic workload. Per-mode GPU allocation attribution is unmeasured.

Captures: [fixed triangles](evidence/triangles.png), [adaptive splats](evidence/adaptive.png), [shell IDs](evidence/shell-id.png), [shell alone](evidence/shell-only.png), [mesh alone](evidence/mesh-only.png), [combined diagnostic](evidence/intersection.png), [splat depth visualization](evidence/splat-depth.png), [triangle depth visualization](evidence/triangle-depth.png), [scalar splats](evidence/terrain-splats.png), [scalar triangles](evidence/terrain-triangles.png). Depth PNGs are tone-mapped diagnostic images; numeric comparisons use the direct float32 opaque depth data.

Verification: `yarn typecheck` PASS, `yarn general:check` PASS, `yarn geometry:check` PASS (131 vector cases and all four archived terrain fixtures, no failures). The frozen archives and existing addon/evaluator code remain byte-identical. This is a foundation proof with explicit production limits and proposed disposition in ADR-0004, pending owner review.
