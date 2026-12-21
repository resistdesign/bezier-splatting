import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import scenes from '../experiments/goldens/scenes.json' with {type: 'json'};
import expected from '../docs/goldens/fixtures.json' with {type: 'json'};
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};
import {runSource, root} from '../experiments/goldens/source.ts';
import type {Framebuffer, Payload, RenderControls, Scene} from '../experiments/goldens/types.ts';

const [binary, destination] = process.argv.slice(2);
assert(binary && destination, 'Usage: landscape:check GODOT NEW_OUTPUT');
const engine = resolve(binary);
const out = resolve(destination);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(out);
const project = join(out, 'project');
cpSync(join(root, 'tests/landscape'), project, {recursive: true});
cpSync(join(root, 'addons'), join(project, 'addons'), {recursive: true});

const goldenOut = join(out, 'legacy');
execFileSync(process.execPath, [join(root, 'experiments/goldens/run.ts'), 'fixtures', goldenOut], {
  stdio: 'inherit', timeout: 120_000,
});
const goldenScenes = scenes.scenes as unknown as Scene[];
const reference = goldenScenes[1];
const {mode} = scenes.renderControls;
assert(mode === 'adaptive' || mode === 'mesh');
const controls: RenderControls = {...scenes.renderControls, mode};
const otherScenes: Scene[] = [
  ...['hills', 'river', 'islands'].map(preset => ({
    ...reference, name: preset, exportVersion: 'v9' as const,
    terrain: {...reference.terrain, preset, seed: 4294967295, grid: 6, scale: 0.65, relief: 1.35, detail: 0.9},
  })),
  {
    ...reference, name: 'island-cells', exportVersion: 'v9',
    terrain: {...reference.terrain, preset: 'islands', seed: 0, grid: 12, size: 48},
  },
];
const fixtures = [...goldenScenes, ...otherScenes].map(scene => {
  const exported = goldenScenes.includes(scene)
    ? readFileSync(join(goldenOut, scene.name + '.json'), 'utf8')
    : runSource(scene, controls, scenes.framebuffer as unknown as Framebuffer, 'v9').exported;
  const payload = JSON.parse(exported) as Payload;
  return {name: scene.name, options: scene.terrain, origin: payload.origin, step: payload.patchSize,
    heights: payload.patches.map(patch => patch.heights),
    probes: expected[scene.name as keyof typeof expected]?.samples ?? []};
});
const input = join(out, 'fixtures.json');
writeFileSync(input, JSON.stringify(fixtures));
const report = join(out, 'report.json');
const replay = join(out, 'replay.json');
for (const [output, mode] of [[report, 'acceptance'], [replay, 'replay']]) {
  execFileSync(engine, ['--headless', '--path', project, '--script', 'res://check.gd',
    '--', input, output, mode], {stdio: 'inherit', timeout: 120_000});
}
const first = JSON.parse(readFileSync(report, 'utf8'));
const second = JSON.parse(readFileSync(replay, 'utf8'));
assert.deepEqual(first.failures, []);
assert.deepEqual(second.failures, []);
assert.equal(first.matrix.cases, 30);
assert.equal(first.transactions.outcome, 'checked');
assert.equal(first.settings, 'all seven settings and invalid ranges checked');
assert(first.large_roundtrip.encoded_bytes > 0);
for (const fixture of fixtures) assert(first[fixture.name]?.generation, fixture.name);
assert.deepEqual(first.digests, second.digests, 'same coefficients across independent Godot processes');
first.independent_process_replay = {fixtures: Object.keys(second.digests).length, matched: true};
writeFileSync(report, JSON.stringify(first, null, 2) + '\n');
