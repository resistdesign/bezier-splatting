# Filtered underwater receivers

The shared Godot addon applies projected sunlight to opaque terrain and opt-in mesh materials before the water surface is composed. The sun's native shadow attenuation still controls its direct contribution. Ambient illumination, other lights, depth and scene fog continue through Godot. Hiding the water for inspection keeps the same receiver shading and wave time.

## Using the receiver

```gdscript
var projector := BezierProjectedLight3D.new()
projector.water = water
projector.sun = sun
projector.filter_receivers = true

var wet := BezierWetReceiverMaterial.from_standard(prop.get_active_material(0) as StandardMaterial3D)
if wet != null:
    prop.set_surface_override_material(0, wet)
    projector.mesh_receivers.append(wet)

add_child(projector)
```

The linked water and terrain share their source transform. Each terrain and each adapter material instance bind to one projector. Register up to 128 adapter materials per projector. A shared material can cover multiple surfaces served by the same projector. The adapter copies base color, the UV1 albedo texture and transform, roughness, metallic and specular from an opaque, per-pixel, back-face-culled StandardMaterial3D. It is intended for basic opaque meshes. Material features such as emission, normal maps, triplanar mapping, texture-channel maps, cutouts and transparency are outside this adapter's coverage. Use the original material for unsupported surfaces. Planar reflection proxies automatically use the adapter's original material.

The three receiver switches are `receiver_tint`, `concentration` and `depletion`. `water.tint_enabled` separately toggles absorption along the resolved camera-to-bed path. The example and staged workbench enable direct filtering in the normal view. Pass `-- --inspect-light` to hide visible water. Existing `inspect_ground` callers can still opt into the additive map diagnostic with `filter_receivers = false`.

## Optical and shadow model

- The receiver tests its world-space position against the analytical water surface and footprint. A 5 cm wetness ramp limits discontinuities at the waterline. Direct sunlight uses exponential RGB attenuation at the receiver's vertical water depth in world units. The default absorption coefficients are 0.40, 0.15 and 0.09 per world unit in red, green and blue, respectively.
- The [terrain irradiance map](../projected-light/README.md) encodes projected flux relative to flat water. Concentration uses flux above unity. Depletion uses the deficit below unity as a wave-shadow approximation. Both use the existing projector strength and taper at the map's outer margin. The selected sun's native attenuation, including shadowing from terrain and ordinary shadow casters, multiplies the filtered direct light.
- The water compositor samples the fogged opaque scene and applies its own view-path RGB absorption only for a submerged receiver viewed from above. A below-interface view can transmit the background with a Fresnel contribution. Eye-side volumetric fog and off-screen refraction remain outside this slice. The dry reflection uses original materials and its own scene lighting.
- Select a single participating directional light with the sun's direction. The shader identifies it by direction because the native light callback has no node ID. Filtering applies only to directional lights at the selected direction. The opt-in per-pixel shader evaluates a Burley diffuse and GGX specular approximation. Vertex-lighting overrides bypass direct filtering. `projection_stats()` reports the fallback.
- Moving opaque meshes sample the field at their current world positions and use their own depth for sunlight tint. A dry moving object can occlude the sun through ordinary Godot shadows. The projected field still traces against the scalar terrain. Props neither intercept those trace rays nor cast refracted entry shadows into the field. Arbitrary curved receivers, spectral scattering, character-specific material sets, complex deformation, and exact underwater optics remain outside the verified support. The adapter and the terrain heightfield trace are separate from authoring UI.

## Reproduction

