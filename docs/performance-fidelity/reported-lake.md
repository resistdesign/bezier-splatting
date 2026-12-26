# Reported lake lattice and frame pacing

[#100](https://github.com/resistdesign/bezier-splatting/issues/100) investigates Lake seed 791498076, world side 192, 96 × 96 patches, relief and feature scale 1, detail 0.4 and water level 0.15. The workbench generator reports −2.04…5.65 and C1 PASS. The original screenshot's camera and phase were unavailable, so the matched fixture uses azimuth 0.8, elevation 0.65, dolly distance 112, pivot (0, 0.15, 0) and phase 1.25 s. The interactive workbench proof also records its actual frame-world transform before navigating with the existing controller.

## Visual isolation

At 2720 × 1796, frozen v9 in Chrome ANGLE Metal and official Godot 4.7 Forward+ Vulkan on the Radeon Pro 5300M show a fine repeating pattern over the same submerged terrain. Both also show a separate fine pattern in the unfiltered terrain. The source export and native generator agree on all 147,456 float32 render operands. The maximum difference before converting the native authored coefficients to float32 is 2.3841 × 10⁻⁷. The browser and native use the same sun, authored water level, frame, camera inputs and 1.25 s wave phase. Native reverse-Z, color management and reflection render targets are backend-specific. [Matched browser and native captures](evidence/reported-lake/matched-wet.jpg) · [Coefficient comparison](evidence/reported-lake/coefficients.json).

| Frozen v9 contract | Native shared addon |
| --- | --- |
| `frame` computes a terrain-clamped square centered on the orbit pivot with radius `min(R,max(12,dist*.72))`. | `projected_light_node.gd` uses orbit focus metadata or the view-ray fallback. For the fixture it reports a 161.28-unit span. Shifting only the focus +12 X shifts the registered light bounds by +12 while the camera and 573,600 main terrain cells remain identical. |
| `lightVS` launches a regular 192² lattice; `drawProjectedLight` deposits compact squared radial splats into a 384² additive image. | `v9_light/trajectory.gdshaderinc`, `deposit.gdshaderinc` and `kernel.gdshaderinc` use the same lattice, wave, refraction, receiver intersection and normalization. Spacing is 0.84 source units at the fixture pose. Raster footprints are 5.6 texels at two texels per ray. The browser's 511-pixel point limit is above this diameter. |
| `projectedDirect` normalizes by 0.20, applies concentration and depletion independently, then fades over normalized square distance 0.72…0.98. `frame` resolves displaced water over the already lit terrain. | `ordered_terrain/shading.gdshaderinc` samples linear projected flux with the same gain, loss and fade. `direct_water/resolve_v9_optics.gdshaderinc` refracts the already lit opaque input. The static shadow atlas remains a different input and is shared with the mirror and ray entry. |

[World Explorer v9 pinned source](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L147-L169) · [Native and browser light maps](evidence/reported-lake/deposited-light.png) · [Native isolation controls](evidence/reported-lake/native-isolation.jpg).

The deposited light shows periodic ridges before terrain shading or optical resolution. Its pattern varies with phase and follows the light window. Turning off either gain or loss changes its contrast. Turning both off changes the localized modulation in both hosts while preserving the underlying terrain pattern, including in the browser's fixed-density control. Disabling reflection does not remove the structure from the deposited map. The full native render differs from the browser by normalized channel MAE 0.01036. Their irradiance maps differ by 0.000563 at the same source-space texels. These are measurements on the new fixture with existing visual thresholds preserved.

## Reproduction

Stage the projects with the repository's pinned `yarn native:projects check` and export with `yarn native:projects export`. Create fresh output directories, run one graphical process at a time, and record `pmset -g therm` before and after. The workbench harness uses the existing generator and installs the transient preview, then commits that same preview and exercises pan/zoom and deliberate stops. Trace samples are render completions, with no physical presentation timestamps.

```sh
"$GODOT" --path "$STAGED_EXAMPLE" --rendering-method forward_plus --rendering-driver vulkan \
  --resolution 2720x1796 --audio-driver Dummy -- --performance-proof "$NATIVE" reported-lake \
  --performance-v9-order --performance-v9-port --performance-gpu-water --performance-lake-controls
CHROME='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' \
  node tools/performance-browser.ts reported-lake 2720 1796 "$BROWSER" controls
node tools/reported-lake-coefficients.ts "$NATIVE/coefficients.f64"
"$SIGNED_MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --reference-v9-order --performance-v9-order --performance-v9-port --reported-lake-proof "$TRACE"
node tools/reported-lake-tails.ts "$TRACE/report.json"
```

Append `--reference-v9-direct` to select ordered direct submission. For the ordinary game, use the signed executable in the first command, substitute `--performance-lake-long --performance-path=orbit --performance-no-captures` for the controls flag, and use the reported workbench dimensions for a matched run. For an exact-pixel checkpoint on a different desktop layout, pass `--performance-framebuffer=2720x1796` to the workbench benchmark. It changes the desktop window size and verifies the actual preview pixels. Normal startup and the graphical modes retain the existing renderer.

## Frame pacing and limits

In the first signed interactive run at 2962 × 1796, the stationary and close-shore controls delivered 60.00 render completions/s. The continuous overview orbit reproduced the slow frames, with 42 intervals above 33 ms and one above 50 ms in 60 seconds. The committed pan/zoom capture had three above 33 ms in 12 seconds. The original 31 FPS screenshot is a point-in-time readout. These intervals measure a sustained workload.

On the first indirect orbit, the median main and mirror planning scopes were 6.09 and 5.88 ms for intervals at or below the 60 Hz budget, and 9.93 and 9.31 ms for intervals over 33 ms. The lighter water-planning and light-controller scopes also rose, while median viewport GPU work fell from 7.16 to 6.87 ms in those samples. Calibrated hardware presentation timestamps would be needed to apportion the remaining timing gap. Reported video allocation stayed at 445,936,880 bytes at both medians. Ordered draw count stayed near 3,000 groups, chart plus command uploads near 86 kB, and the static cache stayed at one refresh. These counters identify expensive moving-view CPU planning under load, with sampled thermal limits and occasional refresh-sized delays. They do not trace a specific driver wait or allocation as the cause of every spike.

The first run began at 100% and ended at 68% reported CPU speed limit. A manual reading after the overview orbit was 51%. The immediately following direct run started at 68%, so its tail is a warmed-machine condition rather than a controlled submission-path comparison. Cold startup using the previous local Vulkan cache blocked before scene initialization in `vkCreatePipelineCache`. The signed timing copies isolate the app data directory by appending “Lake Proof” to the staged project name. The repository's project settings are unchanged. [Interactive trace](evidence/reported-lake/interactive-recovered-indirect.json.gz) · [Spike windows and scope medians](evidence/reported-lake/interactive-recovered-indirect-tails.json.gz) · [Thermal snapshots](evidence/reported-lake/thermal-snapshots.txt).

The first cold-start indirect orbit's 10-second windows averaged 16.99, 17.21, 18.51, 21.80, 26.08 and 28.12 ms. Counts above 33 ms were 0, 0, 1, 5, 26 and 10. Its first such sample occurred at 29.30 s. This progression explains why a short orbit captures neither the long warm tail nor the initial near-refresh behavior. The controller applies a fixed yaw increment per completed frame, so slower runs cover fewer revolutions. The long traces report each sampled interval and its elapsed time.

| 60-second workbench overview, 2962 × 1796 | p50 / p95 / p99 / p99.9 / max (ms) | Over 16.67 / 33 / 50 / 100 ms | Completions/s |
| --- | ---: | ---: | ---: |
| Indirect, 100% CPU limit at launch | 18.72 / 28.11 / 36.23 / 47.16 / 50.68 | 2508 / 42 / 1 / 0 | 48.45 |
| Direct, 68% at launch | 33.08 / 39.70 / 49.39 / 50.92 / 51.07 | 1796 / 915 / 9 / 0 | 29.93 |
| Indirect repeat, 60% at launch | 35.21 / 42.78 / 49.10 / 51.18 / 51.33 | 1727 / 1089 / 8 / 0 | 28.77 |

The three runs document the intermittent stalls and the effect of starting an already warm machine. The submission paths need comparable CPU limits for a causal comparison. The investigation preserves the production rendering path and makes no claim of a pacing fix. [Direct trace](evidence/reported-lake/interactive-direct.json.gz) · [Third-run trace](evidence/reported-lake/interactive-indirect-repeat.json.gz).
