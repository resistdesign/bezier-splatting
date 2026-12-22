# World Explorer visual and navigation regression

The shared Godot preview opens the original 24-unit basin in the modeler and ordinary example. The seeded lake (250887375) and Hills remain available. The basin and lake are exact coefficient exports from the frozen scenes. Their full SHA-256 values are in the [fixture manifest](../goldens/fixtures.json). The lake coefficients were exported by v8, and its browser frames were rendered by the pinned integrated v9, just as in the golden harness.

| Actual 480 × 320 framebuffer comparisons | Original basin | Seeded lake |
| --- | --- | --- |
| Pinned browser, native before, native after | [Static and shoreline](evidence/original-basin-comparison.jpg) | [Static and shoreline](evidence/seeded-lake-comparison.jpg) |
| Twelve matched orbit, pan, approach and wave samples | [Browser left, native right](evidence/original-basin-path.mp4) | [Browser left, native right](evidence/seeded-lake-path.mp4) |
| Lit at second wave phase | [Browser](evidence/browser/original-basin-lit-next.png) · [Native before](evidence/before/original-basin-lit-next.png) · [Native after](evidence/compatibility/original-basin-lit-next.png) | [Browser](evidence/browser/seeded-lake-lit-next.png) · [Native before](evidence/before/seeded-lake-lit-next.png) · [Native after](evidence/compatibility/seeded-lake-lit-next.png) |
| Water-hidden sun and bed inspection | [Browser](evidence/browser/original-basin-bed.png) · [Native before](evidence/before/original-basin-bed.png) · [Native after](evidence/compatibility/original-basin-bed.png) | [Browser](evidence/browser/seeded-lake-bed.png) · [Native before](evidence/before/seeded-lake-bed.png) · [Native after](evidence/compatibility/seeded-lake-bed.png) |
| Shore at second wave phase | [Browser](evidence/browser/original-basin-close-next.png) · [Native before](evidence/before/original-basin-close-next.png) · [Native after](evidence/compatibility/original-basin-close-next.png) | [Browser](evidence/browser/seeded-lake-close-next.png) · [Native before](evidence/before/seeded-lake-close-next.png) · [Native after](evidence/compatibility/seeded-lake-close-next.png) |
| Close diagnostics | [Browser geometry](evidence/browser/original-basin-geometry.png) · [Native geometry](evidence/compatibility/original-basin-geometry.png) · [Flat](evidence/compatibility/original-basin-flat.png) · [No optics](evidence/compatibility/original-basin-no-optics.png) · [Opaque depth](evidence/compatibility/original-basin-depth-wet-mask.png) | [Browser geometry](evidence/browser/seeded-lake-geometry.png) · [Native geometry](evidence/compatibility/seeded-lake-geometry.png) · [Flat](evidence/compatibility/seeded-lake-flat.png) · [No optics](evidence/compatibility/seeded-lake-no-optics.png) · [Opaque depth](evidence/compatibility/seeded-lake-depth-wet-mask.png) |

## Reproduction and diagnosis

