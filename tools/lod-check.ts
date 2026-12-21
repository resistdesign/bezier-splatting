import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const root = join(import.meta.dirname, '..');
const [binary, destination, mode] = process.argv.slice(2);
assert(binary && destination && (!mode || mode === 'core'), 'Usage: lod:check GODOT NEW_OUTPUT [core]');
const engine = resolve(binary);
const out = resolve(destination);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(out);
const project = join(out, 'project');
cpSync(join(root, 'tests/lod'), project, {recursive: true});
cpSync(join(root, 'addons'), join(project, 'addons'), {recursive: true});

const checks: [string, string[]][] = [
  ['import', ['--headless', '--path', project, '--import', '--quit']],
  ['planner', ['--headless', '--path', project, '--script', 'res://planner_check.gd', '--', join(out, 'planner.json')]],
];
if (mode !== 'core') {
  checks.push(['render', ['--path', project, '--rendering-method', 'forward_plus', '--rendering-driver', 'vulkan',
    '--audio-driver', 'Dummy', '--script', 'res://check.gd', '--', out]]);
}

for (const [name, args] of checks) {
  const result = spawnSync(engine, args, {encoding: 'utf8', timeout: 180_000, maxBuffer: 16 * 1024 * 1024});
  const log = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(join(out, name + '.log'), log);
  assert(!result.error, result.error?.message);
  assert.equal(result.status, 0, log);
  assert.doesNotMatch(log, /^(?:SCRIPT |USER )?ERROR:/m);
}

assert.deepEqual(JSON.parse(readFileSync(join(out, 'planner.json'), 'utf8')).failures, []);
if (mode !== 'core') {
  assert.deepEqual(JSON.parse(readFileSync(join(out, 'report.json'), 'utf8')).failures, []);
}
