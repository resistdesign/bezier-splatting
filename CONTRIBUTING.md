# Contributing to Bézier Splatting

Thanks for contributing to PaperCraft Games' mathematical-surface modelling and rendering project! Start with [AGENTS.md](AGENTS.md), [Architecture](docs/ARCHITECTURE.md), [execution plan](docs/EXECUTION_PLAN.md), and [live roadmap](https://github.com/resistdesign/bezier-splatting/issues/1). The native runtime/editor are planned production work, not installed products yet; exact install/build commands will be recorded with #3/#7/#8 and actual packaging.

## Contributor setup

Use Node 24.16.0 and Yarn 1.22.22 with a full Git checkout. If using Corepack, run `corepack enable` to select Yarn from `package.json`.

```sh
yarn install --frozen-lockfile
yarn typecheck
yarn golden:fixtures "$(mktemp -d)"
```

The [golden guide](docs/goldens/README.md#current-contributor-workflow) gives the environment and commands for browser smoke testing, WebGL capture, native software EGL replay, and PNG comparison. These contributor tools are independent of the future Godot and Estragon pins.

Open [World Explorer](Bezier-Splat-Lab-World-Explorer.html) and the other pinned standalone labs directly in a WebGL 2 browser. The [historical reproduction section](docs/goldens/README.md#historical-reproduction) links the original Python/CommonJS commands and immutable checkouts.

## Development

- Use the owner-approved native stack: pinned Godot + released Estragon/Gogo/GGX for the standalone editor, typed GDScript and Godot shader code for the shared runtime. New orchestration is TypeScript/Yarn only; no new Python/CommonJS/JS tooling or npm/npx/Bun. Optional Rust acceleration requires a separate approved proof. Do not copy the full Godot IDE or require contributors/end users to install extra runtime tools for the game.
- #3 and #7 cover engine and SDK selection and reproducible native builds. Follow documented local commands and verified versions. Keep hardware-specific benchmarks separate from routine verification.
- Use deterministic fixtures and native integration tests. Keep data math and runtime services independent of UI; use stable IDs, clear typed contracts and validated transactions. Avoid dense visual geometry as the authored source. Preserve ordinary Godot gameplay/light/physics and actual preview parity.

## Workflow

1. Pick an owner-approved, unblocked GitHub issue with scope and acceptance; check previous PR is merged and confirm no other open PR/draft.
2. Write complete plan, acceptance and handoff notes in the issue. Start a branch from current main; iterate and check locally, preserving others' work and research.
3. Review the complete diff; run relevant focused native tests plus acceptance, record exact commands, results, captures, metrics and limitations. Do not treat software frames as physical GPU timings.
4. Open **one review-ready PR** linking the issue and testing evidence; only owner merges. If it remains open, finish it before beginning another task. Do not auto-merge or open competing/stacked PRs. Do not start a successor if the previous PR is closed without merge.
5. Update the issue and handoff; report failures honestly. New feature requests and architectural exceptions are new issues/ADRs, not incidental changes.

## Verification / reviews

- Preserve historical demos, pinned files, golden evidence and reproducible limits. Avoid rewriting reference data to hide changes. Test native scene depth, actual viewport and import/export, physics, topology/continuity, safe invalid input and lifecycle when relevant.
- Compare matched quality, framebuffer, hardware/backend, timings and caches. Label hardware unavailable, software-only, blocked or untested, as applicable. A GPU-only throughput estimate is not measured game FPS. Never claim general speed superiority based only on sample/triangle count.
- Document user-visible changes, compatibility limits, asset/data migrations and tests with enough context to repeat the result. Use clean, locally tested review commits. CI does not replace review and native hardware checks.
- The project is public, but no root license was present at adoption. Ask the owner for the project's licensing/distribution decision and review third-party notices before publishing or including external assets. Do not add a license, distribute dependencies or release automatically.
