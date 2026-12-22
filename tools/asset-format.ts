import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {Ajv2020} from 'ajv/dist/2020.js';
import schema from '../addons/bezier_splatting/contract/bezier-assets-v1.schema.json' with {type: 'json'};
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

type XYZ = [number, number, number];
type Side = 'u0' | 'u1' | 'v0' | 'v1';
type Sample = {
  format: string; version: number;
  scene: {
    revision: number;
    dependencies: {id: string; path: string; kind: string}[];
    objects: [{geometry: {rows: number; columns: number; patches: unknown[]}},
      {geometry: General}];
    instances: {id: string; objectId: string; transform: {basis: number[]; translation: number[]}}[];
    water: {terrainInstanceId: string}[];
    derived: {sourceRevision: number}[];
  };
};
type General = {
  kind: 'bicubic-xyz';
  topologyVersion: number;
  classification: 'open' | 'closed';
  controls: {id: string; position: XYZ}[];
  patches: {id: string; controls: string[]; orientation: 'uv' | 'vu'; materialId: string}[];
  edges: {id: string; continuity: 'boundary' | 'smooth' | 'crease';
    sides: {patchId: string; side: Side; reversed: boolean}[]}[];
};
type Case = {name: string; input: string; export?: boolean; code?: string; path?: string; message?: string};
type NativeReport = {passes: {name: string; ms?: number; bytes?: number}[]; failures: string[]};

const root = join(import.meta.dirname, '..');
const samples = join(root, 'docs/asset-format/samples');
const checkShape = new Ajv2020({strict: true}).compile(schema);
const [binary, output, mode] = process.argv.slice(2);
const coreOnly = mode === 'core';
assert(binary && output && (!mode || coreOnly) && process.argv.length <= 5, 'Usage: yarn asset:check GODOT NEW_OUTPUT [core]');
const engine = resolve(binary);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
const out = resolve(output);
const inputs = join(out, 'inputs');
const results = join(out, 'results');
const project = join(out, 'native-project');
mkdirSync(out);
mkdirSync(inputs);
mkdirSync(results);
cpSync(join(root, 'tests/asset-format'), project, {recursive: true, filter: path => !path.includes('/.godot')});
cpSync(join(root, 'addons/bezier_splatting/contract'), join(project, 'addons/bezier_splatting/contract'), {recursive: true});
const geometry = join(project, 'addons/bezier_splatting/geometry');
mkdirSync(geometry);
for (const file of ['heightfield.gd', 'bicubic.gd']) {
  cpSync(join(root, 'addons/bezier_splatting/geometry', file), join(geometry, file));
}

const fixtureDir = join(out, 'legacy');
if (!coreOnly) execFileSync(process.execPath, [join(root, 'experiments/goldens/run.ts'), 'fixtures', fixtureDir], {stdio: 'inherit'});

const courtyard = JSON.parse(readFileSync(join(samples, 'courtyard.document.json'), 'utf8')) as Sample;
const cases: Case[] = [];
const accepted = new Map<string, unknown>();
function valid(name: string, input: string, exportRuntime = false): void {
  const value: unknown = JSON.parse(readFileSync(input, 'utf8'));
  assert(checkShape(value), name + ': ' + JSON.stringify(checkShape.errors));
  accepted.set(name, value);
  cases.push({name, input, export: exportRuntime});
}
function generated(name: string, value: unknown): string {
  const input = join(inputs, name + '.json');
  writeFileSync(input, JSON.stringify(value));
  return input;
}
function reject(name: string, input: string, code: string, path: string, message: string): void {
  if (code === 'shape' || code === 'contract') {
    const value: unknown = JSON.parse(readFileSync(input, 'utf8'));
    assert.equal(checkShape(value), code === 'contract', name + ': structural schema result disagrees');
  }
  cases.push({name, input, code, path, message});
}
function mutate(name: string, code: string, path: string, message: string, edit: (value: Sample) => void): void {
  const value = structuredClone(courtyard);
  edit(value);
  reject(name, generated(name, value), code, path, message);
}
function rawReject(name: string, bytes: string | Buffer, reason: string, code = 'json'): void {
  const input = join(inputs, name + '.json');
  writeFileSync(input, bytes);
  reject(name, input, code, '', reason);
}

if (!coreOnly) for (const name of ['original-basin', 'seeded-lake', 'steep-seams', 'large-world']) {
  valid(name, join(fixtureDir, name + '.json'));
}
valid('courtyard', join(samples, 'courtyard.document.json'), true);
valid('courtyard-runtime', join(samples, 'courtyard.runtime.json'));

const crease = structuredClone(courtyard);
crease.scene.objects[1].geometry.edges[0].continuity = 'crease';
valid('creased-wall', generated('creased-wall', crease));

