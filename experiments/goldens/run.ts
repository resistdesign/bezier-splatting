import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import * as os from 'node:os';
import {browser, smokePrototypes} from './browser.ts';
import {verifyPrototypes, root} from './source.ts';
import {fixture, compareFixture} from './fixture.ts';
import {comparePng, writePng} from './png.ts';
import manifest from './scenes.json' with {type: 'json'};
import type {CaptureRequest} from './egl-replay.ts';
import type {CaptureMetrics, FixtureExpected, Framebuffer, RenderControls, Scene, Vec2, Vec3} from './types.ts';

function pair(values: number[]): Vec2 {
  assert(values.length === 2 && values.every(Number.isFinite), 'Invalid manifest coordinate pair');
  return [values[0], values[1]];
}
function triple(values: number[]): Vec3 {
  assert(values.length === 3 && values.every(Number.isFinite), 'Invalid manifest camera pivot');
  return [values[0], values[1], values[2]];
}
const framebuffer: Framebuffer = pair(manifest.framebuffer);
const {mode: baseMode} = manifest.renderControls;
assert(baseMode === 'adaptive' || baseMode === 'mesh', 'Invalid manifest render mode');
const renderControls: RenderControls = {...manifest.renderControls, mode: baseMode};
const scenes: Scene[] = manifest.scenes.map(scene => {
  const {exportVersion} = scene;
  assert(exportVersion === 'v8' || exportVersion === 'v9', 'Invalid terrain export version');
  return {...scene, exportVersion, probes: scene.probes.map(pair),
    camera: {...scene.camera, pivot: triple(scene.camera.pivot)}};
});
const references = join(root, 'docs/goldens');
const json = (file: string, data: unknown) => writeFileSync(file, JSON.stringify(data, null, 2) + '\n');
const sha256 = (bytes: Buffer) => createHash('sha256').update(bytes).digest('hex');

function nativeCapture(request: CaptureRequest): CaptureMetrics {
  const output = execFileSync(process.execPath, [
    join(import.meta.dirname, 'egl-replay.ts'), JSON.stringify(request),
  ], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit']});
  return JSON.parse(output) as CaptureMetrics;
}

function validateFrames(scene: Scene, controls: RenderControls, metrics: CaptureMetrics): void {
  assert.equal(metrics.stats.length, 5);
  assert.equal(metrics.orbit.length, scene.triangleComparison ? 5 : 0);
  for (const frame of [...metrics.stats, ...metrics.orbit]) {
    assert.deepEqual([frame.width, frame.height], framebuffer);
    assert.equal(frame.worldSize, scene.terrain.size);
    assert.equal(frame.patchCount, scene.terrain.grid ** 2);
    assert.equal(frame.mode, controls.mode === 'mesh' ? 1 : 4);
    assert.equal(frame.glError, 0);
    assert.equal(frame.config.quality, controls.quality);
    assert.deepEqual(Array.from(frame.cameraPivot), scene.camera.pivot);
    assert.equal(frame.cameraDistance, scene.camera.distance);
    assert(frame.drawCalls > 0 && frame.count > 0 && frame.visiblePatches > 0);
    assert.equal(frame.resolvedWater, controls.water);
    assert.equal(frame.reflectionRendered, controls.water && metrics.orbit.includes(frame));
  }
}

function capture(mode: 'browser' | 'egl', destination: string): void {
  const report = {host: {
    platform: os.platform(), release: os.release(), arch: os.arch(),
    cpu: os.cpus()[0]?.model, logicalCpuCount: os.cpus().length, node: process.version,
  }, captures: {} as Record<string, CaptureMetrics & {pngSha256: string}>};
  for (const scene of scenes) {
    const modes = scene.triangleComparison ? (['adaptive', 'mesh'] as const) : (['adaptive'] as const);
    for (const variant of modes) {
      const controls = {...renderControls, ...scene.renderOverrides, mode: variant};
      const name = scene.name + (variant === 'mesh' ? '-triangles' : '');
      const image = join(destination, name + '.png');
      let metrics: CaptureMetrics;
      if (mode === 'browser') {
        const result = browser(scene, controls, framebuffer, Boolean(scene.triangleComparison));
        metrics = result.metrics;
        writePng(image, framebuffer, result.rgba);
      } else metrics = nativeCapture({scene, controls, framebuffer, image});
      validateFrames(scene, controls, metrics);
      report.captures[name] = {...metrics, pngSha256: sha256(readFileSync(image))};
      console.log(name + ' ' + report.captures[name].pngSha256);
      json(join(destination, 'render-results.json'), report);
    }
  }
}

function verifyFixtures(destination: string): void {
  const expected = JSON.parse(readFileSync(join(references, 'fixtures.json'), 'utf8')) as Record<string, FixtureExpected>;
  const actual: Record<string, FixtureExpected> = {};
  for (const scene of scenes) {
    const controls = {...renderControls, ...scene.renderOverrides};
    const result = fixture(scene, controls, framebuffer);
    actual[scene.name] = result.expected;
    writeFileSync(join(destination, scene.name + '.json'), result.exported);
    compareFixture(result.expected, expected[scene.name]);
    console.log(scene.name + ' ' + result.expected.sha256);
  }
  json(join(destination, 'fixture-results.json'), actual);
}

function run(args: string[]): void {
  const [mode, output, second, option] = args;
  if (mode === 'compare' && output && second &&
    (!option || option === '--report-only' || option === '--exact') && args.length <= 4) {
    const {mean, fraction} = comparePng(output, second);
    console.log(`${output}: RGB mean absolute error ${mean.toFixed(4)}/255, ` +
      `pixels with any channel delta > 12: ${(fraction * 100).toFixed(3)}%`);
    if (!option && (mean > 1 || fraction > 0.02)) throw Error('Image exceeds the same-backend tolerance');
    if (option === '--exact' && mean !== 0) throw Error('Image pixels differ from the reference');
    return;
  }
  if (mode === 'smoke' && args.length === 1) {
    verifyPrototypes();
    smokePrototypes();
    return;
  }
  assert((mode === 'fixtures' || mode === 'browser' || mode === 'egl') && output && args.length === 2,
    'Use the golden Yarn commands with a destination directory, or golden:compare ACTUAL REFERENCE [--exact|--report-only]');
  const destination = resolve(output);
  mkdirSync(destination, {recursive: true});
  verifyPrototypes();
  if (mode === 'fixtures') verifyFixtures(destination);
  else capture(mode, destination);
}

try {
  run(process.argv.slice(2));
} catch (error) {
  console.error(error);
  process.exitCode = 1;
}
