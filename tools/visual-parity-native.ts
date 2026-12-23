import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const [binary, input, output, renderer = 'gl_compatibility', geometry, opticalMode] = process.argv.slice(2);
assert(binary && input && output && ['gl_compatibility', 'forward_plus', 'mobile'].includes(renderer) &&
  (!geometry || geometry === 'generated') && (!opticalMode || (renderer === 'forward_plus' && ['gpu-water', 'v9-port', 'v9-order'].includes(opticalMode))),
  'Usage: visual-parity-native GODOT FIXTURES NEW_OUTPUT [RENDERER [generated [gpu-water|v9-port|v9-order]]]');
const engine = resolve(binary);
const fixtures = resolve(input);
const destination = resolve(output);
const project = join(destination, 'project');
const captures = join(destination, 'captures');
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(destination);
mkdirSync(captures);
cpSync(join(import.meta.dirname, '../tests/visual-parity'), project, {recursive: true});
cpSync(join(import.meta.dirname, '../addons/bezier_splatting'), join(project, 'addons/bezier_splatting'), {recursive: true});
cpSync(join(import.meta.dirname, '../experiments/goldens/scenes.json'), join(project, 'scenes.json'));
for (const name of ['original-basin.json', 'seeded-lake.json']) {
  assert.deepEqual(readFileSync(join(project, 'addons/bezier_splatting/preview/fixtures', name)),
    readFileSync(join(fixtures, name)), name + ' differs from the source coefficient fixture');
}

function run(name: string, args: string[]): void {
  const result = spawnSync(engine, ['--path', project, ...args], {
    encoding: 'utf8', timeout: 180_000, maxBuffer: 8 * 1024 * 1024,
  });
  const log = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(join(destination, name + '.log'), log);
  assert.ifError(result.error);
  assert.equal(result.status, 0, log);
  assert.doesNotMatch(log, /^(?:SCRIPT |USER |SHADER )?ERROR:/m);
  assert.doesNotMatch(log, /leaked at exit|still in use at exit|RID allocations? (?:of type .* )?leaked/i);
}

run('import', ['--headless', '--import', '--quit']);
run('render', ['--audio-driver', 'Dummy', '--rendering-method', renderer,
  '--rendering-driver', renderer === 'gl_compatibility' ? 'opengl3' : 'vulkan',
  '--', fixtures, captures, ...(geometry ? [geometry] : []), ...(opticalMode ? [opticalMode] : [])]);
const report = JSON.parse(readFileSync(join(captures, 'report.json'), 'utf8'));
assert.equal(report.backend, renderer);
assert.deepEqual(report.failures, []);