function cube(): General {
  const controls = new Map<string, XYZ>();
  const edges = new Map<string, {edge: General['edges'][number]; ordered: string[]}>();
  type Face = [number, number, number, number];
  const faces: Face[] = [[0, 3, 1, 2], [0, 0, 2, 1], [1, 3, 2, 0],
    [1, 0, 0, 2], [2, 3, 0, 1], [2, 0, 1, 0]];
  const indices: Record<Side, number[]> = {u0: [0, 4, 8, 12], u1: [3, 7, 11, 15],
    v0: [0, 1, 2, 3], v1: [12, 13, 14, 15]};
  const patches = faces.map(([normal, plane, u, v], k) => {
    const patchId = 'face-' + k;
    const names = Array.from({length: 16}, (_, j) => {
      const p: XYZ = [0, 0, 0];
      p[normal] = plane;
      p[u] = j % 4;
      p[v] = Math.floor(j / 4);
      const id = 'c-' + p.join('');
      controls.set(id, p);
      return id;
    });
    for (const side of Object.keys(indices) as Side[]) {
      const ordered = indices[side].map(i => names[i]);
      const key = [...ordered].sort().join('/');
      const record = edges.get(key);
      if (record) record.edge.sides.push({patchId, side, reversed: ordered[0] !== record.ordered[0]});
      else edges.set(key, {ordered, edge: {id: 'edge-' + edges.size, continuity: 'crease',
        sides: [{patchId, side, reversed: false}]}});
    }
    return {id: patchId, controls: names, orientation: 'uv' as const, materialId: 'stone'};
  });
  return {kind: 'bicubic-xyz', topologyVersion: 1, classification: 'closed', patches,
    controls: [...controls.entries()].map(([id, position]) => ({id, position})),
    edges: [...edges.values()].map(({edge}) => edge)};
}
const closed = structuredClone(courtyard);
closed.scene.objects[1].geometry = cube();
valid('closed-creased-shell', generated('closed-creased-shell', closed));

const seededPath = join(fixtureDir, 'seeded-lake.json');
type Legacy = {waterLevel: number; format: string; origin: number[]; worldSize: number; patchSize: number;
  coordinateSystem?: string; coefficientOrder: string; settings?: {size?: number; grid?: number};
  patches: {origin: number[]; heights: number[]}[]; collision?: {spacing: number; origin: number[]; heightRows: number[][]}};
const seeded: Legacy = coreOnly ? {
  format: 'bezier-terrain-v1',
  coefficientOrder: 'row-major: z rows, x columns; 16 Bernstein control heights per patch',
  waterLevel: 0.15, origin: [-12, -12], worldSize: 24, patchSize: 4,
  settings: {size: 24, grid: 6},
  patches: Array.from({length: 36}, (_, i) => ({
    origin: [-12 + 4 * (i % 6), -12 + 4 * Math.floor(i / 6)], heights: Array<number>(16).fill(0),
  })),
  collision: {spacing: 4, origin: [-12, -12], heightRows: Array.from({length: 7}, () => Array<number>(7).fill(0))},
} : JSON.parse(readFileSync(seededPath, 'utf8')) as Legacy;
function legacyEdit(name: string, edit: (value: Legacy) => void): string {
  const value = structuredClone(seeded);
  edit(value);
  return generated(name, value);
}
valid('optional-legacy-fields', legacyEdit('optional-legacy-fields', value => {
  delete value.collision;
  delete value.settings;
}));
valid('modified-collision-cache', legacyEdit('modified-collision-cache', value => {
  assert(value.collision);
  value.collision.heightRows[0][0] = 123.875;
}));

// Independent ECMAScript binary64 reference, including exact rounding midpoints.
const boundaryNumbers = [
  '1.00000000000000011102230246251565404236316680908203125',
  '1.00000000000000011102230246251565404236316680908203126',
  '0.999999999999999944488848768742172978818416595458984375',
  '5e-324', '2.4703282292062328e-324', '2.2250738585072011e-308', '2.2250738585072014e-308',
  '0.00000000000000000000000000000000000000000000000000000001',
  '-0.000000000000000000000000000000000123456789123456789',
  '7.99865498070774689e-26', '-9.101211617171987653e-25', '1.2345678e5',
];
let rng = 0xc093a123;
while (boundaryNumbers.length < 256) {
  rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
  const leading = 1 + rng % 9;
  const tail = (Math.imul(rng, 65537) >>> 0).toString().padStart(10, '0') + rng.toString().padStart(10, '0');
  const exponent = (rng >>> 2) % 325 - 320;
  boundaryNumbers.push(leading + '.' + tail + 'e' + exponent);
}
const numericPath = join(inputs, 'binary64-boundaries.json');
const numeric: Record<string, unknown> = {...seeded, origin: [0,0], worldSize: 4, patchSize: 1,
  patches: Array.from({length:16}, (_,i)=>({origin:[i%4,Math.floor(i/4)],
    heights: Array.from({length:16}, (_,j)=>'number-token-'+(i*16+j))}))};
