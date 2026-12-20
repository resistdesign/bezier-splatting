# Native rendering spike

[Issue #3](https://github.com/resistdesign/bezier-splatting/issues/3) exercises a shared Godot 3D scene from a standalone Estragon workbench. The same spatial shader evaluates one scalar bicubic Bézier patch for either 1,600 tangent-plane splats or a 40 × 40 triangle grid. Both submit 3,200 GPU triangles in a terrain pass. The red standard mesh crosses the green patch, with different parts of the mesh in front of and behind the terrain.

[Renderer decision](../DECISIONS.md#adr-0002--native-heightfield-draws-and-optional-renderingdevice-passes) · [Spike sources](../../spikes/native-rendering) · [Frozen browser evidence](../goldens/README.md)

## Toolchain and build

Use [Godot 4.7 stable](https://github.com/godotengine/godot-builds/releases/tag/4.7-stable), exact engine build `4.7.stable.official.5b4e0cb0f`, and the published [Estragon v0.1.0-beta.70](https://github.com/papercraftgames/Estragon/releases/tag/v0.1.0-beta.70) ZIP. This SDK prerelease's [release descriptor](https://github.com/papercraftgames/Estragon/releases/download/v0.1.0-beta.70/estragon-sdk.json) explicitly lists that exact official Godot build. The SDK commit is `b2fae626b809f50cb52abb8b6b8adf191bb086c7`. [Toolchain lock and SHA-256 values](../../spikes/native-rendering/toolchain.json)

The Yarn wrapper checks the SDK ZIP, exact Godot version, and the official universal editor executable checksum on macOS. It stages a clean project, imports the native GLSL compute shader, and invokes the released SDK's in-engine build service on the Gogo source. Generated GDScript and SDK files stay in the staged project. Use Node 24.16.0, Yarn 1.22.22 and `unzip` for contributor setup.

```sh
yarn install --frozen-lockfile
yarn typecheck

godot=/absolute/path/to/Godot
sdk=/absolute/path/to/estragon-0.1.0-beta.70.zip
templates=/absolute/path/to/Godot_v4.7-stable_export_templates.tpz
proof="$(mktemp -d)"

yarn native:spike build "$godot" "$sdk" "$proof/project"
yarn native:spike check "$godot" "$proof/project" "$proof/desktop"
# Optional on a system with a second Vulkan device. Confirm the index with --verbose.
yarn native:spike check "$godot" "$proof/project" "$proof/integrated" 1

"$godot" --path "$proof/project"
# Ordinary Godot scene using the same renderer, without mounting the workbench.
"$godot" --path "$proof/project" --scene res://rendering/terrain.tscn
```

The matrix requires a graphical display. It runs Forward+ and Mobile with Vulkan and Compatibility with OpenGL, each at single sample and 4× MSAA. A requested backend fallback fails the check. The indexed matrix runs the two Vulkan renderers only because Godot's Compatibility CLI has no GPU-index selection. Optional troubleshooting with a separate render thread uses the same staged project.

```sh
"$godot" --path "$proof/project" --audio-driver Dummy --render-thread separate \
  --rendering-method forward_plus --rendering-driver vulkan --quit-after 480 \
  -- --evidence="$proof/separate-thread" --expect=forward_plus --msaa=4
```

## Standalone exports

On macOS with Xcode command-line tools, the wrapper verifies the official template archive, creates a local debug export preset, and exports the workbench and its selected runtime dependencies. It verifies the resulting app bundle's local ad-hoc signature. The local macOS export explicitly defaults to Compatibility. Open the `.app` or invoke its executable directly. The export runs without Node, Yarn or the Godot editor.

```sh
yarn native:spike export-macos "$godot" "$proof/project" "$templates" "$proof/mac"
app="$proof/mac/BezierSpike.app/Contents/MacOS/Bezier Splatting Native Spike"
"$app" --audio-driver Dummy --quit-after 480 \
  -- --evidence="$proof/exported-app" --expect=gl_compatibility
```

For a local Android proof, configure the Android SDK and JDK 17 in Godot. The Android export uses the official arm64 debug template, a disposable test signing key, and package ID `games.papercraft.beziersplatspike`. It starts the capture automatically and writes evidence to app-private storage. Use one renderer per debug APK. [Official Android export prerequisites](https://docs.godotengine.org/en/4.7/tutorials/export/exporting_for_android.html)

```sh
yarn native:spike export-android "$godot" "$proof/project" "$templates" "$proof/pixel-mobile" mobile
adb install -t --no-incremental "$proof/pixel-mobile/BezierSpike.apk"
adb shell am start -W -a android.intent.action.MAIN \
  -c android.intent.category.LAUNCHER -p games.papercraft.beziersplatspike
# Once the native check terminates
adb exec-out run-as games.papercraft.beziersplatspike cat files/native-spike/report.json > "$proof/pixel-report.json"
adb exec-out run-as games.papercraft.beziersplatspike cat files/native-spike/workbench.png > "$proof/pixel-workbench.png"
adb uninstall games.papercraft.beziersplatspike
```

Repeat with a new output directory and `gl_compatibility` to check the OpenGL ES export.

## What the checks measure

- **Depth, light and shadow.** Capture both surfaces together and each in isolation. In the projected overlap of the isolated red and green surfaces, count pixels where the combined shot shows each winner. Disable mesh and splat shadow casting independently, then disable direct light. Measure the changed pixels with fixed transforms and camera.
- **Transparent surface and compute hook.** A transparent plane samples opaque color and scene depth, and reconstructs view-space depth with the correct clip convention. A diagnostic capture counts plane fragments with valid reconstructed opaque depth behind them. On supported RenderingDevice configurations, a separate `PRE_TRANSPARENT` effect samples opaque color and depth into a 512-byte GPU buffer. The test requests one asynchronous readback for each of two independent viewports. The Mobile/Vulkan MSAA diagnostic returned no usable spatial depth samples, and Godot 4.7 Mobile has no compositor MSAA depth resolve. Use a single-sample Mobile viewport for these depth-dependent effects. Compatibility uses the spatial path because it lacks RenderingDevice and CompositorEffect.
- **Static and moving comparison.** Use the same patch coefficients, light, materials, camera, framebuffer and shadow settings. Collect 12 samples after 12 warmup frames per case. The moving case increments azimuth by 0.0125 radians per sample, with a fixed target. Report per-viewport CPU/GPU timing where available, wait-to-FramePostDraw, reported visible-plus-shadow draw and primitive counts, and global renderer texture/buffer allocation. Snapshots and compute probes run outside those timing samples. GPU timing and process-to-draw wait are distinct from display presentation.
- **Viewport scope.** The workbench uses a 640 × 480 SubViewport and the test also creates a 320 × 240 independent SubViewport with another camera and world. Each is mono. This proves multiple isolated viewports. Stereo, array-layer routing beyond layer 0, XR and device-specific asymmetric projections remain follow-up work before using those modes.

The 40 × 40 triangle baseline is the same surface evaluated at grid vertices with the same fragment material. The splat path uses analytical normals and small overlapping tangent-plane quads. Closely matching views in this bounded scene leave steep seams, variable LOD, large worlds, and performance budgets for #9, #10, #11, and #35. Production water/refraction/caustics remain #17–#23.

## Recorded device results

The desktop host was an Intel Core i7-9750H MacBook Pro running macOS 26.7.3 (25G342), with a physical Radeon Pro 5300M and Intel UHD 630. Vulkan runs reported API 1.2.334 via MoltenVK. Compatibility reported OpenGL 4.1 ATI-7.1.8 on the Radeon. These are device runs at the framebuffer dimensions in the reports. The separate frozen browser captures use software renderers.

The signed local macOS export launched outside the project directory, selected Compatibility by default, and passed the GGX, occlusion, shadow and sampled spatial depth checks. An explicitly forced Forward+ macOS export stalled while waiting for a Metal drawable, even though the source-project Forward+ launch passed on the same device. Use the measured Compatibility export for this Mac spike and track the exported Vulkan startup gap under [#35](https://github.com/resistdesign/bezier-splatting/issues/35) before making it a desktop distribution default. [Standalone macOS report](evidence/macos-export/report.json) and [capture](evidence/macos-export/workbench.png) · [Local export checksums](evidence/local-export-sha256.txt)

| Radeon mode | MSAA | Terrain / mesh occlusion pixels | Valid spatial depth pixels | Pre-transparent compute |
| --- | ---: | ---: | ---: | --- |
| [Forward+](evidence/radeon/forward_plus-1x.json) | 1× | 5,660 / 8,019 | 12,566 | 56/64 primary samples hit opaque geometry |
| [Forward+](evidence/radeon/forward_plus-4x.json) | 4× | 5,733 / 8,086 | 12,552 | 56/64 with resolved depth |
| [Mobile](evidence/radeon/mobile-1x.json) | 1× | 5,660 / 8,019 | 12,566 | 56/64 primary samples hit opaque geometry |
| [Mobile](evidence/radeon/mobile-4x.json) | 4× | 5,733 / 8,085 | 0 | Unsupported MSAA depth resolve |
| [Compatibility](evidence/radeon/gl_compatibility-1x.json) | 1× | 5,660 / 8,020 | 12,566 | Unavailable |
| [Compatibility](evidence/radeon/gl_compatibility-4x.json) | 4× | 5,666 / 8,005 | 12,510 | Unavailable |

[Native workbench](evidence/radeon/workbench.png) · [Terrain only](evidence/radeon/terrain-only.png) · [Mesh only](evidence/radeon/mesh-only.png) · [Both surfaces](evidence/radeon/splats.png) · [Triangle baseline](evidence/radeon/triangles.png) · [Depth-aware transparent probe](evidence/radeon/transparent-depth.png) · [Independent viewport](evidence/radeon/second-viewport.png) · [Mobile 4× depth diagnostic](evidence/radeon/mobile-4x-depth-mask.png)

Both shadow-caster toggles and the light-energy toggle changed the native image. In the primary Forward+ run, the two viewport buffers were 640 × 480 and 320 × 240. The primary opaque probe returned reverse-Z depths in `[0, 0.81795]`. The device reports 16,384 maximum 2D texture dimension and 1,024 compute invocations per workgroup on that Vulkan backend. The probe requests just one group of 64 invocations per viewport.

| Radeon 1×, 640 × 480 | Splat static median GPU | Triangle static median GPU | Splat moving median GPU | Triangle moving median GPU | Static RGB mean error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Forward+ Vulkan | 2.22 ms | 1.60 ms | 1.53 ms | 1.54 ms | 0.0090 / 255 |
| Mobile Vulkan | 1.31 ms | 1.22 ms | 1.19 ms | 1.43 ms | 0.0083 / 255 |
| Compatibility OpenGL | Unavailable | Unavailable | Unavailable | Unavailable | 0.0062 / 255 |

In the Forward+ static run, both representations recorded six visible-plus-shadow draw calls and 6,428 submitted primitives across those passes. Reports include per-viewport CPU measurements, p90 and global renderer memory. The 12-sample timings describe this small test on this host. Triangle and splat timings overlap under some conditions, so this comparison does not establish a production performance budget.

The Intel UHD 630 was selected with `--gpu-index 1`. [Forward+ 1×](evidence/intel/forward_plus-1x.json), [Forward+ 4×](evidence/intel/forward_plus-4x.json), [Mobile 1×](evidence/intel/mobile-1x.json) and [Mobile 4×](evidence/intel/mobile-4x.json) produced geometry, shadow and depth results. All four runs also emitted MoltenVK compute-pipeline compile errors with an unresolved AIR intrinsic. These are driver failures even though the process exited and the scene assertions ran. Keep this Intel Vulkan combination out of the supported matrix pending [#35](https://github.com/resistdesign/bezier-splatting/issues/35). Compatibility could not be forced onto this integrated GPU with Godot's CLI, so the OpenGL results above apply to the Radeon. [Intel Forward+ log excerpt](evidence/intel/forward_plus-1x-driver.txt) · [Intel Mobile log excerpt](evidence/intel/mobile-1x-driver.txt)

The [separate-thread experiment](evidence/separate-thread.json) produced the viewport readings, but the experimental mode emitted texture-update and render-thread finalization errors at shutdown. Use Godot's default Safe thread model for this spike. The compositor work remains in the engine's render callback, with asynchronous readback and deferred scene-thread result publication. [Separate-thread engine diagnostics](evidence/separate-thread-driver.txt)

Both exported APKs ran on the physical Pixel 8 Pro under Android 17 (API 37). Mobile used the ARM Mali-G715 Vulkan 1.4.343 driver, verified the two compositor reads, and reported 1.47 ms median static GPU time for splats and 1.31 ms for triangles. Compatibility used OpenGL ES 3.2, verified the spatial depth and shadow paths, and reported no GPU timestamp. Both ran at one sample, used a 640 × 480 native terrain viewport, and verified the Gogo button and both directions of occlusion. The driver reports a 65,536 maximum 2D image dimension and 1,024 compute invocations per workgroup. Mobile Android may force VSync even when off is requested. [Physical device feature probe](evidence/pixel-8-pro-features.json) · [Mobile report](evidence/pixel/mobile.json) and [capture](evidence/pixel/mobile-workbench.png) · [Compatibility report](evidence/pixel/compatibility.json) and [capture](evidence/pixel/compatibility-workbench.png)
