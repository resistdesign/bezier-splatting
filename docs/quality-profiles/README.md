# Runtime quality profiles and pass lifecycle (#23)

`BezierQualityProfile` is a native runtime Resource. The standalone Estragon preview and the ordinary game use the same addon, materials, and profile API. Profile settings are preferences for transient rendering. Applying a profile leaves the installed terrain snapshot, revision, control heights, physical queries, collision spacing, water body definition and wave phase intact.

```gdscript
var profile := BezierQualityProfile.preset(BezierQualityProfile.recommended_tier())
profile.water_error = 1.5
profile.reflection_scale = 0.35
profile.rays = 48
var result := profile.apply(terrain, water, projector)
if result == OK:
    print(BezierQualityProfile.diagnostics(terrain, water, projector))
```

Apply on the scene thread with linked terrain, water, directional sunlight and projector nodes. The profile validates its complete range before changing any node. A failed application leaves all prior settings intact. Save preferences separately from authored geometry if a host wants persistence. The workbench exposes `apply_quality_profile` on the common preview scene, and its existing hide/show action retires the optional water targets and stops updating the viewport until shown again.

## Presets and capabilities

Select the initial tier once at startup. An explicit profile override is available for every supported renderer. No time-based automatic quality adaptation is active, so quality changes are deterministic and do not oscillate with frame time.

| Setting | Desktop | Integrated | Mobile |
| --- | ---: | ---: | ---: |
| Terrain density min / max | 4 / 32 | 2 / 16 | 2 / 16 |
| Terrain projected pixel target | 0.35 | 0.8 | 1.0 |
| Water density min / max | 8 / 40 | 4 / 24 | 4 / 16 |
| Water projected pixel target | 1.25 | 1.75 | 2.0 |
| Optical mode | Resolved | Resolved | Direct |
| Planar reflection scale | 0.5 | 0.25 | Disabled |
| Light rays per axis | 64 | 32 | 24 |
| Irradiance target side | 256 | 128 | 128 |
| Receiver height grid side | 129 | 65 | 65 |
| Light region radius | 12 | 12 | 8 |

All three retain native shadows, terrain entry-shadow tracing, and independent sunlight tint, concentration, depletion and view-path tint by default. Reflection cache reuse is enabled. Camera-motion refresh intervals are one, two and three process frames respectively. The resource exposes those switches, attenuation coefficients, reflection resolution scale and refresh interval. Refraction strength, reflection distance, body extent, water animation, and geometry/physics settings remain available on the existing node APIs. Any tier can disable the optional effects or select opaque water.

The initial device classification selects Mobile for the Mobile backend or mobile OS, Integrated for Intel and recognized software adapter names, and Desktop otherwise. The table gives measured starting configurations on the reference Radeon, with conservative reductions for integrated and mobile deployment. Final per-device budgets require #35. The prior Intel UHD 630 Vulkan pipeline failures on macOS require selecting Compatibility at launch if available. The runtime reports that known driver status. Renderer selection remains an engine startup choice. The Compatibility low-end path uses packed irradiance, and Mobile with MSAA falls back to opaque water because resolved opaque depth is unavailable. A global vertex-shading override disables per-pixel filtered light and exposes a fallback status. The resolution and profile diagnostics report requested versus effective optics separately from user-disabled features. Physical Android, Intel Compatibility, Windows and Linux graphical qualification remain open for this feature.

## Pass ownership