delete numeric.settings;
delete numeric.collision;
writeFileSync(numericPath, JSON.stringify(numeric).replaceAll(/"number-token-(\d+)"/g, (_match, i: string) => boundaryNumbers[Number(i)]));
valid('binary64-boundaries', numericPath);

reject('unsupported-legacy', legacyEdit('unsupported-legacy', value => {value.format = 'bezier-terrain-v2';}),
  'unsupported_version', '/format', 'Unsupported asset format');
reject('legacy-coordinate-system', legacyEdit('legacy-coordinate-system', value => {value.coordinateSystem = 'Z-up';}),
  'shape', '/coordinateSystem', 'Expected');
reject('legacy-coefficient-order', legacyEdit('legacy-coefficient-order', value => {value.coefficientOrder = 'x rows';}),
  'shape', '/coefficientOrder', 'Expected');
reject('legacy-domain', legacyEdit('legacy-domain', value => {value.patchSize = 1.01;}),
  'contract', '/patchSize', 'integer grid');
reject('legacy-index', legacyEdit('legacy-index', value => {[value.patches[0], value.patches[1]] = [value.patches[1], value.patches[0]];}),
  'contract', '/patches/0/origin', 'z-major');
reject('legacy-coefficient-count', legacyEdit('legacy-coefficient-count', value => {value.patches[0].heights.pop();}),
  'shape', '/patches/0/heights', '16–16');
reject('legacy-collision-dimension', legacyEdit('legacy-collision-dimension', value => {value.collision!.heightRows[0].pop();}),
  'contract', '/collision/heightRows/0', 'x-axis');
reject('legacy-size-metadata', legacyEdit('legacy-size-metadata', value => {value.settings!.size = 48;}),
  'contract', '/settings/size', 'disagrees');
reject('legacy-collision-origin', legacyEdit('legacy-collision-origin', value => {value.collision!.origin[0]++;}),
  'contract', '/collision/origin', 'must equal');
mutate('document-version', 'unsupported_version', '/version', 'Expected version', value => {value.version = 2;});
mutate('terrain-grid-limit', 'shape', '/scene/objects/0/geometry/columns', 'schema bounds', value => {value.scene.objects[0].geometry.columns = 129;});
mutate('xyz-version', 'shape', '/scene/objects/1/geometry/topologyVersion', 'Expected', value => {value.scene.objects[1].geometry.topologyVersion = 2;});
mutate('reversal', 'contract', '/scene/objects/1/geometry/edges/0/sides/1/reversed', 'ordered control IDs', value => {
  value.scene.objects[1].geometry.edges[0].sides[1].reversed = false;
});
mutate('winding', 'contract', '/scene/objects/1/geometry/edges/0/sides', 'opposite oriented', value => {
  value.scene.objects[1].geometry.patches[1].orientation = 'uv';
});
mutate('wrong-classification', 'contract', '/scene/objects/1/geometry/classification', 'boundary sides', value => {
  value.scene.objects[1].geometry.classification = 'closed';
});
mutate('three-sided-edge', 'shape', '/scene/objects/1/geometry/edges/0/sides', '1–2', value => {
  const sides = value.scene.objects[1].geometry.edges[0].sides;
  sides.push({...sides[1]});
});
mutate('missing-side', 'contract', '/scene/objects/1/geometry/edges', 'exactly one entry', value => {
  value.scene.objects[1].geometry.edges.pop();
});
mutate('disconnected-corner-fan', 'contract', '/scene/objects/1/geometry/controls', 'disconnected patch fans', value => {
  const geometry = value.scene.objects[1].geometry;
  const original = geometry.patches[0];
  const controls = original.controls.map((controlId, i) => {
    if (i === 0) return controlId;
    const id = 'isolated-' + i;
    geometry.controls.push({id, position: geometry.controls.find(control => control.id === controlId)!.position});
    return id;
  });
  geometry.patches.push({...original, id: 'isolated', controls});
  for (const side of ['u0', 'u1', 'v0', 'v1'] as const) {
    geometry.edges.push({id: 'isolated-' + side, continuity: 'boundary',
      sides: [{patchId: 'isolated', side, reversed: false}]});
  }
});
mutate('singular-net', 'contract', '/scene/objects/1/geometry/patches/0/controls', 'certify regularity', value => {
  value.scene.objects[1].geometry.controls[1].position = value.scene.objects[1].geometry.controls[0].position;
});
mutate('unsafe-path', 'shape', '/scene/dependencies/0/path', 'portable ID or path', value => {
  value.scene.dependencies[0].path = 'textures/../escape.png';
});
mutate('reserved-path', 'contract', '/scene/dependencies/0/path', 'reserved device', value => {
  value.scene.dependencies[0].path = 'textures/con.png';
});
mutate('bad-dependency-kind', 'contract', '/scene/materials/1/baseColorTextureId', 'kind texture', value => {
  value.scene.dependencies[0].kind = 'receiver-heightmap';
  value.scene.dependencies[0].path = 'textures/stone.json';
});
mutate('duplicate-instance', 'contract', '/scene/instances/1/id', 'Duplicate ID', value => {
  value.scene.instances[1].id = value.scene.instances[0].id;
});
mutate('missing-material', 'contract', '/scene/objects/1/geometry/patches/0/materialId', 'Unknown material ID', value => {
  value.scene.objects[1].geometry.patches[0].materialId = 'missing';
});
mutate('singular-transform', 'contract', '/scene/instances/0/transform/basis', 'invertible', value => {
  value.scene.instances[0].transform.basis[8] = 0;
});
mutate('world-bounds', 'contract', '/scene/instances/0/transform', 'control hull must fit', value => {
  value.scene.instances[0].transform.translation[0] = 1_000_000;
});
mutate('water-on-xyz', 'contract', '/scene/water/0/terrainInstanceId', 'scalar heightfield', value => {
  value.scene.water[0].terrainInstanceId = value.scene.instances[1].id;
});
mutate('future-cache', 'contract', '/scene/derived/0/sourceRevision', 'future scene revision', value => {
  value.scene.derived[0].sourceRevision++;
});
rawReject('trailing-comma', '{"format":"bezier-terrain-v1",}', 'valid quoted JSON string');
rawReject('duplicate-key', '{"format":"bezier-terrain-v1","f\\u006frmat":"bezier-document"}', 'Duplicate object key');
rawReject('nonfinite', '{"format":"bezier-runtime","version":1e309}', 'finite binary64 number');
rawReject('underflow', '{"format":"bezier-runtime","version":1e-400}', 'finite binary64 number');
rawReject('incomplete-exponent', '{"format":"bezier-runtime","version":1e+}', "Expected ',' or '}'");
rawReject('lone-surrogate', '{"format":"\\uD800"}', 'low surrogate');
rawReject('oversize', Buffer.alloc(16 * 1024 * 1024 + 1, 32), '16 MiB', 'size');

