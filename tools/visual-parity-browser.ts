import assert from 'node:assert/strict';
import {mkdirSync, writeFileSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {browser} from '../experiments/goldens/browser.ts';
import {writePng} from '../experiments/goldens/png.ts';
import {verifyPrototypes} from '../experiments/goldens/source.ts';
import type {Framebuffer, RenderControls, Scene, Vec2, Vec3} from '../experiments/goldens/types.ts';
import manifest from '../experiments/goldens/scenes.json' with {type: 'json'};

const [, , output, selection, mode] = process.argv;
assert(output && (!mode || mode === 'path'), 'Usage: visual-parity-browser NEW_OUTPUT [SCENE [path]]');
verifyPrototypes();
const destination = resolve(output);
mkdirSync(destination);
const size: Framebuffer = [480, 320];
const report: Record<string, unknown> = {};
const base = manifest.renderControls as RenderControls;
const scenes = manifest.scenes.filter(scene => scene.name !== 'steep-seams' &&
  (!selection || selection === scene.name) && (mode !== 'path' || scene.name !== 'large-world'));
assert(scenes.length > 0, 'No matching World Explorer scene');

for (const entry of scenes) {
  const [x, y, z] = entry.camera.pivot;
  assert(entry.camera.pivot.length === 3 && (entry.exportVersion === 'v8' || entry.exportVersion === 'v9'));
  const pivot: Vec3 = [x, y, z];
  const probes = entry.probes.map((points): Vec2 => {
    assert(points.length === 2);
    return [points[0], points[1]];
  });
  const scene: Scene = {...entry, exportVersion: entry.exportVersion, camera: {...entry.camera, pivot}, probes};
  const close: Scene['camera'] = {
    azimuth: -0.8, elevation: 0.05, distance: 3.2,
    pivot: [scene.name === 'seeded-lake' ? 7.04 : 4.29, 0.15, 2],
  };
  const variants = [
    {label: 'lit', settings: {}, time: scene.waveSeconds, camera: scene.camera},
    {label: 'lit-next', settings: {}, time: scene.waveSeconds + 0.65, camera: scene.camera},
    {label: 'bed', settings: {inspectLight: true}, time: scene.waveSeconds, camera: scene.camera},
    {label: 'no-gain', settings: {caustics: false}, time: scene.waveSeconds, camera: scene.camera},
    {label: 'no-loss', settings: {waveShadows: false}, time: scene.waveSeconds, camera: scene.camera},
    ...(scene.name === 'large-world' ? [] : [
      {label: 'close', settings: {}, time: scene.waveSeconds, camera: close},
      {label: 'close-next', settings: {}, time: scene.waveSeconds + 0.65, camera: close},
      {label: 'geometry', settings: {underwater: false, reflection: false}, time: scene.waveSeconds, camera: close},
      {label: 'flat', settings: {waterSplats: false}, time: scene.waveSeconds, camera: close},
      {label: 'no-optics', settings: {reflection: false, refractionAmount: 0, waterTint: false}, time: scene.waveSeconds, camera: close},
    ]),
  ];
  const frames = mode === 'path' ? Array.from({length: 12}, (_, index) => {
    const t = index / 11;
    const mix = (a: number, b: number) => a + (b - a) * t;
    const camera: Scene['camera'] = {
      azimuth: mix(scene.camera.azimuth, close.azimuth),
      elevation: mix(scene.camera.elevation, close.elevation),
      distance: mix(scene.camera.distance, 1.65),
      pivot: [mix(scene.camera.pivot[0], close.pivot[0]),
        mix(scene.camera.pivot[1], close.pivot[1]), mix(scene.camera.pivot[2], close.pivot[2])],
    };
    return {label: 'track-' + String(index).padStart(2, '0'), settings: {},
      time: scene.waveSeconds + t * 0.65, camera};
  }) : variants;
  for (const variant of frames) {
    const name = scene.name + '-' + variant.label;
    const result = browser({...scene, waveSeconds: variant.time, camera: variant.camera},
      {...base, ...variant.settings}, size, variant.label === 'lit');
    writePng(join(destination, name + '.png'), size, result.rgba);
    report[name] = {camera: variant.camera, phase: variant.time, ...result.metrics};
    writeFileSync(join(destination, 'report.json'), JSON.stringify(report, null, 2));
    console.log(name);
  }
}