Use pinned Godot 4.7 stable, Node 24.16.0, Yarn 1.22.22 and Estragon SDK 0.1.0-beta.70. Use a new output directory for each command.

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn water:receivers-check "$GODOT" /tmp/receivers-headless
yarn water:receivers-check "$GODOT" /tmp/receivers-compat render gl_compatibility
yarn water:receivers-check "$GODOT" /tmp/receivers-forward render forward_plus
yarn water:receivers-check "$GODOT" /tmp/receivers-mobile render mobile
yarn water:light-check "$GODOT" /tmp/receivers-light-regression
yarn water:reflection-check "$GODOT" /tmp/receivers-reflection-regression
yarn water:optics-check "$GODOT" /tmp/receivers-optics-regression render gl_compatibility
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/receivers-projects
"$GODOT" --headless --path /tmp/receivers-projects/example --quit-after 120 -- --smoke --inspect-light
"$GODOT" --path /tmp/receivers-projects/modeler --audio-driver Dummy --script res://workbench/smoke.gd -- --inspect-light --capture /tmp/receivers-workbench.png
yarn native:projects export "$GODOT" /tmp/receivers-compat/project /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/receivers-package
mkdir /tmp/receivers-export-run
"/tmp/receivers-package/BezierTerrain.app/Contents/MacOS/Bezier Filtered Receivers" --audio-driver Dummy -- /tmp/receivers-export-run packaged
```

## Native acceptance

Godot 4.7 stable passed the 600 × 450 framebuffer fixture on an AMD Radeon Pro 5300M, Intel macOS 26.7.3. Compatibility used OpenGL 4.1 ATI-7.1.8. Forward+ and Mobile used Vulkan 1.2.334. The frozen fixture includes a steep shore, an opaque moving receiver, a dry moving caster, terrain self-shadow, a cached dry mirror, and scene fog. The test-only readback probe samples the opaque pass after Godot completes it.

| Framebuffer witness | Compatibility | Forward+ | Mobile |
| --- | ---: | ---: | ---: |
| Opaque pixels changed by water visibility | 0 | 0 | 0 |
| Darkened by sunlight tint | 78,412 | 77,729 | 77,785 |
| Brightened by concentration | 26,767 | 25,999 | 26,019 |
| Darkened by depletion | 34,580 | 33,041 | 33,110 |
| Concentration suppressed by moving native shadow | 271 | 261 | 260 |
| Submerged samples darkened by native terrain shadow | 666 | 325 | 326 |
| Pixels changed in dry mirror by receiver toggles | 0 | 0 | 0 |
| Pixels changed by receiver toggles after lowering water below the bed | 0 | 0 | 0 |

Counts use the report's numerical per-pixel thresholds. Toggling view-path absorption with sunlight tint disabled changes the composed image. At clear depth viewed from below, that same toggle leaves the background unchanged. The test also raises the submerged prop above water and verifies the dry reflection proxy uses its original material. The low-sun Compatibility ridge capture shows stippling from native self-shadows on the terrain splat carriers. Shadow bias and the terrain representation affect this artifact.

| Ground inspection at wave time 1.25 | Composed water at the same time |
| --- | --- |
| ![Native inspection of the filtered opaque receiver](evidence/compatibility/bed-combined.png) | ![Native composed water over the same receiver](evidence/compatibility/water-composed.png) |
| **Fixed dry caster shadow** | **Bed revealed after moving the caster** |
| ![Native shadow over the submerged bed](evidence/compatibility/bed-shadow-baseline.png) | ![Moved dry caster reveals the bed](evidence/compatibility/bed-shadow-moved-baseline.png) |

See the [Compatibility](evidence/compatibility/report.json), [Forward+](evidence/forward/report.json) and [Mobile](evidence/mobile/report.json) reports for individual comparisons and timing. Captures of [tint](evidence/compatibility/bed-tint.png), [gain](evidence/compatibility/bed-concentration.png), [depletion](evidence/compatibility/bed-depletion.png), the [ridge shadow](evidence/compatibility/terrain-ridge-shadow.png) and [lowered water](evidence/compatibility/bed-lowered-water.png) are from the Compatibility run.

## Cost on the reference GPU

Each stage ran 12 warmup and 32 timed frames with the same camera, terrain, caster, water geometry and lighting. Reflection was disabled for timing. Stock uses native opaque material lighting with the projector disabled. Cached holds the filtered wave phase fixed. Live advances 32 wave phases and redraws the independent irradiance target. The pre-water opaque pass and surface composition are included in scene-viewport timings. The projector target is measured separately. Frame delivery is paced by the display.

| Backend / stage | Scene CPU p50 / p95 (ms) | Scene GPU p50 / p95 (ms) | Delivered FPS | Frame p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Compatibility / stock | 0.55 / 0.80 | unavailable | 120.0 | 14.32 |
| Compatibility / cached | 0.46 / 0.69 | unavailable | 120.0 | 14.33 |
| Compatibility / live | 0.56 / 0.71 | unavailable | 120.0 | 13.63 |
| Forward+ / stock | 0.24 / 0.32 | 3.95 / 6.46 | 59.8 | 18.32 |
| Forward+ / cached | 0.32 / 0.38 | 4.13 / 5.45 | 60.0 | 17.52 |
| Forward+ / live | 0.34 / 0.42 | 2.90 / 5.55 | 60.1 | 17.15 |
| Mobile / stock | 0.22 / 0.28 | 3.42 / 5.41 | 59.8 | 18.08 |
| Mobile / cached | 0.27 / 0.34 | 3.52 / 5.18 | 60.0 | 17.50 |
| Mobile / live | 0.30 / 0.40 | 2.20 / 3.94 | 60.1 | 17.39 |

Caching added 0.18 ms to the Forward+ scene GPU median and 0.11 ms to Mobile in this run. The live scene timings vary with phase and the projector's separate viewport work. The final live target sample was 1.10 ms GPU on Forward+ and 1.54 ms on Mobile. Compatibility reports no viewport GPU timing. Scene visible draws were 65, 64 and 48 respectively with 197,016 visible primitives in each stage. The projector used 4,096 rays, 8,192 submitted carrier triangles and one target draw. Its 256 × 256 target holds 256 KiB on Compatibility and 512 KiB on the Vulkan backends. Reported process-wide video memory was 24.3, 71.3 and 66.6 MB respectively, including caches from prior stages. These measurements cover a stationary view on the Radeon only. Android devices, other desktop GPUs and moving-camera performance are unverified for this feature.

## Application and export checks

The pinned Estragon workbench rendered the same addon preview in [composed](evidence/workbench-composed.png) and [inspection](evidence/workbench-inspection.png) views. The ordinary example passed both smoke modes. The signed, standalone Compatibility macOS fixture passed the native pixel checks without Estragon. The [export report](evidence/export/report.json) and [export framebuffer](evidence/export/water-composed.png) identify that run. The [headless fixture](evidence/headless.json), [projected light](evidence/projected-light-regression.json), [planar reflection](evidence/reflection-regression.json) and [resolved optics](evidence/optics-regression.json) regressions passed.