const manifest = join(out, 'manifest.json');
writeFileSync(manifest, JSON.stringify({cases}));
const run = spawnSync(engine, ['--headless', '--path', project, '--script', 'res://check_assets.gd', '--', manifest, results], {
  stdio: 'inherit', timeout: 180_000,
});
if (run.error) throw run.error;
assert.equal(run.status, 0, 'Native verifier did not pass');

const report = JSON.parse(readFileSync(join(results, 'native-results.json'), 'utf8')) as NativeReport;
assert.deepEqual(report.failures, []);
assert.equal(report.passes.length, cases.length);
const sha256: Record<string, string> = {};
for (const [name, expected] of accepted) {
  const bytes = readFileSync(join(results, name + '.json'));
  assert.deepEqual(JSON.parse(bytes.toString()), expected, name + ': numeric or structural loss');
  sha256[name] = createHash('sha256').update(bytes).digest('hex');
}
const runtime = readFileSync(join(results, 'courtyard.runtime.json'));
assert(checkShape(JSON.parse(runtime.toString())), JSON.stringify(checkShape.errors));
assert.deepEqual(runtime, readFileSync(join(samples, 'courtyard.runtime.json')), 'Runtime bytes differ from committed golden');
const goldenHashes = JSON.parse(readFileSync(join(samples, 'roundtrip-sha256.json'), 'utf8'));
const stableHashes = Object.fromEntries(Object.entries(sha256).filter(([name]) =>
  !coreOnly || !['optional-legacy-fields', 'modified-collision-cache'].includes(name)));
const expectedHashes = coreOnly ? Object.fromEntries(Object.keys(stableHashes).map(name => [name, goldenHashes[name]])) : goldenHashes;
assert.deepEqual(stableHashes, expectedHashes,
  'Canonical round-trip hashes differ from the committed goldens');
const runtimeData = JSON.parse(runtime.toString()) as Sample;
assert.deepEqual(runtimeData.scene.derived.map(item => item.sourceRevision), [runtimeData.scene.revision]);
assert(!runtimeData.scene.dependencies.some(item => item.id === 'old-collision'));
assert(!Object.hasOwn(runtimeData, 'editor'));
writeFileSync(join(results, 'roundtrip-hashes.json'), JSON.stringify(sha256, null, 2) + '\n');
console.log('Asset schemas, native outcomes and exact golden round trips passed. Results: ' + results);
