# Analytical displaced water geometry (#17)

The shared addon supplies `BezierWater3D` for bounded heightfield water. The example and the standalone Estragon workbench mount this native node alongside the regular terrain and props. The water spatial material is opaque and participates in Godot's reverse-Z scene depth. Transparent optics and nearest-depth composition belong to #18, reflection to #19, projected receiver lighting to #20/#21, and quality/pass coordination to #23.

## Runtime use

Create a `BezierWater3D` node with a unique `body_id`, local X/Z `extent` (a rectangle), scalar `level`, `material_id`, color and roughness. Assign the optional `terrain` reference for dry-chart rejection. Its transform defines the local source frame. Multiple disjoint footprints are supported within one world. Duplicate IDs and intersecting world X/Z bounding rectangles are rejected in favor of the earlier allocated body. Touching rectangles are allowed. The conservative rectangle test also rejects vertically stacked or some rotated disjoint bodies.

To use an imported scene record, install its terrain with the explicit portable placement ID, add the water node to the scene, and call `water.install_from_terrain(terrain, "lake")` using the actual record ID. This copies the record's full terrain-domain footprint, level, amplitude and material settings and follows the terrain placement transform. Reapply the method after changing the authored water definition or domain. Legacy conversion still produces its original flat water record with amplitude zero. The portable v1 schema and archived files are preserved.

Queries take source-local X/Z and time in seconds:

```gdscript
var jet := water.sample(Vector2(1.0, -2.0))
if jet != null:
    print(jet.height, jet.slope, jet.normal, jet.velocity, jet.time)
```

The query uses a closed rectangle, returns null outside it, and provides the derivative in local Y per second. `sample_height` returns NAN on failure. Set `animated = false` and set `wave_time` for deterministic evaluation. `flat` sets effective amplitude to zero. Effects using the shared shader include can use `bind_wave_state(material)` to obtain the spectrum, level, effective amplitude and current body time. Sample at the same explicit time for synchronized effects. All passes must use the same source frame. The CPU carries scalar time in double precision and the shader evaluates in GPU float precision; very large coordinates and very long-running clocks need additional precision work.

## Geometry and culling

The four frequencies, amplitudes, directional vectors and phases come from the immutable v6/v9 wave field. With wave vectors k, amplitudes a, frequencies omega and phase offset i × 1.73, height is level minus the sum of a × amplitude × cos(phase). Its spatial gradient and vertical velocity are the corresponding sine derivatives. The maximum absolute displacement is 0.064 × amplitude. The curvature upper bound is the sum of a × |k|² × amplitude.

Water has its own rectangular chart grid. GPU-evaluated instanced quad carriers use the joined-cell approach accepted in #11. Each vertex evaluates the exact analytical wave. Neighbor edges snap to a shared lattice at mixed densities, and the shader evaluates analytical normals at the fragment. Between vertices the surface is a piecewise linear approximation. The existing native camera planner uses the curvature bound, projection, frustum, hysteresis and bounded cell budget. A reference mode uses indexed triangles with the identical wave shader and chart sampling. Flat mode uses the same scene depth and footprint.

Dry-chart rejection requires a visible, configured terrain in the same world and source frame, using its joined surface path. The entire water chart must be inside the terrain domain, and every intersected terrain Bernstein control hull must have a lower bound strictly above the largest possible wave crest plus a small numerical margin. Partially covered or uncertain charts remain submitted. A different terrain transform disables the CPU dry proof, leaving visibility to scene depth. No collision or fluid-volume resources are generated.

Use `grid`, `minimum_density`, `maximum_density`, `pixel_error`, `adaptive`, `cell_budget`, `dry_culling`, `view_culling`, `amplitude`, `flat`, `reference_triangles` and `geometry_only` to inspect quality. The body exposes `local_bounds()` (full displaced analytical AABB) and `rendering_counts()` (charts, dry and frustum culled counts, sample counts, triangles, submissions, density extrema, budget and CPU update time). The chart limit is 4,096 and the shared planner caps cells at 1,048,576 per body. Shader resources are owned by the scene node and released with it.

The initial renderer has one native draw submission per visible water chart. Optical transparency, submerged camera composition, sediment/shore foam, volume, buoyancy, accurate water collision, multi-view reflection and large-world precision are outside this slice. Native depth resolves visible geometry from normal above-ground and below-water camera positions. Fine shoreline coverage depends on both terrain and water approximation quality.

## Reproduce verification

