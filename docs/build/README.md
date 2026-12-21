# Native development, smoke tests and local packages

The modeler and terrain example are separate Godot projects. The build stages the same addon into each. The modeler mounts the shared native terrain scene in an Estragon Gogo/GGX viewport. The example starts the same scene directly in an ordinary Godot project. Both are foundation projects. The [terrain addon guide](../addon/README.md) covers native resources and import. Production terrain rendering is scoped to #9 and the modelling workbench to #24.

| Location | Contents |
| --- | --- |
| `addons/bezier_splatting/` | Shared portable contract, evaluator, generator and bounded native preview |
| `apps/modeler/` | Standalone Godot project and authored Gogo/GGX workbench |
| `examples/terrain/` | Standard Godot project consuming only the shared addon |
| `tests/` and `tools/` | Native assertions and TypeScript/Yarn build, test and evidence commands |
| Root `Bezier-Splat-Lab*.html`, `experiments/`, `spikes/` and `docs/goldens/` | Historical labs, research harnesses, native spikes and pinned reference evidence |

## Toolchain and connected setup

Install Node 24.16.0 using [`.nvmrc`](../../.nvmrc) and Yarn 1.22.22 using the package-manager pin. With Corepack, use `corepack enable`. Have `curl` and `unzip` on PATH. Use Xcode command-line tools for a local macOS app export.

The build uses Godot `4.7.stable.official.5b4e0cb0f` and the released Estragon SDK `v0.1.0-beta.70` from commit `b2fae626b809f50cb52abb8b6b8adf191bb086c7`. The SDK descriptor lists this exact engine. SHA-256 pins cover the engine archives, macOS executable, export templates and SDK ZIP. [Toolchain lock](../../spikes/native-rendering/toolchain.json) · [Godot release](https://github.com/godotengine/godot-builds/releases/tag/4.7-stable) · [Estragon release descriptor](https://github.com/papercraftgames/Estragon/releases/download/v0.1.0-beta.70/estragon-sdk.json)

```sh
yarn install --frozen-lockfile
yarn typecheck
root="$(mktemp -d)"
yarn native:projects fetch "$root/toolchain"
```

Use `fetch "$root/toolchain" templates` in place of the last command to also cache the official template archive for local packaging. Each fetch target is a fresh directory. The archive downloader checks each digest before extraction or use. On macOS the executable is `Godot.app/Contents/MacOS/Godot` inside the cache. On Linux x86-64 it is `Godot_v4.7-stable_linux.x86_64`. The Windows x86-64 download uses the corresponding console executable and requires `curl` and `unzip` on PATH. This issue verifies macOS locally and configures Ubuntu 24.04 x86-64 for CI. Windows execution requires follow-up evidence.

## Headless checks and source launch

Supply absolute paths to the verified executable and SDK ZIP. Outputs are fresh, disposable directories. The staged projects hold the addon, generated GDScript and imports outside source control.

```sh
godot="$root/toolchain/Godot.app/Contents/MacOS/Godot"  # use the Linux executable name on Linux
sdk="$root/toolchain/estragon-0.1.0-beta.70.zip"
yarn native:projects check "$godot" "$sdk" "$root/checks"
"$godot" --path "$root/checks/example"
"$godot" --path "$root/checks/modeler"
```

To stage only one project, use `yarn native:projects stage "$godot" "$root/example"` or `yarn native:projects stage "$godot" "$root/modeler" "$sdk"`. The example path can run independently of Estragon. The modeler compiles checked-in Gogo through the released SDK's in-engine BuildService after SDK import, then imports and exercises the generated workbench. The smoke check mounts the shared native terrain and uses the GGX toggle.

The routine [GitHub Actions job](../../.github/workflows/native.yml) uses one engine on Ubuntu x86-64. It runs TypeScript checks, AJV schema and native codec checks, scalar/vector CPU checks, and both project import and startup checks. It uses self-contained synthetic legacy data for the routine compatibility check. It uploads command logs and native reports even when a check fails. The job tests actual scene startup with Godot's headless renderer. It does not establish physical GPU feature coverage, visual fidelity, or performance.

The full archive-compatible suites remain available through `yarn asset:check`, `yarn geometry:check`, `yarn landscape:check` and `yarn golden:fixtures`. The sample and historical paths are unchanged. Open the [World Explorer lab](../../Bezier-Splat-Lab-World-Explorer.html) directly in a WebGL 2 browser or use the [golden browser and EGL commands](../goldens/README.md). Run [native renderer evidence](../native-rendering/README.md) and the [XYZ physical GPU proof](../general-surface/README.md) separately on a suitable graphical host.

## Offline build and packaging

While connected, cache the pinned engine, SDK ZIP, template archive and Yarn packages. The Yarn cache is populated by the connected install. Reuse it with `yarn install --offline --frozen-lockfile` in a fresh checkout. Keep the verified archives outside the checkout and use their absolute paths. No dependency discovery or network request is needed during staging, compilation, import or local debug export.

```sh
yarn install --offline --frozen-lockfile
yarn native:projects check "$godot" "$sdk" "$root/offline-checks"
templates="$root/toolchain/Godot_v4.7-stable_export_templates.tpz"
yarn native:projects export "$godot" "$root/offline-checks/modeler" "$templates" "$root/modeler-export"
yarn native:projects export "$godot" "$root/offline-checks/example" "$templates" "$root/example-export"
```

The export command verifies and extracts the matching official debug template and uses it directly. A global template install is optional. The host platform selects the local package format. On macOS, launch `BezierModeler.app` or `BezierTerrain.app`. The local exporter ad-hoc signs and verifies those bundles. On Linux the configured output uses `.x86_64`, and on Windows it uses `.exe`. The app runtime needs neither the Godot IDE nor contributor tooling. The game also needs no Estragon. These commands produce local development packages. Public signing, notarization and distribution stay with the release issues and owner approval. [Godot export guidance](https://docs.godotengine.org/en/4.7/tutorials/export/exporting_projects.html)

## Recorded acceptance

A fresh depth-one clone on macOS 26.7.3 (Intel i7-9750H) installed cached Yarn dependencies, type-checked, ran the headless suites, imported both projects, compiled the Gogo workbench, built both app bundles, and launched both exported executables from outside the source checkout. Networking was denied for install, build, export and launch. Both local app signatures verified. The packed game had no Estragon files, and the modeler carried the SDK runtime and its notice. Both packages contained the portable schema. The routine run passed 42 contract cases and 131 geometry vectors. The separate full asset suite passed 46 cases and all 11 frozen HTML labs passed Chrome WebGL browser smoke. [Offline log](evidence/macos-offline.txt) · [Contract report](evidence/schema.json) · [Geometry report](evidence/geometry.json) · [Browser smoke](evidence/browser-smoke.txt)
