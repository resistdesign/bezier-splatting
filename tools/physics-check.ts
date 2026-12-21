import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const root = join(import.meta.dirname, '..');
const [binary, destination, mode] = process.argv.slice(2);
assert(binary && destination && (!mode || mode === 'render'), 'Usage: physics:check GODOT NEW_OUTPUT [render]');
const engine = resolve(binary);
const out = resolve(destination);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(out);
const project = join(out, 'project');
cpSync(join(root, 'tests/physics'), project, {recursive: true});
cpSync(join(root, 'addons/bezier_splatting'), join(project, 'addons/bezier_splatting'), {recursive: true});

function nativeRun(name: string, args: string[]): void {
  const run = spawnSync(engine, args, {encoding: 'utf8', timeout: 120_000, maxBuffer: 6 * 1024 * 1024});
  const log = (run.stdout ?? '') + (run.stderr ?? '');
  writeFileSync(join(out, name + '.log'), log);
  assert(!run.error, run.error?.message);
  assert.equal(run.status, 0, log);
  assert.doesNotMatch(log, /^(?:SCRIPT |USER )?ERROR:/m);
}

nativeRun('import', ['--headless', '--path', project, '--import', '--quit']);
nativeRun('physics', [
  ...(mode === 'render' ? ['--rendering-method', 'gl_compatibility', '--audio-driver', 'Dummy'] : ['--headless']),
  '--path', project, '--script', 'res://check.gd', '--', out,
]);
assert.deepEqual(JSON.parse(readFileSync(join(out, 'report.json'), 'utf8')).failures, []);
