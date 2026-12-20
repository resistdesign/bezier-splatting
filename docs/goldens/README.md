# Golden scenes

[Issue #2](https://github.com/resistdesign/bezier-splatting/issues/2) freezes the research prototypes and establishes four project-owned terrain fixtures. All terrain coefficients, collision samples, textures and images here come from the repository's procedural functions. The seeded lake uses its public seed and the v8 Export terrain JSON control. The generated data is part of the project and follows its licensing posture.

## Frozen sources

The complete prototype and experiment snapshot is [5f381ec44f58b2fdb69ecf7c484a52fc9bf8a2ed](https://github.com/resistdesign/bezier-splatting/tree/5f381ec44f58b2fdb69ecf7c484a52fc9bf8a2ed). The [pin manifest](../../experiments/goldens/prototypes.json) lists the full commit for every standalone HTML file, from the original lab through World Explorer. The harness checks all preserved files against the snapshot and the individual HTML files against their pins. Use a normal checkout with history, or run `git fetch --unshallow` first if the clone is shallow.

- [Original lab and triangle baseline](https://github.com/resistdesign/bezier-splatting/blob/cd7d29fe7aa3b96bcc82fb8aad5edac0a0dbc2d8/Bezier-Splat-Lab.html)
- [Projected light v4](https://github.com/resistdesign/bezier-splatting/blob/68e6ceabcea98e8fbca7438bdb6af3b7e939078f/Bezier-Splat-Lab-Projected-Light.html) and [Grounded light v5](https://github.com/resistdesign/bezier-splatting/blob/127f64bf4a9fbf2f3197be52262db1e0c76f59ec/Bezier-Splat-Lab-Grounded-Light.html)
- [Resolved water v7](https://github.com/resistdesign/bezier-splatting/blob/28b926fd9822899d379ccbb968d5ed9ca066c05d/Bezier-Splat-Lab-Resolved-Water.html)
- [Terrain Generator v8](https://github.com/resistdesign/bezier-splatting/blob/26af3d9773a2678193e2315ffc3cc218dc19a11e/Bezier-Splat-Lab-Terrain-Generator.html) and [World Explorer v9](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html)

The HTML demos still open directly in a WebGL 2 browser. The capture harness makes a temporary instrumented copy of v9 that exposes the existing frame function and stops automatic scheduling. It sets the DOM controls and orbit camera before stepping frozen frames. Native EGL replays the same v9 GL commands and shader source against a GLES 3 pbuffer.

## Scenes and captures

The [scene manifest](../../experiments/goldens/scenes.json) records every generation and rendering control, camera azimuth and elevation in radians, distance and pivot in world units, framebuffer dimensions and fixed wave time in seconds. The v9 pin supplies the camera projection, shader and framebuffer-allocation constants. The large-world pose is a panned local view with frustum culling and localized projected light.

| Scene | World | Patches | Collision samples per axis | Wave time | Browser WebGL | Native EGL |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| Original test basin | 24 × 24 | 36 | 49 | 1.25 s | [Splats](browser/original-basin.png) · [Triangles](browser/original-basin-triangles.png) | [Splats](egl/original-basin.png) · [Triangles](egl/original-basin-triangles.png) |
| Lake, seed 250887375 | 24 × 24 | 144 | 49 | 2.50 s | [Capture](browser/seeded-lake.png) | [Capture](egl/seeded-lake.png) |
| Steep ridge seams, dry | 24 × 24 | 36 | 49 | 0 s | [Capture](browser/steep-seams.png) | [Capture](egl/steep-seams.png) |
| Large lake world | 384 × 384 | 9,216 | 385 | 3.75 s | [Capture](browser/large-world.png) | [Capture](egl/large-world.png) |

[Expected fixture hashes and analytic samples](fixtures.json) include C1 boundary maxima, collision error, and height and unit-normal probes at corners, interiors and on or around seams. The lake preserves the original v8 `bezier-terrain-v1` object shape, including its settings object and collision rows. The fixture command verifies exact agreement between the v8 export and the v9 terrain used to render it. The other exports use the v9 shape, with coordinate system and renderer metadata.

## Current contributor workflow

Use Node **24.16.0** (also in `.nvmrc`) and Yarn **1.22.22**. With Node and Corepack installed, activate the repo's pinned Yarn with `corepack enable`. If you already use Yarn 1.22.22, run it directly. Use a full Git checkout for the source pins. The fixture and PNG comparison commands work without a browser or EGL installation.

Set `CHROME` to Chromium Headless Shell **149.0.7827.55** for matching browser evidence. Set `ANGLE_DIR` to the directory containing that distribution's EGL, GLESv2 and SwiftShader shared libraries for matching native evidence. These binaries are external test tools. Use the matching OS and architecture. On Linux, deliberately leaving `ANGLE_DIR` unset selects system Mesa EGL/GLESv2 with LLVMpipe. That path uses a different renderer from the recorded SwiftShader reference.

```sh
yarn install --frozen-lockfile
yarn typecheck

golden_output="$(mktemp -d)"
yarn golden:fixtures "$golden_output/fixtures"

export CHROME=/path/to/chrome-headless-shell
export ANGLE_DIR=/path/to/chrome-headless-shell-libraries
yarn golden:smoke
yarn golden:browser "$golden_output/browser"
yarn golden:egl "$golden_output/egl"

for backend in browser egl; do
  for reference in docs/goldens/"$backend"/*.png; do
    actual="$golden_output/$backend/${reference##*/}"
    yarn golden:compare "$actual" "$reference" --exact || exit 1
    cmp "$actual" "$reference" || exit 1
  done
done

yarn golden:compare "$golden_output/egl/original-basin.png" \
  "$golden_output/egl/original-basin-triangles.png" --report-only
```

- `golden:fixtures` checks the source pins and writes the exact exporter JSON and `fixture-results.json`. It verifies SHA-256, terrain metadata, patch layout, every collision sample, shared boundaries in both axes, and analytic probes. The numeric limits remain `1e-9` for sampled heights, normals and collision agreement, `1e-6` world units for seam height and `1e-5` for seam slope in world coordinates.
- `golden:smoke` checks all eleven historical demos with triangle mode, water and wheel input. Both capture commands write five PNGs and a `render-results.json` with host and renderer information, timings, per-frame workload, cache behavior and PNG file hashes.
- `golden:compare` checks exact dimensions and preserves the original default limits of mean absolute RGB error at most 1 on a 0–255 scale and at most 2% of pixels with any channel delta greater than 12. Use `--exact` for pixel parity and `cmp` for byte parity on the recorded backend and version. Use `--report-only` to measure differences on another renderer or driver. Reference images and their hashes stay in [the original measurements](measurements.json).

### Native replay and PNG dependencies

The native worker uses pinned **Koffi 3.5.1** to call the existing C EGL/GLES libraries. It selects the same four-sample GLES 3 pbuffer, checks shader/program and framebuffer status, and checks GL errors at replay and readback boundaries. A fresh process owns each capture and frees its context, pbuffer and display in a cleanup path. An explicit ANGLE configuration fails if its libraries, context or SwiftShader renderer are unavailable. Mesa selection is explicit through the Linux setup above. The current evidence covers macOS x64 with SwiftShader. Linux LLVMpipe support is retained as an unverified comparison path in this migration. [Koffi library loading and platform support](https://koffi.dev/load)

PNG processing uses TypeScript with Node CRC/inflate and pinned **Pako 2.1.0** for a classic zlib-compatible compressed stream. Using the pinned Node's own deflater preserved pixels but produced different PNG bytes. Pako reproduced the archived byte hashes. The image format remains filter-0 RGB8 with one IDAT chunk. Both packages are contributor-only and locked in `yarn.lock`. [Pako upstream](https://github.com/nodeca/pako)

### Historical reproduction

PR #45's original harness and its exact commands are archived at [751ecbf379b93b9894eec0970536b19b63017dea](https://github.com/resistdesign/bezier-splatting/blob/751ecbf379b93b9894eec0970536b19b63017dea/docs/goldens/README.md#reproduce-from-a-checkout). To rerun them, use a separate checkout of that commit with the recorded Node 24.16.0, Python 3.15.1 and Chromium/ANGLE installation. The older CommonJS scheduler and Python EGL experiments and commands remain in the [pre-#45 snapshot](https://github.com/resistdesign/bezier-splatting/blob/5f381ec44f58b2fdb69ecf7c484a52fc9bf8a2ed/README.md#headless-experiments).

| Archived file in `experiments/goldens/` | Current TypeScript successor | Current command |
| --- | --- | --- |
| `browser.cjs` | `browser.ts` | `yarn golden:smoke`, `yarn golden:browser OUTPUT` |
| `drive.cjs` | `drive.ts` | Shared setup in fixture and capture commands |
| `fixture.cjs` | `fixture.ts` | `yarn golden:fixtures OUTPUT` |
| `run.cjs` | `run.ts` | All `yarn golden:*` commands |
| `source.cjs` | `source.ts`, `gl-commands.ts` | Pin checks and pinned-source execution in fixture, smoke and capture commands |
| `egl_replay.py` | `egl-replay.ts`, `egl.ts` | `yarn golden:egl OUTPUT` |
| `encode.py` | `writePng` in `png.ts` | Both capture commands |
| `png.py` | `png.ts` | `yarn golden:compare ACTUAL REFERENCE [--exact / --report-only]` |

## Recorded measurements

References were captured on December 20, 2026, on an Intel Core i7-9750H (6 cores, 12 logical CPUs, x86-64) running macOS 26.7.3 (25G342). The machine lists Intel UHD Graphics 630 and AMD Radeon Pro 5300M. Both reference paths used CPU rasterization with ANGLE/Vulkan SwiftShader Device (Subzero). Browser WebGL 2 used Chromium 149.0.7827.55. Native EGL 1.5 used OpenGL ES 3.1, ANGLE 2.1.27736 (`ded782bca9d5`) and SwiftShader driver 5.0.0. Both used a 480 × 320 framebuffer with 4 samples on the default framebuffer. The water scene and water-depth targets were 480 × 320, planar reflection was 336 × 224, and projected light was 384 × 384. The terrain height/shadow targets followed the 24-unit and 384-unit v9 size profiles.

[Recorded timings, draw counts, workload and image hashes](measurements.json) summarize five measured frames after two warmup frames per capture. The static frames reuse the terrain shadow map and, where enabled, the planar reflection. For the matched original-basin comparison, five additional frames advance azimuth by 0.015 radians each with distance, pivot, settings and wave time held fixed. The shadow map remains cached and reflection refreshes each frame. Draw calls count all render passes. Terrain and water counts describe main-pass submissions in their respective units.

Browser CPU submit time surrounds the frame function. Browser completed-frame time includes a synchronous one-pixel readback. The archived native frame time includes Python command replay and `glFinish`, with capture readback outside the timed section. Current native reports measure the same interval with TypeScript/Koffi replay, which has different CPU overhead. The browser exposed the timer-query extension, but the synchronous capture run produced no valid asynchronous GPU timing samples. Native measurements are software wall time. Delivered FPS and physical GPU timings remain to be measured.

The triangle comparison runs v9's procedural triangle path with matched camera, water, lighting, render settings and cache conditions. The two static images differed by a mean of 0.0621 RGB levels out of 255 on both backends. In this software test, median completed-frame time was lower for triangles in each case.

| Original basin | Browser static | Browser orbit | Native EGL static | Native EGL orbit |
| --- | ---: | ---: | ---: | ---: |
| Adaptive splats | 600.80 ms | 821.60 ms | 307.01 ms | 460.23 ms |
| Procedural triangles | 165.30 ms | 179.10 ms | 124.22 ms | 132.35 ms |

Adaptive splats use quad carriers and approximate curved depth. The dry ridge scene exposes steep transitions and changing sampling density, and the large world exercises chunk culling. Coverage and timing depend on scene geometry, view and backend.

The controlled hardware comparison and budget work remains tracked in [issue #35](https://github.com/resistdesign/bezier-splatting/issues/35). Run the fixed and moving-camera cases on the target devices with asynchronous GPU timings and separate CPU, presentation and cache measurements before using them to set budgets.
