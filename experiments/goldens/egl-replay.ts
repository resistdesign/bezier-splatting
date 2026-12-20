import assert from 'node:assert/strict';
import {performance} from 'node:perf_hooks';
import {withEgl} from './egl.ts';
import {writePng} from './png.ts';
import {runSource} from './source.ts';
import type {GLCommand} from './gl-commands.ts';
import type {Camera, CaptureMetrics, Framebuffer, MeasuredFrame, RenderControls, Scene} from './types.ts';

export type CaptureRequest = {
  scene: Scene; controls: RenderControls; framebuffer: Framebuffer; image: string;
};

function captureNative({scene, controls, framebuffer, image}: CaptureRequest): CaptureMetrics {
  return withEgl(framebuffer, native => {
    const commands: GLCommand[] = [];
    const {window} = runSource(scene, controls, framebuffer, 'v9', {commands, pointLimit: native.info.pointLimit});
    const {setCamera, frame, config} = window.golden;
    const initial = commands.splice(0);
    function record(camera: Camera): {calls: GLCommand[]; stats: MeasuredFrame} {
      setCamera(camera);
      frame(scene.waveSeconds * 1000);
      const calls = commands.splice(0);
      const drawCalls = calls.filter(([name]) => name === 'drawArrays' || name === 'drawArraysInstanced').length;
      return {calls, stats: {...window.labStats, config: config(), drawCalls}};
    }
    const warm = Array.from({length: 2}, () => record(scene.camera));
    const frames = Array.from({length: 5}, () => record(scene.camera));
    const orbit = scene.triangleComparison ?
      Array.from({length: 5}, (_, i) =>
        record({...scene.camera, azimuth: scene.camera.azimuth + (i + 1) * 0.015})) : [];

    native.replay(initial);
    for (const {calls} of warm) native.replay(calls);
    function timed(calls: GLCommand[]): number {
      const start = performance.now();
      native.replay(calls);
      return performance.now() - start;
    }
    const completedMs = frames.map(({calls}) => timed(calls));
    writePng(image, framebuffer, native.capture(framebuffer));
    const orbitCompletedMs = orbit.map(({calls}) => timed(calls));
    return {
      ...native.info, stats: frames.map(({stats}) => stats), orbit: orbit.map(({stats}) => stats),
      completedMs, orbitCompletedMs,
    };
  });
}

// Each native capture has its own current context and driver process, as in the original harness.
const request = process.argv[2];
assert(request && process.argv.length === 3, 'Native replay requires one capture request from run.ts');
try {
  console.log(JSON.stringify(captureNative(JSON.parse(request) as CaptureRequest)));
} catch (error) {
  console.error('Native EGL capture failed', error);
  process.exitCode = 1;
}
