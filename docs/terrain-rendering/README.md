# Native fixed-density terrain splats (#9)

The imported `BezierTerrain3D` now submits the authored scalar patch grid through the same native renderer used by the example and modelling host. The resource remains the authoritative binary64 coefficients. GPU material uniforms hold one float32 matrix per patch. A shared quad and one MultiMesh batch per patch generate sample centers using the instance index. Godot supplies camera, transforms, opaque depth and light integration.

Changes to terrain rendering, camera bounds or materials require the matched pinned browser and native scene captures and coverage checks. [World Explorer regression guide](../visual-parity/README.md).

## Using the renderer

Assign an imported terrain resource to a normal terrain node as described in the [addon guide](../addon/README.md). The node exposes density (1–64), exact normals, cell boundaries and a procedural triangle reference toggle. Source placement and meters-per-unit are applied on the batch root; ordinary scene transforms remain on the node. The source material contributes base color, roughness and metallic. A StandardMaterial3D override contributes those same scalar values. Full texture/material layering and general shader overrides belong to later material work.

The fixed renderer refuses a world exceeding 1,048,576 cells before building geometry. Reduce density for a large world. Changing asset, placement, reference mode or density rebuilds the owned draw batches; diagnostic toggles update shader uniforms. Removing the node stops its draws and freeing it releases the owned batches. The standalone workbench and game preview use the same batch builder. Editor authoring interaction and large-world adaptive allocation are later work.

The shader uses the shared Bernstein basis and a scalar surface helper. Each tangent carrier has half-width 0.8 cell spacings, clamped to the patch domain. Border vertices evaluate the true surface as in v9; the interior follows the tangent plane. Analytical partials generate normals; the exact mode evaluates at interpolated chart UV in the fragment, and the fast mode interpolates the analytical corner normals. Godot's model normal matrix converts to view space. Bounds include the control hull plus a second-derivative Taylor margin. The triangle reference uses a single shared indexed UV grid with GPU displacement, with no baked terrain mesh.

The geometry contracts continue to expose vector-valued charts for #49. The fixed batch submission, shader basis, UV domain, native material and camera/depth interfaces can be reused with XYZ-specific coefficient upload and tangents. General geometry does not use a terrain height lookup.

Exact border vertices do not guarantee every sub-edge is watertight at grazing incidence or differing LOD. Seam coverage and adaptive density are #10/#11. Production shadows, lighting and materials are #12/#13. Draw batching optimization is #15.

## Reproduce

With the pinned Godot binary and a graphical session on a Vulkan device, run from a full checkout.

```sh
yarn typecheck
CHROME="/path/to/chrome" yarn terrain:check /path/to/godot /tmp/terrain-proof
yarn geometry:check /path/to/godot /tmp/terrain-geometry gpu
```

The runner stages the same runtime addon, reconstructs the frozen original-basin source and renders it through the actual imported node. It captures matching native splats and triangles at density 32, exact and interpolated normals, cell boundaries, foreground coverage and ordinary mesh interaction. The vector probe dispatches a small compute test using the same scalar shader functions and compares positions, analytic normals and tangent/border results against the CPU evaluator. The separate geometry verifier checks the archived terrain probes, scalar/vector derivative vectors and GPU basis. The direct opaque depth probe runs outside timing windows.

Set CHROME to enable the pinned v9 browser capture. The reference uses the same coefficients, camera, 480 × 320 framebuffer, density 32 and radius 0.8 with adaptive selection, water, reflections and shadows disabled. Browser rendering uses SwiftShader and the historical texture, material, fog and sky. Native rendering uses Godot's own lighting and flat material; the RGB comparison includes these intentional appearance differences. The approximate v9 silhouette is extracted by comparing each pixel with the sky at the left edge of its row; native coverage uses an explicit white diagnostic render. Browser software timing is not a physical GPU measurement.