Use the pinned Godot `4.7.stable.official.5b4e0cb0f`, Node 24.16.0, Yarn 1.22.22 and the reviewed Estragon SDK 0.1.0-beta.70.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:check "$GODOT" /tmp/water-headless
yarn water:check "$GODOT" /tmp/water-compat render gl_compatibility
yarn native:projects stage "$GODOT" /tmp/water-example
yarn native:projects stage "$GODOT" /tmp/water-modeler /path/to/estragon-0.1.0-beta.70.zip
"$GODOT" --path /tmp/water-modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --capture /tmp/water-workbench.png
```

Use new output directories. The headless check also runs in the native CI workflow. The graphical harness produces image and JSON evidence, runs fixed-time CPU samples and verifies the same native pixels with and without dry culling.

## Acceptance evidence

Godot 4.7 stable, Intel macOS 26.7.3 (25G342), Radeon Pro 5300M, OpenGL 4.1 ATI-7.1.8 Compatibility. [Headless report](evidence/headless.json), [native report](evidence/compatibility/report.json), [engine log](evidence/compatibility/run.log).

- **PASS** Fixed samples at (0,0), t=0 and (0.3,-0.7), t=1.25 agree with the frozen wave formula. The latter has height 0.14627241, slope (0.11446653, 0.09161861) and vertical velocity 0.02723384. The finite difference verifies the velocity derivative. Closed-domain queries, flat mode and active animation clock are checked.
- **PASS** Geometry-only 768 × 300 framebuffer, 309 changed pixels versus the flat surface and 488 between two fixed times. The indexed-triangle reference has zero changed pixels versus the corresponding splat frame. Water geometry is visible from below.
- **PASS** A sloped 4 × 4 terrain with independent 8 × 8 water charts retained 48 charts after rejecting 16 entirely dry charts. There were 19,200 splats and 38,400 carrier triangles. Culling on/off yielded zero changed framebuffer pixels. Dry and wet point checks and submerged/above-water red props verified native depth ordering.
- **PASS** Raising all terrain controls to 0.20 with a mean water level of 0.15 retains all 64 charts at amplitude 1 (maximum possible crest 0.214). Flat mode then rejects all 64. Turning the camera away culls all 64 charts. Mixed adaptive densities range from 16 to 32, with 34,016 splats in the measured perspective view.
- **PASS** Two nonoverlapping bodies, overlap rejection, oversized grid rejection, imported legacy water material and placement following, edited terrain hulls and teardown. Headless report and native log contain no errors or engine leak messages.
- **PASS** Ordinary example and staged pinned Estragon/GGX workbench headless smoke mount the actual native water alongside the terrain.

| Flat | Fixed wave time 1.25 |
| --- | --- |
| ![Flat water](evidence/compatibility/flat.png) | ![Displaced water](evidence/compatibility/wave.png) |
| **Fixed wave time 2.75** | **From below** |
| ![Later wave](evidence/compatibility/later.png) | ![Below water](evidence/compatibility/below-water.png) |
| **Dry culling on** | **Dry culling off** |
| ![Culled shoreline](evidence/compatibility/shore-culled.png) | ![Unculled shoreline](evidence/compatibility/shore-unculled.png) |

### Matched representation measurement

The native Compatibility fixture uses the same four-wave spectrum, fixed t=1.25 for the static water-only case and t=2.75 for the moving terrain/prop case, 64 charts at 20 × 20 cells each, identical analytic normals and geometry-only water color, and 768 × 300 framebuffer. Each comparison warms 10 frames, measures 40 consecutive frame-post-draw intervals and reports engine process-wide video memory and draw calls. The moving camera follows the same sinusoidal horizontal path on both runs. The static indexed reference has an identical pixel mask and geometric sampling, including the carrier triangle count of 51,200.

| Representation / view | Delivered FPS | Frame interval p50 / p95 (ms) | Water CPU update p50 / p95 (ms) | Draw calls | Video bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Splats static | 120.0 | 9.71 / 14.35 | 0.044 / 0.062 | 64 | 9,687,031 |
| Indexed static | 119.2 | 12.05 / 14.44 | 0.050 / 0.096 | 64 | 8,471,851 |
| Splats moving | 119.9 | 11.89 / 13.66 | 1.254 / 1.614 | 82 | 10,475,075 |
| Indexed moving | 120.0 | 10.68 / 13.75 | 1.218 / 1.596 | 82 | 9,259,895 |

The short display-paced samples show similar delivered FPS and higher memory use for instanced carriers in this scene. The indexed moving reference also has a lower median frame interval and water CPU update. Frame-post-draw intervals include display scheduling and are not GPU execution times. GPU timer breakdown and full CPU frame timing are unavailable on this Compatibility run. These results are preliminary device measurements for the geometry slice; #35 owns broader world sizes, physical reference hardware and performance certification.

Forward+ source-project verification also passed on the same physical Radeon Pro 5300M, Vulkan 1.2.334. Reproduce with `yarn water:check "$GODOT" /tmp/water-forward render forward_plus`. The [report](evidence/forward/report.json) and [log](evidence/forward/run.log) record 309 changed flat/wave pixels, 486 changed pixels across wave times, and zero changed pixels for the reference and the shoreline culling comparison. The matched static and moving cases delivered approximately 60 FPS; frame-interval p95 was 17.9 ms static and 18.1 ms moving for the splats, with 18,518,208 and 20,101,408 video bytes respectively. The reference used less video memory and delivered similar FPS. Forward+ exported application and other GPUs remain to be certified.

Mobile source-project verification on the Radeon Pro 5300M with Vulkan 1.2.334 also passed. Reproduce with `yarn water:check "$GODOT" /tmp/water-mobile render mobile`. The [report](evidence/mobile/report.json) and [log](evidence/mobile/run.log) give the same pixel counts as Forward+, including zero difference from the triangle reference and culling-disabled shoreline. Splats delivered roughly 60 FPS in both measured views, with frame-interval p95 of 18.0 ms static and 17.7 ms moving. The indexed reference used less video memory. The Android/Pixel 8 Pro, Intel UHD reference adapters, Windows and Linux graphics runs remain untested for this water implementation.

**PASS** Graphical Estragon Gogo/GGX workbench smoke on Compatibility, using the shared preview with the layered generated landscape, moving water geometry and ordinary prop. [Workbench engine log](evidence/workbench.log).

![Native workbench preview capture](evidence/workbench.png)

**PASS** Existing terrain runtime instance/reload/teardown regression, `yarn runtime:check "$GODOT" /tmp/water-runtime-regression`. [Headless regression report](evidence/terrain-runtime-regression.json).
