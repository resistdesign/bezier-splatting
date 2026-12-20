import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

type Point = [number, number, number];
type Side = 'u0' | 'u1' | 'v0' | 'v1';
type Edge = {
  id: string;
  continuity: 'crease';
  sides: {patchId: string; side: Side; reversed: boolean}[];
};
type Patch = {
  id: string;
  controls: string[];
  orientation: 'uv' | 'vu';
  materialId: string;
};

const root = join(import.meta.dirname, '..');
const [binary, destination] = process.argv.slice(2);
assert(binary && destination, 'Usage: general:check GODOT NEW_OUTPUT');
const engine = resolve(binary);
const out = resolve(destination);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(out);
const project = join(out, 'project');
cpSync(join(root, 'spikes/general-surface'), project, {recursive: true});
cpSync(join(root, 'addons'), join(project, 'addons'), {recursive: true});

// Six regular curved cube faces with globally shared boundary controls.
// Each face tuple selects its constant axis, plane index, U axis and V axis.
const faces: [number, number, number, number][] = [
  [0, 3, 1, 2], [0, 0, 2, 1], [1, 3, 2, 0],
  [1, 0, 0, 2], [2, 3, 0, 1], [2, 0, 1, 0],
];
const indices: Record<Side, number[]> = {
  u0: [0, 4, 8, 12], u1: [3, 7, 11, 15],
  v0: [0, 1, 2, 3], v1: [12, 13, 14, 15],
};
const controls = new Map<string, Point>();
const patches: Patch[] = [];
const edges = new Map<string, {ordered: string[]; edge: Edge}>();

for (const [k, [axis, plane, u, v]] of faces.entries()) {
  const id = 'face-' + k;
  const reverseChart = k === 1;
  const net = Array.from({length: 16}, (_, j) => {
    const p: Point = [0, 0, 0];
    p[axis] = plane;
    p[u] = j % 4;
    p[v] = reverseChart ? 3 - Math.floor(j / 4) : Math.floor(j / 4);
    const key = 'c-' + p.join('');
    const q = p.map(x => (x - 1.5) / 1.5) as Point;
    // Bulge the interior; the offset vanishes on every boundary.
    const offset = 0.22 * (1 - q[u] ** 2) * (1 - q[v] ** 2);
    const world = q.map((x, i) => i === axis ? x + Math.sign(x) * offset : x) as Point;
    controls.set(key, world);
    return key;
  });
  patches.push({
    id, controls: net, orientation: reverseChart ? 'vu' : 'uv',
    materialId: 'face-material-' + k,
  });
  for (const side of Object.keys(indices) as Side[]) {
    const order = indices[side].map(i => net[i]);
    const key = [...order].sort().join('/');
    const existing = edges.get(key);
    if (existing) {
      existing.edge.sides.push({
        patchId: id, side, reversed: order[0] !== existing.ordered[0],
      });
    } else {
      edges.set(key, {
        ordered: order,
        edge: {
          id: 'edge-' + edges.size, continuity: 'crease',
          sides: [{patchId: id, side, reversed: false}],
        },
      });
    }
  }
}

const colors = [
  [.12, .7, .32, 1], [.15, .33, .8, 1], [.75, .58, .1, 1],
  [.6, .15, .3, 1], [.12, .65, .7, 1], [.6, .3, .75, 1],
];
const asset = {
  format: 'bezier-runtime',
  version: 1,
  scene: {
    id: 'closed-proof',
    revision: 0,
    coordinateSystem: 'rh-y-up-xz',
    metersPerUnit: 1,
    dependencies: [],
    layers: [{id: 'objects', name: 'Objects', enabled: true}],
    materials: colors.map((baseColor, i) => ({
      id: 'face-material-' + i, name: 'Face ' + i, baseColor,
      roughness: .85, metallic: 0,
    })),
    objects: [{
      id: 'shell',
      name: 'Curved closed shell',
      geometry: {
        kind: 'bicubic-xyz', topologyVersion: 1, classification: 'closed',
        controls: [...controls].map(([id, position]) => ({id, position})),
        patches,
        edges: [...edges.values()].map(e => e.edge),
      },
    }],
    instances: [
      {
        id: 'main-shell', objectId: 'shell', layerId: 'objects',
        transform: {basis: [1, 0, 0, 0, 1, 0, 0, 0, 1], translation: [0, 0, 0]},
      },
      {
        id: 'mirror-shell', objectId: 'shell', layerId: 'objects',
        transform: {basis: [-.65, .12, 0, 0, .8, 0, .25, 0, .65], translation: [2.5, -.25, -.8]},
      },
    ],
    water: [],
  },
};
writeFileSync(join(project, 'shell.json'), JSON.stringify(asset, null, 2) + '\n');
execFileSync(engine, ['--headless', '--path', project, '--import', '--quit'], {
  stdio: 'inherit', timeout: 120000,
});
execFileSync(engine, [
  '--path', project, '--rendering-method', 'forward_plus',
  '--rendering-driver', 'vulkan', '--audio-driver', 'Dummy',
  '--quit-after', '1200', '--', '--evidence=' + out,
], {stdio: 'inherit', timeout: 120000});
const evidence = JSON.parse(readFileSync(join(out, 'report.json'), 'utf8'));
assert.deepEqual(evidence.failures, []);
