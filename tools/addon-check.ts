import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {cpSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync} from 'node:fs';
import {join, relative, resolve, sep} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const root = join(import.meta.dirname, '..');
const [binary, staged, destination, frozen] = process.argv.slice(2);
assert(binary && staged && destination && (!frozen || frozen === 'frozen'),
  'Usage: addon:check GODOT STAGED_CHECKS NEW_OUTPUT [frozen]');
const engine = resolve(binary);
assert.equal(execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim(), pins.godot.version);
const out = resolve(destination);
mkdirSync(out);

function run(project: string, log: string, args: string[], expectedError?: RegExp): string {
  const result = spawnSync(engine, ['--headless', '--path', project, ...args], {
    encoding: 'utf8', timeout: 150_000, maxBuffer: 4 * 1024 * 1024,
  });
  const output = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(join(out, log + '.log'), output);
  assert(!result.error, result.error?.message);
  if (expectedError) {
    assert.match(output, expectedError, output);
    assert.doesNotMatch(output, /SCRIPT ERROR:/, output);
  } else {
    assert.equal(result.status, 0, output);
    assert.doesNotMatch(output, /^(?:SCRIPT |USER )?ERROR:/m, output);
  }
  console.log('PASS ' + log);
  return output;
}

function copyProject(name: string, source: string): string {
  const project = join(out, name);
  cpSync(source, project, {
    recursive: true,
    filter: path => !relative(source, path).split(sep).includes('.godot'),
  });
  cpSync(join(root, 'tests/addon'), join(project, 'fixtures'), {recursive: true});
  return project;
}

const sample = join(root, 'docs/asset-format/samples');
const document = JSON.parse(readFileSync(join(sample, 'courtyard.document.json'), 'utf8'));
document.scene.metersPerUnit = 0.25;
document.scene.instances[0].transform = {basis: [0,0,1, 0,2,0, -1,0,0], translation: [4,2,-4]};
const runtime = readFileSync(join(sample, 'courtyard.runtime.json'), 'utf8');
const legacy = {
  format: 'bezier-terrain-v1', worldSize: 4, patchSize: 4, origin: [0, 0], waterLevel: 0.15,
  coefficientOrder: 'row-major: z rows, x columns; 16 Bernstein control heights per patch',
  settings: {preset: 'lake', seed: 312, relief: 1, scale: 1, detail: .4, grid: 1, size: 4},
  patches: [{origin: [0, 0], heights: [1.0000000000000002, 5e-324, ...Array<number>(14).fill(-.25)]}],
};
function writeAsset(project: string, name: string, value: unknown): void {
  writeFileSync(join(project, 'fixtures', name), JSON.stringify(value) + '\n');
}

function rewriteSource(file: string, text: string): void {
  // Godot's filesystem scan compares timestamps at one-second resolution.
  const next = Math.max(Math.floor(Date.now() / 1000), Math.floor(statSync(file).mtimeMs / 1000) + 1);
  writeFileSync(file, text);
  utimesSync(file, next, next);
}

const game = copyProject('game', resolve(staged, 'example'));
const gameConfig = join(game, 'project.godot');
const baseConfig = readFileSync(gameConfig, 'utf8');
const enable = '\n[editor_plugins]\nenabled=PackedStringArray("res://addons/bezier_splatting/plugin.cfg")\n';
writeAsset(game, 'legacy.bterrain', legacy);
writeAsset(game, 'courtyard.bterrain', document);
writeFileSync(join(game, 'fixtures/runtime.bterrain'), runtime);
run(game, 'adapter-disabled', ['--import']);
assert(!existsSync(join(game, 'fixtures/legacy.bterrain.import')), 'Disabled adapter must leave source unregistered');

const fixtureDir = join(game, 'fixtures');
writeFileSync(gameConfig, baseConfig + enable);
writeFileSync(join(fixtureDir, 'corrupt.json'), '{ invalid');
writeAsset(game, 'future.json', {...document, version: 999});
writeFileSync(join(fixtureDir, 'oversize.json'), Buffer.alloc(16 * 1024 * 1024 + 1, 32));
const xyz = structuredClone(document);
xyz.scene.objects.shift();
xyz.scene.instances.shift();
xyz.scene.water = [];
delete xyz.scene.derived;
writeAsset(game, 'xyz-only.json', xyz);
const multi = structuredClone(document);
multi.scene.objects.push({...structuredClone(multi.scene.objects[0]), id: 'plateau-two'});
writeAsset(game, 'multi.json', multi);
const large = {...legacy, worldSize: 384, patchSize: 4,
  settings: {...legacy.settings, grid: 96, size: 384},
  patches: Array.from({length: 96 * 96}, (_, index) => ({
    origin: [4 * (index % 96), 4 * Math.floor(index / 96)], heights: Array<number>(16).fill(.25),
  })),
};
if (frozen) {
  const archive = join(out, 'goldens');
  execFileSync(process.execPath, [join(root, 'experiments/goldens/run.ts'), 'fixtures', archive],
    {stdio: 'inherit', timeout: 120_000});
  cpSync(join(archive, 'large-world.json'), join(fixtureDir, 'large.json'));
  cpSync(join(archive, 'original-basin.json'), join(fixtureDir, 'original-basin.bterrain'));
} else {
  writeAsset(game, 'large.json', large);
}
run(game, 'native-import', ['--import']);
const checkArgs = ['--script', 'res://fixtures/check.gd', '--'];
const prepared = run(game, 'prepare', [...checkArgs, 'prepare']);
assert.match(prepared, /PASS addon prepare/);
const metrics = prepared.match(/^IMPORT_METRICS (.+)$/m);
assert(metrics, 'Missing worker timing evidence');
run(game, 'scene-reopen', [...checkArgs, 'reopen', '0']);

