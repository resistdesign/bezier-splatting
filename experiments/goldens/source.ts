import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import * as vm from 'node:vm';
import {performance} from 'node:perf_hooks';
import {configure} from './drive.ts';
import pins from './prototypes.json' with {type: 'json'};
import {recordGL} from './gl-commands.ts';
import type {GLCommand} from './gl-commands.ts';
import type {Framebuffer, FrameStats, GoldenHooks, RenderControls, Scene, TerrainSampler, Version} from './types.ts';

export const root = join(import.meta.dirname, '../..');
const git = (...args: string[]) => execFileSync('git', args, {cwd: root, maxBuffer: 8 * 1024 * 1024});
const script = (html: string): string => html.split('<script>')[1].split('</script>')[0];

export function verifyPrototypes(): void {
  for (const file of [...Object.keys(pins.entryPoints), ...pins.preservedExperiments]) {
    const snapshot = git('show', pins.snapshot + ':' + file);
    assert.deepEqual(readFileSync(join(root, file)), snapshot, file + ' differs from the frozen snapshot');
    const pin = (pins.entryPoints as Record<string, string>)[file];
    if (pin) assert.deepEqual(git('show', pin + ':' + file), snapshot, file + ' pin differs');
    if (file.endsWith('.html')) new vm.Script(script(snapshot.toString()));
  }
}

export function instrument(version: Version): string {
  const file = pins.sources[version] as keyof typeof pins.entryPoints;
  const html = git('show', pins.entryPoints[file] + ':' + file).toString();
  const marker = 'schedule();\n}catch(e){fail(e)}';
  assert.equal(html.split(marker).length, 2);
  return html.replace(marker, `window.golden = {
    gl, frame, generate, config,
    setCamera(camera) {
      az = camera.azimuth; el = camera.elevation; dist = camera.distance;
      ${version === 'v9' ? 'pivot = [...camera.pivot];' : ''}
    },
  };
}catch(e){fail(e)}`);
}

type LabWindow = {golden: GoldenHooks; labTerrain: TerrainSampler; labStats: FrameStats};
type MockNode = {
  style: Record<string, string>; value: string; checked: boolean; textContent: string;
  clientWidth: number; clientHeight: number; getContext(): object;
  addEventListener(): void; onclick?(): void;
};

export function runSource(scene: Scene, controls: RenderControls, [width, height]: Framebuffer,
  version: Version, {commands, pointLimit = 32}: {commands?: GLCommand[]; pointLimit?: number} = {},
): {window: LabWindow; exported: string} {
  const gl = recordGL(commands, pointLimit);
  const nodes = new Map<string, MockNode>();
  const labWindow: Partial<LabWindow> = {};
  let exported: string | undefined;
  function getElementById(id: string): MockNode {
    const present = nodes.get(id);
    if (present) return present;
    const node = {style: {}, value: '', checked: false, textContent: '',
      clientWidth: width, clientHeight: height, getContext: () => gl, addEventListener() {}};
    nodes.set(id, node);
    return node;
  }
  const document = {
    getElementById,
    addEventListener() {},
    createElement: () => ({click() {}, remove() {}}),
    body: {appendChild() {}},
  };
  const context = vm.createContext({
    window: labWindow, document, console, Uint8Array, performance, devicePixelRatio: 1,
    setTimeout() {},
    Blob: class { constructor(parts: string[]) { exported = parts.join(''); } },
    URL: {createObjectURL() { return 'blob:fixture'; }},
    settings: [scene, controls, width, height, version],
  });
  // Set the scene before generate() so the initial height texture upload is canonical.
  vm.runInContext(`(${configure.toString()})(...settings)`, context);
  vm.runInContext(script(instrument(version)), context, {filename: pins.sources[version]});
  assert.ok(labWindow.golden && labWindow.labTerrain, getElementById('error').textContent);
  const exporter = getElementById('exportTerrain').onclick;
  assert(exporter, 'Pinned terrain exporter missing');
  exporter();
  assert(exported, 'Pinned terrain exporter produced no JSON');
  return {window: labWindow as LabWindow, exported};
}
