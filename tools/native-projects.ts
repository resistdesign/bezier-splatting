import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {
  closeSync, cpSync, createReadStream, existsSync, mkdirSync, openSync, readFileSync,
  renameSync, rmSync, writeFileSync,
} from 'node:fs';
import {basename, join, relative, resolve, sep} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const root = join(import.meta.dirname, '..');
const addon = 'addons/bezier_splatting';
const sdkName = 'estragon-0.1.0-beta.70.zip';
const templateName = 'Godot_v4.7-stable_export_templates.tpz';
const godotDownload = pins.godot.release.replace('/tag/', '/download/') + '/';
const sdkDownload = pins.estragon.release.replace('/tag/', '/download/') + '/';
const targets = {
  darwin: {
    archive: 'Godot_v4.7-stable_macos.universal.zip',
    sha256: pins.godot.macOSArchiveSha256,
    executable: 'Godot.app/Contents/MacOS/Godot',
    platform: 'macOS', template: 'macos.zip', extension: '.app',
  },
  linux: {
    archive: 'Godot_v4.7-stable_linux.x86_64.zip',
    sha256: pins.godot.linuxX64ArchiveSha256,
    executable: 'Godot_v4.7-stable_linux.x86_64',
    platform: 'Linux', template: 'linux_debug.x86_64', extension: '.x86_64',
  },
  win32: {
    archive: 'Godot_v4.7-stable_win64.exe.zip',
    sha256: pins.godot.windowsX64ArchiveSha256,
    executable: 'Godot_v4.7-stable_win64_console.exe',
    platform: 'Windows Desktop', template: 'windows_debug_x86_64.exe', extension: '.exe',
  },
};
type Host = keyof typeof targets;

async function verify(file: string, digest: string): Promise<void> {
  const hash = createHash('sha256');
  for await (const block of createReadStream(file)) hash.update(block);
  assert.equal(hash.digest('hex'), digest, 'SHA-256 mismatch for ' + file);
}

function run(executable: string, args: string[], log: string): string {
  const result = spawnSync(executable, args, {
    cwd: root, encoding: 'utf8', timeout: 180_000, maxBuffer: 16 * 1024 * 1024,
  });
  const output = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(log, output);
  if (result.error || result.status !== 0 || /^(?:SCRIPT |USER )?ERROR:/m.test(output)) {
    process.stderr.write(output);
    throw Error(`${basename(executable)} failed (${result.error?.message ?? result.status ?? result.signal}). See ${log}`);
  }
  console.log('PASS ' + relative(process.cwd(), log));
  return output;
}

function copy(source: string, destination: string): void {
  cpSync(source, destination, {
    recursive: true,
    filter: file => !relative(source, file).split(sep)
      .some(part => ['.godot', '.DS_Store', 'addons', 'generated'].includes(part)),
  });
}

async function stage(engine: string, project: string, sdk?: string): Promise<void> {
  if (sdk) await verify(sdk, pins.estragon.archiveSha256);
  mkdirSync(project);
  copy(join(root, sdk ? 'apps/modeler' : 'examples/terrain'), project);
  copy(join(root, addon), join(project, addon));
  copy(join(root, 'tests/performance'), join(project, 'performance'));
  const shell = ['--headless', '--path', project];
  const importProject = (log: string) => run(engine,
    [...shell, '--import', '--recovery-mode'], join(project, log));
  if (sdk) {
    run('unzip', ['-q', sdk, '-d', project], join(project, 'sdk.log'));
    const scene = join(project, 'workbench/workbench.tscn');
    const held = join(project, 'workbench/workbench.tscn.pending');
    const config = join(project, 'project.godot');
    const settings = readFileSync(config, 'utf8');
    // The main scene references generated GDScript. Register the SDK before compiling it.
    renameSync(scene, held);
    writeFileSync(config, settings.replace(/^run\/main_scene=.*\n/m, ''));
    importProject('sdk-import.log');
    run(engine, [...shell, '--script', 'res://workbench/compile.gd'], join(project, 'gogo.log'));
    renameSync(held, scene);
    writeFileSync(config, settings);
  }
  importProject('import.log');
  if (sdk) {
    const workbenchProof = join(project, 'workbench-proof');
    mkdirSync(workbenchProof);
    run(engine, [...shell, '--script', 'res://workbench/smoke.gd', '--', '--output', workbenchProof],
      join(project, 'workbench-smoke.log'));
    const proof = run(engine, [...shell, '--script', 'res://document/check.gd', '--quit-after', '1200', '--',
      join(project, 'document-proof'), join(root, 'docs/asset-format/samples/courtyard.document.json')],
    join(project, 'document-check.log'));
    assert.match(proof, /PASS document transactions/);
    const controlProof = join(project, 'control-net-proof');
    mkdirSync(controlProof);
    const controls = run(engine, [...shell, '--', '--control-net-proof', controlProof],
      join(project, 'control-net-check.log'));
    assert.match(controls, /PASS terrain control net/);
  } else {
    const output = run(engine, [...shell, '--quit-after', '120', '--', '--smoke'], join(project, 'smoke.log'));
    assert.match(output, /PASS shared terrain startup/);
    assert(!existsSync(join(project, 'addons/estragon')), 'Example ships the shared addon only');
  }
}