const sidecar = join(fixtureDir, 'courtyard.bterrain.import');
const importSettings = readFileSync(sidecar, 'utf8');
assert(importSettings.includes('terrain_object_id=""'));
writeFileSync(sidecar, importSettings.replace('terrain_object_id=""', 'terrain_object_id="plateau"'));
const importedPath = importSettings.match(/^path="res:\/\/(.+\.res)"$/m);
assert(importedPath);
const importedFile = join(game, importedPath[1]);
const sourceFile = join(fixtureDir, 'courtyard.bterrain');
const sceneBefore = readFileSync(join(game, 'terrain-scene.tscn'));
document.scene.objects[0].geometry.patches[0].heights[5] = 0.12500000000000003;
document.scene.revision += 1;
rewriteSource(sourceFile, JSON.stringify(document) + '\n');
run(game, 'valid-reimport', ['--import']);
assert.match(readFileSync(sidecar, 'utf8'), /terrain_object_id="plateau"/);
run(game, 'reimport-reopen', [...checkArgs, 'reopen', '0.12500000000000003']);
assert.deepEqual(readFileSync(join(game, 'terrain-scene.tscn')), sceneBefore);

const acceptedBytes = readFileSync(importedFile);
rewriteSource(sourceFile, '{ malformed');
run(game, 'invalid-reimport', ['--import'], /courtyard\.bterrain: json .*Expected/);
assert.deepEqual(readFileSync(importedFile), acceptedBytes, 'A rejected reimport replaced the last valid cached resource');
assert.deepEqual(readFileSync(join(game, 'terrain-scene.tscn')), sceneBefore);
assert.match(readFileSync(sidecar, 'utf8'), /terrain_object_id="plateau"/);
rewriteSource(sourceFile, JSON.stringify(document) + '\n');
const retryPlugin = '"res://fixtures/editor_retry/plugin.cfg"';
writeFileSync(gameConfig, baseConfig + enable.replace('")', '", ' + retryPlugin + ')'));
assert.match(run(game, 'restored-reimport', ['--editor', '--quit-after', '1200']), /PASS explicit editor reimport/);
run(game, 'restored-reopen', [...checkArgs, 'reopen', '0.12500000000000003']);
const largeEditorSource = join(fixtureDir, 'large.bterrain');
cpSync(join(fixtureDir, 'large.json'), largeEditorSource);
writeFileSync(gameConfig, baseConfig + enable);
run(game, 'large-editor-deferral', ['--import'], /large\.bterrain: large terrain requires the asynchronous terrain import API/);
rmSync(largeEditorSource);
rmSync(largeEditorSource + '.import');

const modeler = copyProject('modeler', resolve(staged, 'modeler'));
writeAsset(modeler, 'courtyard.bterrain', document);
const modelerConfig = join(modeler, 'project.godot');
writeFileSync(modelerConfig, readFileSync(modelerConfig, 'utf8') + enable);
run(modeler, 'modeler-import', ['--import']);
assert.match(run(modeler, 'modeler-scene', [...checkArgs, 'modeler']), /PASS addon modeler/);

for (const input of ['corrupt.json', 'future.json', 'oversize.json', 'xyz-only.json', 'multi.json',
  'large.json', 'check.gd', 'worker-snapshot.res']) {
  rmSync(join(fixtureDir, input));
}
rmSync(join(fixtureDir, 'editor_retry'), {recursive: true});
const exportConfig = baseConfig.replace(
  'res://addons/bezier_splatting/preview/terrain.tscn', 'res://terrain-scene.tscn',
);
writeFileSync(gameConfig, exportConfig);
assert.match(run(game, 'game-without-adapter', ['--quit-after', '120', '--', '--addon-package-smoke']),
  /PASS exported scene restored exact terrain resource controls/);
// Godot's export editor needs the importer to enumerate the remapped resources.
writeFileSync(gameConfig, exportConfig + enable);
writeFileSync(join(out, 'report.json'), JSON.stringify({
  engine: pins.godot.version, legacyFixture: frozen ? 'frozen large-world' : 'synthetic 96×96',
  worker: JSON.parse(metrics[1]),
  checks: ['canonical imports and coefficient bytes', 'scene save and reopen', 'unit transform',
    'valid and rejected reimport', 'resource release and invalidation', 'adapter disable', 'standalone host'],
}, null, 2) + '\n');