- **Before.** The signed #86 modeler opened [Hills](evidence/before/shipped-hills.png) in orthographic projection with the desktop profile's 64 × 64 rays, a 256² map, strength 0.22 and the native palette. At those settings a few broad, repeated irradiance lobes and high-contrast surface shading dominate the composed water. A second baseline ran the unchanged #86 addon in the ordinary native scene with exact basin/lake coefficients, a 480 × 320 framebuffer, source projection, waterline, phases, sun direction, strength and map; its requested 192 rays per axis were clamped to 160 by the old limit. This already made some moving ground illumination visible. Its original terrain, sky, light kernel and water optics still accounted for substantial differences. [Shipped report](evidence/before/shipped-workbench.json) · [matched baseline report](evidence/before/native-report.json).
- **Illumination.** The v4/v5 prototypes refract incoming sunlight at the wave normal, land rays on the first terrain hit and accumulate concentration relative to an undisturbed surface. V9 rasterizes a compact radial kernel, then applies both gain and depletion to incident light on the bed. The shared native implementation now runs 192 × 192 rays over the reference domain with a 384² irradiance map, source radius and strength 0.85. Wet filtering, entry shadow, dry/reflection exclusion, Godot light attenuation and packed Compatibility map remain in the production receiver. Bed inspection simply removes the water surface. The terrain ramp, slope and procedural grain use the source parameters; the native sky and sun use the reference palette and direction. [V4](https://github.com/resistdesign/bezier-splatting/blob/68e6ceabcea98e8fbca7438bdb6af3b7e939078f/Bezier-Splat-Lab-Projected-Light.html) · [V5](https://github.com/resistdesign/bezier-splatting/blob/127f64bf4a9fbf2f3197be52262db1e0c76f59ec/Bezier-Splat-Lab-Grounded-Light.html) · [V9](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L760).
- **Shore contact.** V9 uses the signed world-X/Z derivative of the wave for optical displacement. The old native path used the view-space normal's XY components, which rotated with the camera and mixed the wave sign with the view transform. The compositor now samples from the signed world slopes and converts the Z displacement into the native upper-left screen-texture convention. The analytical wave, strict wet test, joined surface and native reverse-Z opaque-depth reconstruction still determine coverage. The glint uses the same sun as the projector. The v7 and v9 paths both reject refracted foreground geometry; the native shader tests reconstructed depth at the displaced sample. These changes leave the physical wave geometry and collision sampling intact. [V7 depth and composition](https://github.com/resistdesign/bezier-splatting/blob/28b926fd9822899d379ccbb968d5ed9ca066c05d/Bezier-Splat-Lab-Resolved-Water.html) · [V9 composition](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L354).
- **Nearby disappearance.** V9 bounds patch height by coefficients, pads tangent carriers and estimates projected error using the near side of the bound. The native planner already retains near-plane-straddling candidates, uses a clamped near-side distance and handles separate shadow/reflection views. The workbench did tie its far plane to the zoom scale, with a 100-unit minimum. A close view of the 384-unit scene could cut away otherwise visible ground at the far plane. The workbench now encloses the full installed bounds after zoom and pan; the physical near plane still clips geometry that crosses it. The close tests did not reproduce a false native patch or water rejection. A finite 24-unit outer edge remains visible when the camera can see past it. [V9 planner](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L693) · [LOD implementation and prior seam evidence](../terrain-lod/README.md).

## Matched settings and results

Basin and lake use six and twelve patches per side respectively, waterline 0.15, unit wave amplitude, 0.2 refraction, shadows and reflection with a 0.7 reflection scale. The source sun vector is (-0.65, 0.75, -0.42). Perspective vertical FOV is 0.87 radians, with azimuth 0.8, elevation 0.57, pivot (0, 0.1, 0), eye Y offset +0.9 and distances 37 and 34. Primary phases are 1.25 and 2.50 seconds. Second phases are 1.90 and 3.15. The close camera uses azimuth −0.8, elevation 0.05, distance 3.2 and pivots (4.29, 0.15, 2) and (7.04, 0.15, 2). The paths interpolate to distance 1.65 while advancing the wave. [Pinned controls and coefficients](../../experiments/goldens/scenes.json) · [actual v9 WebGL 2 and SwiftShader report](evidence/browser/report.json).

| Comparison | Basin | Lake |
| --- | ---: | ---: |
| Lit mean RGB channel error, old → new (out of 255) | 106.07 → 10.98 | 104.41 → 12.08 |
| Second-phase lit, new | 10.98 | 12.08 |
| Bed inspection, new | 11.61 | 12.57 |
| Near shore, old → new | 56.76 → 28.20 | 47.54 → 23.22 |
| Second-phase shore, new | 27.88 | 23.57 |
| Geometry diagnostic, new | 17.61 | 16.20 |
| Gain / depletion / phase changed pixels through visible water | 1107 / 2842 / 4734 | 888 / 2163 / 3746 |

The composition threshold is a summed RGB change greater than 24 per pixel. The 480 × 320 RGB gate allows means of 14 for lit, 16 for bed, 32 for close and no-optics, 24 for geometry and 35 for flat. These limits preserve the measured improvement over the archived before frames while allowing the cross-backend residuals seen in the matched captures. They run alongside independent, much tighter depth-mask checks and unchanged historical goldens. Godot's shadow/attenuation, fog, linear-light conversion, native sky, reflection clipping and additional ray visibility checks differ from the browser. The close shaded views retain visible brightness and reflection differences. The browser uses independently drawn tangent carriers; the native renderer uses joined wave and terrain cells with stable depth. A low mean RGB error alone cannot verify either shoreline or culling. [Per-frame gate results](evidence/rgb-errors.json).

At x offsets [−0.12, −0.06, 0, +0.06, +0.12] from each shore pivot, the basin's signed water-minus-ground heights are [+.006, −.014, −.031, −.048, −.064] and [+.039, +.028, +.015, −.001, −.020]. The positive region advances over the center probe. The lake's are [+.141, +.048, −.040, −.124, −.205] and [+.123, +.045, −.032, −.107, −.183]. In the first frame the reconstructed native opaque depth identifies one wet and four dry probes in the basin and two wet and three dry in the lake. Hiding optical water changes zero pixels in either opaque classifier. The raw reports include slopes, ground/wave heights, projected pixels and signed view-depth deltas. [Compatibility report](evidence/compatibility/report.json).

Culling stays enabled on the animated paths. For each scene, three close/grazing poses in perspective and orthographic are checked against the same fixed-density geometry with culling disabled. The harness uses camera layers to measure terrain and water depth coverage independently. Both masks changed by zero pixels for every tested pose. The 384-unit Compatibility comparison uses density eight in both arms to fit all 9,216 terrain patches inside the reference budget. Its separate moving path exercises regular adaptive LOD, shadow submission and water visibility with zero budget omissions. The 24-unit scenes also changed zero coverage pixels under Forward+ and Mobile. The original browser large-world framing and native path end are included. [Browser large world](evidence/browser/large-world.png) · [Native large world](evidence/compatibility/large-world-lit.png) · [close approach](evidence/compatibility/large-world-path-15.png) · [Forward+ report](evidence/forward_plus/report.json) · [Mobile report](evidence/mobile/report.json).

## Launch and inspect the signed macOS build

The local tested bundle is `/tmp/bezier87-delivery-modeler/BezierModeler.app`. Double-click it or run the following on the same Mac.

```sh
open /tmp/bezier87-delivery-modeler/BezierModeler.app
"/tmp/bezier87-delivery-modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" -- --reference basin --reference-time 1.25
"/tmp/bezier87-delivery-modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" -- --reference lake --reference-shore --reference-time 2.50
"/tmp/bezier87-delivery-game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --resolution 480x320 -- --reference lake --reference-shore --reference-time 2.50
```

Launch with no fixed time to see the caustics and shore move in **Lit**. Use **Sunlight** for the bed, then **Lit** to restore composed water. Choose **Original basin**, **Seeded lake** or **Hills** in the Scene panel. Orbit with middle/right drag or arrow keys and pan with Shift-drag. Zoom with the wheel or a pinch. **P** changes projection and **Home** frames the world. **Preview** pauses or resumes the viewport. The **Host** FPS and frame time summarize render-completion intervals over approximately 400 ms. The counter has its own retained label and reports paused when the preview is hidden. [Exported basin at 1.25 s](evidence/export/workbench.png) · [basin at 1.90 s](evidence/export/workbench-next.png) · [seeded lake](evidence/export/seeded-lake.png) · [sunlight inspection](evidence/export/sunlight.png) · [paused](evidence/export/paused.png) · [ordinary game smoke](evidence/export/game.log).

### Delivered frame measurements

The signed exports ran offline on a MacBookPro16,1 with macOS 26.7.3 and the physical AMD Radeon Pro 5300M. Compatibility uses OpenGL 4.1 ATI-7.1.8. The Forward+ and Mobile checks use Vulkan 1.2.334 on the same adapter. The browser frames come from Chromium 149.0.7827.55 via ANGLE SwiftShader. Browser completion time measures software rendering. Compatibility GPU-only viewport timing is unavailable. Other devices remain part of hardware certification. [Compatibility](evidence/compatibility/render.log) · [Forward+](evidence/forward_plus/render.log) · [Mobile](evidence/mobile/render.log).

The 1496 × 1160 workbench test warms up for eight frames and records 24 display-paced frames for each fixed or orbiting condition with the wave phase frozen. The previous export starts with Hills, and the current export starts with the basin, so these measure each shipped default under different workloads. The paired 480 × 320 images hold authored coefficients and camera fixed for visual comparison. The current export submits 74 visible draws and 304,128 primitives with approximately 94.8 MB of engine-reported video memory. The earlier export submitted 290 draws and 808,620 primitives and reported 85.1 MB. The current irradiance pass has 36,864 rays versus 4,096 in the earlier default. [Prior export and timings](evidence/before/shipped-workbench.json) · [current export and timings](evidence/export/report.json).

| Offline export | Fixed FPS / p95 ms | Orbit FPS / p95 ms |
| --- | ---: | ---: |
| Prior Hills default | 119.9 / 11.07 | 59.8 / 19.06 |
| World Explorer basin | 120.2 / 13.59 | 119.1 / 12.93 |

In the same fixed basin view the result was 119.6 FPS and 14.08 ms p95 with the timing callback disconnected. The visible readout went from 120 FPS / 8.3 ms to 30 FPS / 33.3 ms under a 30 FPS cap and reported paused with the preview hidden. The viewport instance stayed mounted through control changes, and its fixed raw framebuffer was pixel-identical to another native instance at the same pose. [Signed workbench proof](evidence/export/report.json).

## Repeat the gate

Use Node 24.16.0, Yarn 1.22.22, the pinned Godot 4.7.stable.official.5b4e0cb0f and Estragon beta.70. Use Chromium with WebGL 2 and ImageMagick for the RGB comparison. Outputs must be new directories. Run on an actual desktop GPU for native evidence.

```sh
yarn install --frozen-lockfile
yarn typecheck
yarn golden:fixtures /tmp/parity-fixtures
CHROME=/path/to/chrome-headless-shell yarn golden:browser /tmp/parity-frozen
CHROME=/path/to/chrome-headless-shell yarn visual:browser /tmp/parity-browser
CHROME=/path/to/chrome-headless-shell yarn visual:browser /tmp/parity-basin-path original-basin path
CHROME=/path/to/chrome-headless-shell yarn visual:browser /tmp/parity-lake-path seeded-lake path
yarn visual:native "$GODOT" /tmp/parity-fixtures /tmp/parity-native gl_compatibility
yarn visual:native "$GODOT" /tmp/parity-fixtures /tmp/parity-forward forward_plus
yarn visual:native "$GODOT" /tmp/parity-fixtures /tmp/parity-mobile mobile
yarn visual:compare /tmp/parity-browser /tmp/parity-native/captures
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/parity-projects
yarn native:projects export "$GODOT" /tmp/parity-projects/modeler /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/parity-package
mkdir /tmp/parity-proof
sandbox-exec -p '(version 1)(allow default)(deny network*)' "/tmp/parity-package/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --workbench-proof /tmp/parity-proof
```

The graphical `water:optics-check`, `water:reflection-check`, `water:receivers-check`, `water:light-check` and `physics:check` passed with distinct outputs and the pinned Godot binary. These tests exercise native foreground rejection, multiple views, dry and shadow response, reflection exclusion, and collision independent of visual geometry. `yarn lod:check "$GODOT" /tmp/parity-lod core` passed the bounded density and conservative planner invariants. Review the actual pinned browser and native captures when terrain, water, lighting or camera bounds change, even if the numerical gate and native embedding check pass. Keep the frozen laboratories and golden bytes unchanged. [Regression reports](evidence/regressions/).
