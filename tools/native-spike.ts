import {createHash} from 'node:crypto';
import {execFileSync, spawnSync} from 'node:child_process';
import {
  closeSync, cpSync, createReadStream, existsSync, mkdirSync, mkdtempSync, openSync,
  readFileSync, readdirSync, rmSync, writeFileSync,
} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, relative, resolve} from 'node:path';
import pins from '../spikes/native-rendering/toolchain.json' with {type: 'json'};

const source = join(import.meta.dirname, '../spikes/native-rendering');

async function checkSha256(file: string, expected: string): Promise<void> {
  const hash = createHash('sha256');
  for await (const block of createReadStream(file)) hash.update(block);
  if (hash.digest('hex') !== expected) throw Error('Archive or executable checksum mismatch: ' + file);
}

function godot(engine: string, args: string[], log: string): string {
  const result = spawnSync(engine, args, {encoding: 'utf8', timeout: 120_000, maxBuffer: 8 * 1024 * 1024});
  const output = (result.stdout ?? '') + (result.stderr ?? '');
  writeFileSync(log, output);
  if (result.error || result.status !== 0 || /^(?:SCRIPT |USER )?ERROR:/m.test(output)) {
    throw Error(`Godot failed (${result.error?.message ?? result.status ?? result.signal}). See ${log}`);
  }
  return output;
}

async function build(engine: string, sdk: string, destination: string): Promise<void> {
  await checkSha256(sdk, pins.estragon.archiveSha256);
  mkdirSync(destination);
  cpSync(source, destination, {
    recursive: true,
    filter(path) {
      const parts = relative(source, path).split('/');
      return !parts.some(part => part === 'addons' || part === '.godot' || part === 'generated' || part === '.DS_Store');
    },
  });
  execFileSync('unzip', ['-q', sdk, '-d', destination]);
  const settings = join(destination, 'project.godot');
  const projectFile = readFileSync(settings, 'utf8');
  // Class registration and GLSL import precede Gogo compilation, so there is
  // no generated script to load as the main scene during the initial scan.
  const hostScene = join(destination, 'workbench/workbench.tscn');
  const scene = readFileSync(hostScene, 'utf8');
  rmSync(hostScene);
  writeFileSync(settings, projectFile.replace(/^run\/main_scene=.*\n/m, ''));
  godot(engine, ['--headless', '--path', destination, '--import', '--recovery-mode'], join(destination, 'import.log'));
  godot(engine, ['--headless', '--path', destination, '--script', 'res://checks/compile_workbench.gd'], join(destination, 'build.log'));
  writeFileSync(hostScene, scene);
  writeFileSync(settings, projectFile);
  godot(engine, ['--headless', '--path', destination, '--import', '--recovery-mode'], join(destination, 'ready.log'));
  console.log('Built native project at ' + destination);
}

function check(engine: string, project: string, destination: string, gpuIndex: string | undefined): void {
  if (gpuIndex !== undefined && !/^\d+$/.test(gpuIndex)) throw Error('GPU index must be an integer');
  mkdirSync(destination);
  const failures: unknown[] = [];
  for (const [renderer, driver] of [
    ['forward_plus', 'vulkan'], ['mobile', 'vulkan'], ['gl_compatibility', 'opengl3'],
  ]) {
    // The Compatibility driver has no per-process GPU selection flag.
    if (gpuIndex !== undefined && renderer === 'gl_compatibility') continue;
    for (const msaa of [1, 4]) {
      const name = `${renderer}-${msaa}x`;
      const target = join(destination, name);
      mkdirSync(target);
      const selection = gpuIndex === undefined ? [] : ['--gpu-index', gpuIndex];
      try {
        godot(engine, [
          '--audio-driver', 'Dummy', '--path', project, '--rendering-method', renderer,
          '--rendering-driver', driver, ...selection, '--quit-after', '480', '--',
          '--evidence=' + target, '--expect=' + renderer, '--msaa=' + msaa,
        ], join(target, 'run.log'));
        if (!existsSync(join(target, 'report.json'))) throw Error('Missing native evidence for ' + name);
        console.log(name + ' passed');
      } catch (error) {
        failures.push(error);
        console.error(name + ' failed. See ' + join(target, 'run.log'));
      }
    }
  }
  if (failures.length) throw new AggregateError(failures, 'One or more native render checks failed');
}

