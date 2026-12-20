# Shared bicubic evaluation

Issue [#5](https://github.com/resistdesign/bezier-splatting/issues/5) provides the native numerical reference for the [portable asset contract](../asset-format/README.md). The scalar heightfield and general XYZ evaluator share the same tensor-product basis. The XYZ topology remains provisional pending #40.

## APIs and conventions

- [bicubic.gd](../../addons/bezier_splatting/geometry/bicubic.gd) creates an immutable scalar patch from 16 finite binary64 controls. The control and power arrays returned by its accessors are copies. `evaluate(u,v,horner)` returns a jet with value, du, dv, duu, duv and dvv. Both Bernstein and Horner implementations use row-major coefficients, index `4*j+i` for U power/control i and V power/control j. The power conversion applies the cubic Bernstein-to-monomial transform along rows then columns.
- [heightfield.gd](../../addons/bezier_splatting/geometry/heightfield.gd) accepts a validated portable heightfield geometry. Use the contract's legacy migration for v8/v9 data. The grid keeps scalar patches and uses rectangular counts with one shared patch width S. `query(x,z,horner)` returns height, patch index, local parameters, physical derivatives and an upward unit normal. Derivatives are in scene units, with first partials divided by S and second partials by S². A declared meters-per-unit conversion belongs to the consumer. Queries are in the local axis-aligned terrain frame. An arbitrarily rotated or sheared instance does not necessarily define a unique world-space height.
- [vector_patch.gd](../../addons/bezier_splatting/geometry/vector_patch.gd) accepts a resolved 16-point XYZ net and the contract's `uv` or `vu` orientation. The sample contains P, Pu, Pv, Puu, Puv, Pvv and the oriented unit normal. Derivatives use normalized chart coordinates. For independent parameter lengths A and B, divide Pu and Pv by A and B, Puu by A², Puv by AB and Pvv by B² respectively. The normal is empty when either tangent is zero or the normalized cross product magnitude is at most 1e-12. This is a relative angular degeneracy guard.
- `transformed_normal` takes a validated row-major affine basis and crosses transformed tangents. For an invertible basis B this is the normalized direction of det(B) B⁻ᵀ N, retaining chart winding even under reflection. Translation does not affect derivatives, and transformed derivatives can use `transform_vector`. A material convention that preserves outward normals under mirror transforms must reverse winding accordingly.
- Both chart evaluators reject nonfinite parameters and coordinates outside their closed domains with null. For a heightfield, an interior seam belongs to the positive-axis patch, and the outer maximum belongs to the last patch. Rounding at an already validated outer bound is limited to the endpoint; outside-domain queries do not clamp.

## Bounds, continuity and approximation

Scalar bounds are the extrema of Bernstein controls, with X/Z domain for terrain. XYZ bounds are the componentwise control hull. Second derivative bounds follow the extrema of the derivative control nets. The scalar bounds are ordered uu, uv, vv; XYZ takes Euclidean norms of the component bounds. The heightfield version divides the normalized bounds by S². For displacement (a,b), the first-order Taylor remainder is bounded by

```
0.5 * (Muu * a² + 2 * Muv * |a*b| + Mvv * b²)
```

within the patch. This is a conservative position-space tangent approximation bound, not a screen-space guarantee. A later renderer can project it using camera/depth and account for footprint overlap. The heightfield Hessian also bounds directional second derivatives and hence normal curvature magnitude in the graph's physical coordinates.

The neighbor API returns -1 for an absent edge. `seam_errors()` checks every U/V neighbor once, comparing the four boundary controls (C0), the two inward first-derivative nets (sum to zero for C1), and along-edge derivatives. Physical terrain slopes use S scaling. The v8/v9 acceptance tolerances remain 1e-6 height and 1e-5 slope.

XYZ `edge_errors` compares resolved controls in canonical side order, applying the second side's reversal to boundary and derivative controls. It reports maximum component errors for position and both first derivatives, with equal normalized transverse chart scales and inward directions opposed. For physical charts with different positive transverse lengths, compare inward derivatives divided by the respective lengths. C1 is stronger than geometric G1. Creases require C0 only; a smooth flag is intent and may describe G1 without equal parametrized derivatives. The contract validates incidence and orientation separately. General ray intersection and picking are distinct from scalar height queries and remain #50.

## Verification

Use the exact Godot version from [#3](../../spikes/native-rendering/toolchain.json), Node 24.16.0 and Yarn 1.22.22.

```sh
yarn install --frozen-lockfile
yarn typecheck
yarn geometry:check /absolute/path/to/Godot /absolute/new/output
# Actual RenderingDevice compute shader, with a graphical Vulkan environment
yarn geometry:check /absolute/path/to/Godot /absolute/new/gpu-output gpu
```

The TypeScript runner generates reusable deterministic vector JSON (including plane, ramp, polynomial, steep, overhang, reversed orientation, degeneracy and randomized nets) using independent differentiated Bernstein control nets. It imports the four source-derived golden terrains, checks all shared edges and collision samples, and compares CPU values, derivatives, normals and bounds. The compute shader includes the reusable [Godot shader include](../../addons/bezier_splatting/geometry/bicubic.gdshaderinc), uploads the same Float32 controls and power coefficients, and reads every jet component and normal from GPU storage. GPU zero normals represent guarded degeneracy. The shader APIs operate on in-domain UVs supplied by callers. Matrices store each V-row in a GLSL column.

CPU absolute tolerance is 1e-9 for the supplied reference scales; frozen seam/collision tolerances are unchanged. GPU uses 2e-4 times max(1, absolute expected component), bounding observed Float32 upload and evaluation error on the supplied cases. This is a numeric kernel test, with no screen-space, frame-rate or physical collision performance claim. GPU behavior on other devices or the Compatibility backend remains unverified by this compute test.

The recorded run used Godot 4.7 stable (5b4e0cb0f), macOS 26.7.3, Intel Core i7-9750H and physical AMD Radeon Pro 5300M, Vulkan 1.2.334 via MoltenVK. All 131 reference vectors and 18,624 shared terrain edges passed. Maximum CPU absolute error was 7.96e-13, maximum C0 error was zero, maximum physical C1 error was 7.16e-7, and all archived collision heights agreed exactly. Float32 conversion maxima were 2.38e-7 for controls and 1.48e-5 for power coefficients. The GPU comparison returned maximum absolute error 1.84e-4 and maximum scaled error 2.91e-5. See [raw evidence](evidence.json).