async function fetchToolchain(cache: string, withTemplates: boolean): Promise<void> {
  assert(process.platform in targets, 'Use the pinned release downloads for this host');
  assert(process.platform === 'darwin' || process.arch === 'x64', 'The pinned native runner uses x86-64');
  const target = targets[process.platform as Host];
  mkdirSync(cache);
  async function download(url: string, file: string, digest: string): Promise<string> {
    const path = join(cache, file);
    run('curl', ['--fail', '--location', '--retry', '2', '--output', path, url + file], join(cache, file + '.log'));
    await verify(path, digest);
    return path;
  }
  const archive = await download(godotDownload, target.archive, target.sha256);
  await download(sdkDownload, sdkName, pins.estragon.archiveSha256);
  if (withTemplates) await download(godotDownload, templateName, pins.godot.exportTemplatesSha256);
  run('unzip', ['-q', archive, '-d', cache], join(cache, 'unpack.log'));
  console.log(join(cache, target.executable));
}

async function exportProject(engine: string, project: string, archive: string, destination: string): Promise<void> {
  assert(process.platform in targets, 'Select a supported desktop host');
  assert(process.platform === 'darwin' || process.arch === 'x64', 'The local export targets x86-64');
  const target = targets[process.platform as Host];
  await verify(archive, pins.godot.exportTemplatesSha256);
  mkdirSync(destination);
  const temp = join(destination, target.template);
  const output = openSync(temp, 'wx');
  try {
    const result = spawnSync('unzip', ['-p', archive, 'templates/' + target.template], {stdio: ['ignore', output, 'inherit']});
    assert.equal(result.status, 0, 'Cannot unpack pinned export template');
  } finally {
    closeSync(output);
  }
  const modeler = existsSync(join(project, 'workbench/generated/Workbench.gd'));
  const name = modeler ? 'BezierModeler' : 'BezierTerrain';
  const preset = join(project, 'export_presets.cfg');
  const license = modeler ? ',addons/estragon/LICENSE,fixtures/*.json' : '';
  const platformOptions = process.platform === 'darwin'
    ? `application/bundle_identifier="games.papercraft.${name.toLowerCase()}"
binary_format/architecture="universal"
codesign/codesign=3
codesign/identity="-"
notarization/notarization=0`
    : 'binary_format/architecture="x86_64"';
  writeFileSync(preset, `[preset.0]
name="Local debug"
platform="${target.platform}"
runnable=true
export_filter="all_resources"
include_filter="addons/bezier_splatting/contract/*.json,addons/bezier_splatting/preview/fixtures/*.json,performance/*.json${license}"
exclude_filter="addons/estragon/editor/*,addons/bezier_splatting/editor/*,addons/bezier_splatting/plugin.cfg,workbench/compile.gd,workbench/smoke.gd,*.log"

[preset.0.options]
custom_template/debug=${JSON.stringify(temp)}
${platformOptions}
`, {flag: 'wx'});
  try {
    run(engine, ['--headless', '--path', project, '--export-debug', 'Local debug',
      join(destination, name + target.extension)], join(destination, 'export.log'));
    if (process.platform === 'darwin') {
      run('codesign', ['--verify', '--deep', '--strict', join(destination, name + target.extension)],
        join(destination, 'codesign.log'));
    }
  } finally {
    rmSync(preset);
    rmSync(temp);
  }
}

const [command, binary, first, second, third] = process.argv.slice(2);
assert(command && binary, 'Usage: native:projects fetch NEW_CACHE [templates] | stage GODOT NEW_PROJECT [SDK_ZIP] | check GODOT SDK_ZIP NEW_OUTPUT | export GODOT PROJECT TEMPLATES_TPZ NEW_OUTPUT');
if (command === 'fetch') {
  assert(!first || first === 'templates');
  await fetchToolchain(resolve(binary), first === 'templates');
} else {
  const engine = resolve(binary);
  const version = spawnSync(engine, ['--version'], {encoding: 'utf8', timeout: 10_000});
  assert.equal(version.status, 0, 'Cannot run pinned Godot');
  assert.equal(version.stdout.trim(), pins.godot.version);
  if (process.platform === 'darwin') await verify(engine, pins.godot.macOSExecutableSha256);
  if (command === 'stage') {
    assert(first);
    await stage(engine, resolve(first), second ? resolve(second) : undefined);
  } else if (command === 'check') {
    assert(first && second);
    const out = resolve(second);
    mkdirSync(out);
    for (const [script, label] of [['asset-format.ts', 'schema'], ['geometry-check.ts', 'geometry']]) {
      run(process.execPath, [join(root, 'tools', script), engine, join(out, label), 'core'],
        join(out, label + '.log'));
    }
    await stage(engine, join(out, 'example'));
    await stage(engine, join(out, 'modeler'), resolve(first));
    const controls = join(out, 'modeler', 'control-net-proof');
    const roundTrip = run(engine, ['--headless', '--path', join(out, 'example'), '--script',
      'res://performance/control_roundtrip.gd', '--', '--scene', join(controls, 'edited.runtime.json'),
      join(controls, 'report.json')], join(out, 'control-net-roundtrip.log'));
    assert.match(roundTrip, /PASS addon-only terrain edit round trip/);
  } else {
    assert(command === 'export' && first && second && third);
    await exportProject(engine, resolve(first), resolve(second), resolve(third));
  }
}