async function exportApp(engine: string, project: string, templateArchive: string, destination: string,
  platform: 'macOS' | 'Android', renderer: string | undefined,
): Promise<void> {
  await checkSha256(templateArchive, pins.godot.exportTemplatesSha256);
  const preset = join(project, 'export_presets.cfg');
  if (existsSync(preset)) throw Error('Export requires a staged project without an existing export preset');
  if (platform === 'Android' && renderer !== 'mobile' && renderer !== 'gl_compatibility') {
    throw Error('Choose mobile or gl_compatibility for the Android evidence export');
  }
  mkdirSync(destination);
  const temporary = mkdtempSync(join(tmpdir(), 'bezier-native-template-'));
  let presetWritten = false;
  try {
    const templateName = platform === 'macOS' ? 'macos.zip' : 'android_debug.apk';
    const template = join(temporary, templateName);
    const fd = openSync(template, 'wx');
    try {
      execFileSync('unzip', ['-p', templateArchive, 'templates/' + templateName], {stdio: ['ignore', fd, 'inherit']});
    } finally {
      closeSync(fd);
    }
    const sdkRuntime = join(project, 'addons/estragon/runtime');
    const runtimeFiles = readdirSync(sdkRuntime, {recursive: true, encoding: 'utf8'})
      .filter(file => /\.(gd|tres)$/.test(file))
      .map(file => 'res://addons/estragon/runtime/' + file.replaceAll('\\', '/'));
    const files = [
      'res://workbench/workbench.tscn', 'res://workbench/generated/Workbench.gd',
      'res://workbench/icon.png', 'res://rendering/terrain.tscn', 'res://rendering/terrain_demo.gd',
      'res://rendering/heightfield.gdshader', 'res://rendering/water_probe.gdshader',
      'res://checks/render_checks.gd', 'res://checks/depth_probe.gd', 'res://checks/sample_opaque.glsl',
      ...runtimeFiles,
    ].sort();
    let options = `binary_format/architecture="universal"
application/bundle_identifier="games.papercraft.beziersplatspike"
codesign/codesign=3
codesign/identity="-"
notarization/notarization=0`;
    if (platform === 'Android') {
      const keystore = join(temporary, 'spike.keystore');
      execFileSync('keytool', ['-genkeypair', '-noprompt', '-keystore', keystore, '-storepass', 'android',
        '-keypass', 'android', '-alias', 'spike', '-dname', 'CN=Local Bezier Spike', '-keyalg', 'RSA',
        '-keysize', '2048', '-validity', '7']);
      const driver = renderer === 'mobile' ? 'vulkan' : 'opengl3';
      options = `gradle_build/use_gradle_build=false
architectures/arm64-v8a=true
package/unique_name="games.papercraft.beziersplatspike"
keystore/debug=${JSON.stringify(keystore)}
keystore/debug_user="spike"
keystore/debug_password="android"
command_line/extra_args="--rendering-method ${renderer} --rendering-driver ${driver} --quit-after 480 -- --evidence=user://native-spike --expect=${renderer}"`;
    }
    const name = platform + ' spike';
    writeFileSync(preset, `[preset.0]
name=${JSON.stringify(name)}
platform=${JSON.stringify(platform)}
runnable=true
custom_features=${JSON.stringify(platform === 'macOS' ? 'spike_macos_export' : '')}
export_filter="resources"
export_files=PackedStringArray(${files.map(file => JSON.stringify(file)).join(', ')})
include_filter=""
exclude_filter=""

[preset.0.options]
custom_template/debug=${JSON.stringify(template)}
${options}
`, {flag: 'wx'});
    presetWritten = true;
    const exported = join(destination, platform === 'macOS' ? 'BezierSpike.app' : 'BezierSpike.apk');
    godot(engine, ['--headless', '--path', project, '--export-debug', name, exported],
      join(destination, 'export.log'));
    if (platform === 'macOS') execFileSync('codesign', ['--verify', '--deep', '--strict', exported]);
    console.log('Exported standalone app to ' + destination);
  } finally {
    if (presetWritten) rmSync(preset, {force: true});
    rmSync(temporary, {recursive: true, force: true});
  }
}

const [command, binary, first, second, third, fourth] = process.argv.slice(2);
const exporting = command === 'export-macos' || command === 'export-android';
if (!binary || !first || !second || (!exporting && command !== 'build' && command !== 'check')
    || (exporting && !third)) {
  throw Error('Usage: native:spike build GODOT SDK_ZIP NEW_PROJECT | check GODOT PROJECT NEW_EVIDENCE [GPU_INDEX] | export-macos GODOT PROJECT TEMPLATE_TPZ NEW_OUTPUT | export-android GODOT PROJECT TEMPLATE_TPZ NEW_OUTPUT RENDERER');
}
const engine = resolve(binary);
const version = execFileSync(engine, ['--version'], {encoding: 'utf8'}).trim();
if (version !== pins.godot.version) throw Error('Expected Godot ' + pins.godot.version + ', received ' + version);
if (process.platform === 'darwin') await checkSha256(engine, pins.godot.macOSExecutableSha256);
if (command === 'build') await build(engine, resolve(first), resolve(second));
if (command === 'check') check(engine, resolve(first), resolve(second), third);
if (exporting) await exportApp(engine, resolve(first), resolve(second), resolve(third),
  command === 'export-macos' ? 'macOS' : 'Android', fourth);
