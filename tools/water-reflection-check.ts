import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const [binary, destination, mode, backend] = process.argv.slice(2);
assert(binary && destination && (!mode || mode === 'render') && (!backend || (mode === 'render' && ['forward_plus', 'mobile', 'gl_compatibility'].includes(backend))), 'Usage: water:reflection-check GODOT NEW_OUTPUT [render [BACKEND]]');
const engine = resolve(binary);
const out = resolve(destination);
const project = join(out, 'project');
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
mkdirSync(out);
cpSync(join(import.meta.dirname, '../tests/water-reflection'), project, {recursive: true});
cpSync(join(import.meta.dirname, '../addons/bezier_splatting'), join(project, 'addons/bezier_splatting'), {recursive: true});

function run(name: string, args: string[]): void {
  const result = spawnSync(engine, ['--path', project, ...args], {
    encoding: 'utf8', timeout: 120_000, maxBuffer: 6 * 1024 * 1024,
  });
  const log = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(join(out, name + '.log'), log);
  assert.ifError(result.error);
  assert.equal(result.status, 0, log);
  assert.doesNotMatch(log, /^(?:SCRIPT |USER |SHADER )?ERROR:/m);
  assert.doesNotMatch(log, /leaked at exit|still in use at exit|RID allocations? (?:of type .* )?leaked/i);
}

run('import', ['--headless', '--import', '--quit']);
run('reflection', [
  ...(mode ? ['--audio-driver', 'Dummy'] : ['--headless']),
  ...(backend ? ['--rendering-method', backend, '--rendering-driver', backend === 'gl_compatibility' ? 'opengl3' : 'vulkan'] : []),
  '--', out,
]);
assert.deepEqual(JSON.parse(readFileSync(join(out, 'report.json'), 'utf8')).failures, []);
