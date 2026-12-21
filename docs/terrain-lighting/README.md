# Native terrain lighting and scene integration

`BezierTerrain3D` sends opaque geometry with analytic normals through Godot's native material, depth and shadow passes. It uses the same pass as ordinary meshes and can receive direct light, ambient light and native shadows. Nonuniform terrain scale uses Godot's model normal matrix. The runtime preview scene is shared by the standalone workbench and ordinary project example. The [captured workbench viewport](evidence/workbench.png) shows the terrain alongside a native lit prop.

## Lighting and visibility

- Use a scene-owned `DirectionalLight3D` for the sun. Rotation determines direction. Set its sky mode deliberately. The reference uses **Light Only**, with the `WorldEnvironment` providing a procedural sky and independently controlled ambient color and energy.
- Set terrain `render_layers` alongside the ordinary objects' `layers`. Set the camera mask for visible objects, `light_cull_mask` for direct-light receivers and `shadow_caster_mask` for participating casters. The reference uses layer bits 1, 2 and 4 for terrain, prop and character. Use a separate render layer for objects excluded from a dry view. Godot's GI and volumetric fog have different mask semantics. [Godot Light3D masks](https://docs.godotengine.org/en/stable/classes/class_light3d.html) · [Directional light and sky modes](https://docs.godotengine.org/en/stable/classes/class_directionallight3d.html)
- `cast_shadows` controls terrain emission into Godot's shadow passes on fixed, reference triangle and adaptive paths. Terrain still receives light and shadows when casting is disabled. Adaptive terrain casts from visible patches by default. For an adaptive landscape with sun shadows, enable `preserve_shadow_casters` to retain off-camera patches as budgeted shadow-only geometry. Godot applies each light's own culling. Retention costs additional batches and cells. `rendering_counts()` reports shadow-only patch counts.
- Tune the native sun's bias, normal bias, shadow distance and split count for the scene. The scaled reference uses a single orthogonal shadow map with distance 44, bias 0.06 and normal bias 0.65. The workbench's wider and steeper terrain uses 55, 0.14 and 1.5. The [lower-bias workbench capture](evidence/workbench-low-bias.png) shows self-shadow stripes that the higher setting reduced. Larger bias can separate shadows from contact edges.

`lighting_diagnostics(light)` reports the renderer and driver, both light masks, terrain layers and caster options, and known limitations. It identifies headless execution, sky-only sun mode, camera-only terrain casting, non-reference light types and directional PCSS requests outside Forward+. The reference verifies directional shadows and ambient lighting on Forward+ and Compatibility on the Radeon Pro 5300M. Compatibility used Godot's regular directional shadow path. Other GPU/driver combinations, Mobile, positional-light shadows, contact shadows, GI and volumetric lighting remain outside this proof. Lights, cameras and the environment are ordinary scene nodes. The [shared native geometry setup](../../addons/bezier_splatting/rendering/native_scene.gd) also accepts ordinary GeometryInstance3D subclasses for future #49/#51 work.

## Reproduce

Use the repository's pinned Node/Yarn, Godot 4.7 stable and Estragon SDK. Each test output directory must be new.

```sh
yarn typecheck
yarn terrain:check "$GODOT" /tmp/bezier-lighting lighting
yarn terrain:check "$GODOT" /tmp/bezier-lighting-compat lighting-compat
yarn terrain:check "$GODOT" /tmp/bezier-lighting-profile lighting-profile
yarn terrain:check "$GODOT" /tmp/bezier-lighting-seams seams
yarn lod:check "$GODOT" /tmp/bezier-lighting-lod
yarn native:projects check "$GODOT" "$ESTRAGON_SDK_ZIP" /tmp/bezier-lighting-hosts
yarn addon:check "$GODOT" /tmp/bezier-lighting-hosts /tmp/bezier-lighting-addon
"$GODOT" --path /tmp/bezier-lighting-hosts/modeler --audio-driver Dummy \
  --script res://workbench/smoke.gd -- --capture /tmp/bezier-workbench-lighting.png
```

The reference imports a deterministic 3×3 Bézier patch ridge. A lit box and a capsule on a `CharacterBody3D` intersect the terrain surface. An authored five-step path moves both actors and the camera after the light and environment checks. This verifies rendering of moving scene nodes. Terrain collision and gameplay locomotion are separate tasks.

The depth witness compares disjoint terrain/actor masks and the combined native opaque frame. At pixels occupied in both individual renders, the combined frame identifies which geometry is in front. Shadow witnesses hold camera and receivers fixed and isolate caster groups with the light mask. A counted shadow pixel has a summed RGB decrease greater than 30 on the 0–255 channel scale. Dry passes render an independent 400×300 viewport with a camera mirrored across Z=0 and its own terrain plan. A marker entirely below the test datum of Y=−0.5 is excluded by its camera layer. A second marker is hidden in the scene tree. A positive control reveals both markers. Water, arbitrary clipping and compositing the mirror texture into the main view are separate from this dry test.

## Captures and measurements

The [main Forward+ frame](evidence/main.png) and [depth groups](evidence/depth-groups.png) show terrain and both actors. Of the tested prop/terrain pixels, the prop won 838 and the terrain 219. At the character the counts were 600 and 36. Both directions also passed [after moving](evidence/actors-camera-moved.png). With the sun moved across the ridge, [terrain shadows](evidence/terrain-casts.png) darkened 233 prop pixels and 216 character pixels. With a different sun direction, the isolated [prop](evidence/prop-casts.png) and [character](evidence/character-casts.png) darkened 142 and 219 terrain pixels. Excluding terrain from the direct-light mask changed 22,460 terrain pixels and zero actor pixels.

The [sky and ambient change](evidence/ambient-sky-changed.png) reached the background and all three receivers. In the tighter camera view, six [off-camera terrain batches](evidence/off-camera-casters.png) contributed shadows to 62,132 receiver pixels compared with the [camera-only caster case](evidence/off-camera-casters-culled.png). The [dry mirror](evidence/dry-mirror.png) found zero excluded marker pixels. The [visibility control](evidence/dry-mirror-visibility-control.png) counted 1,064 submerged marker pixels and 945 hidden marker pixels after explicitly including them. The [Compatibility frame](evidence/compatibility-main.png) passed the same image witnesses.

Intel Core i7-9750H, macOS 26.7.3 (25G342), Radeon Pro 5300M, Godot 4.7.stable.official.5b4e0cb0f. Forward+ used Vulkan API 1.2.334. Compatibility used OpenGL API 4.1 ATI-7.1.8. Main viewport 480×320, dry viewport 400×300. Viewport timings are medians of 12 frames after ten warm-up frames at a fixed pose. VSync was disabled and post-draw cadence is recorded separately from display-delivered FPS.

| Forward+ configuration | Viewport CPU ms | Viewport GPU ms | Visible draws | Shadow draws |
| --- | ---: | ---: | ---: | ---: |
| Ambient | 0.106 | 0.652 | 11 | 0 |
| Directional, shadows disabled | 0.095 | 0.768 | 11 | 0 |
| Directional, shadows enabled | 0.154 | 1.436 | 11 | 11 |
| Dry mirror, directional shadows | 0.151 | 1.194 | 11 | 11 |

Godot's separate [native GPU profile](evidence/gpu-profile.txt) recorded the following stage ranges for warmed frames. The directional/spot stage contains only the directional sun in this scene. The ambient and direct-light cases use the native opaque stage.

| Configuration | Opaque ms | Sky draw ms | Shadow setup ms | Directional shadow draw ms |
| --- | ---: | ---: | ---: | ---: |
| Ambient | 0.305–0.310 | 0.036–0.037 | — | — |
| Directional, shadows disabled | 0.317–0.330 | 0.036–0.037 | — | — |
| Directional, shadows enabled | 0.297–0.301 | 0.032–0.033 | 0.136–0.139 | 0.163–0.291 |
| Dry mirror, directional shadows | 0.301–0.309 | 0.027 | 0.129–0.141 | 0.159–0.161 |

The adaptive main view submitted 4,224 cells and 8,448 carrier triangles. Five moving-camera updates took 0.150–0.231 ms each, including planning and patch changes. At matched density 24, the [carriers](evidence/matched-carriers.png) and [indexed triangles](evidence/matched-triangles.png) both submitted 10,368 terrain triangles. They differed by 0.00049 mean absolute RGB channel values out of 255. GPU medians were 1.459 and 1.095 ms respectively in this run. Final Forward+ engine memory counters were 8.0 MB of buffers and 112.5 MB of textures, including light and environment resources. [Forward+ report](evidence/report.json)

The Compatibility run recorded 0.353 ms viewport CPU for the shadowed scene. Its viewport API returned zero GPU time and zero separate shadow draw counts. Reported visible draws rose from 11 to 22 with shadows enabled. Controlled images verified both shadow directions. The capability report identified directional PCSS as unavailable on this renderer. [Compatibility report](evidence/compatibility-report.json)