- Terrain uses its independent adaptive planner and native shadow controls. Water has independent min/max density and projected error. A conservative terrain control-hull proof excludes entirely dry charts. Hiding water submits no water draws. Wave time and analytical water queries continue independently of visibility.
- Reflection owns a bounded native SubViewport. The cache refreshes immediately when the camera projection, plane, size, scene, light or participating resources change. Camera-pose changes and forced refreshes of unchanged inputs follow the configured cadence. During a cadence hold the texture and its original projection matrix stay paired. The temporal approximation can reveal edge or parallax changes during fast motion. Disabled, opaque, hidden, entirely dry and out-of-range surfaces release the mirror target and clear the texture binding.
- The projected-light controller releases its irradiance viewport and height texture when disabled or suspended. Profile-managed hidden water suspends projected light unless explicit ground inspection is active. Entirely dry colocated terrain suppresses projection when there are no registered mesh adapters. With only sunlight tint selected, receiver shaders use analytical depth and need no irradiance viewport. A caller that explicitly consumes the diagnostic map may retain the legacy projection policy through the node API.
- Both target owners expose `invalidate_render_targets()` and rebuild after an application-resume notification on the next process frame. Resize and terrain replacement invalidate the relevant cache state. Godot owns the actual graphics device and scene resources. This proves addon-managed target regeneration after a recoverable reset, including simulated resume, and repeated viewport destruction. A fatal renderer/device failure that prevents Godot from resuming requires restarting the application. Physical context-loss injection and mobile suspend/resume hardware remain untested. [Godot application notifications](https://docs.godotengine.org/en/4.7/classes/class_node.html#class-node-constant-notification-application-resumed).
- The runtime reports planned geometry submissions, actual output texture dimensions, the scaled 3D planning dimensions, reflection and irradiance target sizes, refresh counts, CPU and GPU viewport timings where available. Cached viewport statistics may describe the last draw, so the scheduled flag and refresh counters distinguish actual redraw requests. Godot exposes whole scene viewport measurements for the integrated terrain/water/shadow draw calls, with individual draw counts for water depth and optical submissions. Separate GPU timers for each spatial material pass are unavailable in this path. [Godot RenderingServer](https://docs.godotengine.org/en/4.7/classes/class_renderingserver.html).

## Reproduction

Use the pinned Godot 4.7 stable binary, Estragon SDK 0.1.0-beta.70, Node 24.16.0 and Yarn 1.22.22. Every runner output directory must be new.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:quality-check "$GODOT" /tmp/quality-headless
yarn water:quality-check "$GODOT" /tmp/quality-gl render gl_compatibility
yarn water:quality-check "$GODOT" /tmp/quality-forward render forward_plus
yarn water:quality-check "$GODOT" /tmp/quality-mobile render mobile
yarn water:receivers-check "$GODOT" /tmp/quality-receivers-regression
yarn water:reflection-check "$GODOT" /tmp/quality-reflection-regression
yarn water:light-check "$GODOT" /tmp/quality-light-regression
yarn water:optics-check "$GODOT" /tmp/quality-optics-regression
yarn water:check "$GODOT" /tmp/quality-water-regression
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/quality-projects
"$GODOT" --headless --path /tmp/quality-projects/example --quit-after 120 -- --smoke --inspect-light
"$GODOT" --path /tmp/quality-projects/modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --capture /tmp/quality-workbench.png
yarn native:projects export "$GODOT" /tmp/quality-gl/project /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/quality-package
mkdir /tmp/quality-export-run
"/tmp/quality-package/BezierTerrain.app/Contents/MacOS/Bezier Quality Profiles" --audio-driver Dummy -- /tmp/quality-export-run packaged
```

## Acceptance and reference measurements

All three native renderer fixtures passed on Godot 4.7 stable, Intel macOS 26.7.3, Radeon Pro 5300M. Compatibility used OpenGL 4.1 ATI-7.1.8 and Forward+/Mobile used Vulkan 1.2.334. The headless fixture also passed. See the complete [Compatibility](evidence/compatibility/report.json), [Forward+](evidence/forward/report.json), [Mobile](evidence/mobile/report.json) and [headless](evidence/headless.json) reports.

Three complete viewport lifecycles per fixture exercise resize (including immediate mirror resize during a cadence hold), hidden/visible toggles, explicit inspection, an entirely dry body, tint-only shading without an irradiance texture, disabled effects, invalid profile rejection, forced refresh cadence, camera cadence, synthetic application resume, explicit target invalidation, terrain clear/reinstall and viewport disposal. Weak references witness release of the owned targets. The same installed asset and analytic result survived profile switches. The Mobile fixture additionally verifies the opaque fallback with 4× MSAA.

Each profile stage used a 600 × 450 native viewport, 16 scalar patches over a 12-unit world, a steep shore and 36 water charts. Each stage warmed 12 frames and sampled 32 frames. Fixed holds the wave and camera constant. Fixed live advances the same 32 wave phases as moving, which also orbits horizontally. The reflection target is 300 × 225 for desktop and 150 × 113 for integrated. The profile captures show visibly reduced focusing detail when the ray and map resolutions decrease.

| Desktop | Integrated | Mobile |
| --- | --- | --- |
| ![Desktop profile](evidence/compatibility/desktop.png) | ![Integrated profile](evidence/compatibility/integrated.png) | ![Mobile profile](evidence/compatibility/mobile.png) |

For this view, desktop submitted 2,496 terrain cells and 30,720 water cells, integrated 1,216 and 17,280, and mobile 1,216 and 7,680. The integrated preset keeps the resolved pair of water submissions. Mobile uses the direct single optical draw per chart. Actual visible draw counts depend on backend shadow and batch implementation. Process-wide video memory and carrier counts are in the reports.

| Backend / profile | Fixed GPU p50 (ms) | Fixed live GPU p50 (ms) | Moving GPU p50 / p95 (ms) | Moving FPS | Moving frame p95 (ms) | Mirror refreshes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Compatibility / desktop | unavailable | unavailable | unavailable | 120.0 | 12.72 | 31 |
| Compatibility / integrated | unavailable | unavailable | unavailable | 119.7 | 13.05 | 16 |
| Compatibility / mobile | unavailable | unavailable | unavailable | 120.0 | 12.95 | 0 |
| Forward+ / desktop | 3.41 | 2.77 | 2.60 / 4.08 | 60.1 | 17.11 | 31 |
| Forward+ / integrated | 3.55 | 2.37 | 2.27 / 3.70 | 60.1 | 17.44 | 16 |
| Forward+ / mobile | 2.73 | 2.87 | 2.17 / 3.71 | 60.1 | 17.44 | 0 |
| Mobile / desktop | 3.68 | 1.93 | 1.89 / 3.19 | 60.0 | 16.89 | 31 |
| Mobile / integrated | 3.34 | 1.61 | 1.62 / 3.35 | 60.0 | 16.95 | 16 |
| Mobile / mobile | 3.04 | 1.37 | 1.31 / 8.12 | 60.0 | 17.34 | 0 |

Delivered FPS is display-paced whole-frame performance. Standalone scene viewport GPU medians are not the complete frame budget. The independent mirror and irradiance targets report their own timings. On Forward+ moving, median mirror GPU was 3.17 ms desktop and 3.20 ms integrated, with half as many integrated refreshes. Median light GPU was 0.39, 0.33 and 0.78 ms across the tiers. The same targets on Mobile measured 0.74 and 0.76 ms for mirror refreshes and 0.26, 0.13 and 0.13 ms for light. Cached stationary stages schedule no repeat mirror or light draws. Compatibility exposes no GPU timer. Median scene CPU, frame intervals, cache-state counters, memory and other pass measurements are included in the JSON. The smaller mobile workload reduces typical scene cost with substantial GPU tail variability on Mobile. These measurements justify cost-reducing presets and leave actual device-specific certification to #35.

The matched geometry comparison fixed both terrain and water at density 16 with the same camera, water phase, material, projected light, shadows and reflection disabled. Both draws rasterized 38,912 visible primitives and had identical captured RGB/silhouette on all three backends. There is no separate depth error readback in this comparison. On Forward+, scene GPU median was 3.09 ms splats vs 2.94 ms indexed triangles. On Mobile it was 8.01 vs 3.16 ms, with variable tails. Triangles won both GPU median comparisons. Compatibility stayed near 120 FPS with either representation and no GPU timestamp. These are bounded joined-cell measurements, with matching geometry/shading at this particular viewpoint. [Splat capture](evidence/compatibility/comparison-splats.png) · [Triangle capture](evidence/compatibility/comparison-triangles.png).

## Workbench, export and offline operation

The ordinary example passed both headless smoke modes. The pinned graphical Estragon workbench passed composed and inspection modes, hide/show target disposal and restoration, and an explicit switch to the integrated profile through the shared runtime API. Both workbench runs and the independently signed macOS Compatibility game fixture ran under a local network-denied sandbox using `sandbox-exec -p '(version 1)(allow default)(deny network*)'` ahead of the Godot or exported executable command. The export passed all native quality checks without the Estragon addon or contributor tools.

[Workbench composed](evidence/workbench-composed.png) · [Workbench inspection](evidence/workbench-inspection.png) · [Packaged fixture report](evidence/export/report.json) · [Packaged framebuffer](evidence/export/desktop.png).

The [filtered receiver](evidence/receivers-regression.json) and [reflection](evidence/reflection-regression.json) graphical Compatibility regressions passed, as did the [water geometry](evidence/water-regression.json), [projected light](evidence/light-regression.json) and [optics](evidence/optics-regression.json) headless regressions.

### Integrated GPU driver check

The physical Intel UHD 630 was selected using the staged Forward+ project and the pinned binary:

```sh
mkdir /tmp/quality-intel
"$GODOT" --path /tmp/quality-forward/project --audio-driver Dummy --rendering-method forward_plus --rendering-driver vulkan --gpu-index 1 -- /tmp/quality-intel
```

**BLOCKED** — MoltenVK reported an unresolved AIR intrinsic during compute pipeline creation and the engine aborted with exit 134 before completing the fixture. The [driver log](evidence/intel/forward-plus-driver.log) corroborates the existing #3 result. Godot's Compatibility driver has no GPU-index selection on this host, so the fallback is a recommended startup choice requiring independent Intel Compatibility verification. No Intel performance result is claimed. The integrated preset was measured on the Radeon. ADB listed no attached Android device during this task.