Timing captures 12 measured frames after 12 warmup frames, static and with a small camera orbit, no shadows. CPU/GPU viewport timings are Godot measures. Uncapped post-draw event rates do not establish display FPS. Global buffer and texture counters include the viewport and renderer. The reference and carrier meshes are transient. Windows, Linux, Android and the other desktop GPU have not been certified for this renderer.

## Recorded acceptance

Godot 4.7.stable.official.5b4e0cb0f, Forward+ Vulkan 1.2.334, AMD Radeon Pro 5300M, Intel i7-9750H, macOS 26.7.3. The [native report](evidence/report.json), [v9 report](evidence/v9-report.json), [comparison](evidence/v9-comparison.json) and [geometry GPU report](evidence/geometry-gpu.json) record the actual run.

![Native Godot (left) and dry v9 browser reference (right)](evidence/native-v9.png)

The original basin is 6 × 6 patches with 576 scalar coefficients. Both paths use 32 × 32 samples per patch. The native fixed splats submit 36,864 carriers and 73,728 carrier triangles. The reference submits 73,728 procedural triangles. Both use 36 visible draw submissions at 480 × 320.

| Native case | GPU median / p90 ms | CPU median / p90 ms | Post-draw events/s |
| --- | ---: | ---: | ---: |
| Splats static | 2.238 / 3.484 | 0.176 / 0.244 | 119 |
| Triangles static | 1.348 / 1.505 | 0.127 / 0.193 | 513 |
| Splats moving | 1.986 / 2.341 | 0.142 / 0.160 | 298 |
| Triangles moving | 1.347 / 1.368 | 0.107 / 0.125 | 538 |

Fixed triangles are faster in this run. Global memory counters report 9,201,296 buffer bytes and 4,836,608 texture bytes. The fixed MultiMesh identity transform payload estimate is 1,769,472 bytes (48 × 36,864). Logical coefficient uniforms total 2,304 bytes. The reference uses one shared 33²-vertex grid with position, UV and source int32 indices (46,356 bytes of input arrays). Actual GPU packing and renderer allocations vary.

The native splat/triangle mean RGB channel error is 0.00414 on the 0–255 scale. Native opaque depth readback has 34,368 shared pixels and five silhouette mismatches. Mean view-depth error is 0.00127 units, maximum 1.451 units, and 56 shared pixels exceed 0.02 units. The large outliers are consistent with differing visible tangent planes near grazing angles. The v9 dry comparison has 282 approximate silhouette disagreement pixels, 34,373 overlap pixels, and mean RGB channel error 24.15 across the framebuffer (9.41 over the native terrain). Color differences include the v9-specific sky, texture and shading.

The coordinate/normal/carrier compute proof passes at 180 chart locations, including patch borders, with maximum absolute component error 6.17e-7. The existing geometry GPU suite passes 131 vector cases and the archived terrain probes. The exact/interpolated normal captures differ by 0.00585 mean RGB channel units. The crossing mesh test finds 797 mesh-over-terrain and 31 terrain-over-mesh pixels. The separate above/below cubes capture shows the above-surface cube while the lower cube is hidden by terrain.

[Native triangles](evidence/native-triangles.png) · [Cell diagnostics](evidence/cells.png) · [Exact normals](evidence/exact-normal.png) · [Interpolated normals](evidence/interpolated-normal.png) · [Lit mesh crossing](evidence/native-crossing-lit.png) · [Above/below cubes](evidence/above-below-cubes.png) · [Terrain-only depth witness](evidence/ground-only.png) · [Mesh-only witness](evidence/cube-only.png) · [Combined witness](evidence/crossing.png)

Additional local checks passed the Compatibility/OpenGL example startup on the Radeon, the native host checks, and the addon import/reimport and runtime node regression. [Compatibility startup](evidence/compatibility-smoke.txt) · [Addon regression](evidence/addon-regression.json). The full visual, depth and GPU vector measurements above use Forward+.
