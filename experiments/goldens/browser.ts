import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {configure} from './drive.ts';
import {instrument, root} from './source.ts';
import pins from './prototypes.json' with {type: 'json'};
import type {Camera, CaptureMetrics, Framebuffer, FrameStats, GoldenHooks, MeasuredFrame, RenderControls, Scene} from './types.ts';

declare global {
  interface Window {
    golden: GoldenHooks & {gl: WebGL2RenderingContext};
    labStats?: FrameStats;
    framesToRun: FrameRequestCallback[];
  }
}

type BrowserCapture = CaptureMetrics & {rgba: string};

function capture(scene: Scene, framebuffer: Framebuffer, moving: boolean): BrowserCapture {
  if (!window.golden) throw Error(document.getElementById('error')?.textContent || 'Missing golden frame hooks');
  const {gl, frame, setCamera, config} = window.golden;
  const [width, height] = framebuffer;
  const debug = gl.getExtension('WEBGL_debug_renderer_info');
  const stats: MeasuredFrame[] = [];
  const fencePixel = new Uint8Array(4);
  let draws = 0;
  const drawArrays = gl.drawArrays.bind(gl);
  const drawArraysInstanced = gl.drawArraysInstanced.bind(gl);
  gl.drawArrays = (...args) => { draws++; drawArrays(...args); };
  gl.drawArraysInstanced = (...args) => { draws++; drawArraysInstanced(...args); };
  function draw(camera: Camera): MeasuredFrame {
    setCamera(camera);
    draws = 0;
    const start = performance.now();
    frame(scene.waveSeconds * 1000);
    const submitMs = performance.now() - start;
    gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, fencePixel);
    const stats = window.labStats;
    if (!stats || gl.getError() || stats.glError) throw Error('WebGL frame failed');
    return {
      submitMs, completedMs: performance.now() - start, drawCalls: draws,
      ...stats, config: config(),
    };
  }
  draw(scene.camera);
  draw(scene.camera);
  for (let i = 0; i < 5; i++) stats.push(draw(scene.camera));
  if (gl.drawingBufferWidth !== width || gl.drawingBufferHeight !== height) {
    throw Error('Unexpected WebGL framebuffer dimensions');
  }
  const rgba = new Uint8Array(width * height * 4);
  gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
  if (gl.getError()) throw Error('WebGL readback failed');
  let binary = '';
  for (let i = 0; i < rgba.length; i += 8192) {
    binary += String.fromCharCode(...rgba.subarray(i, i + 8192));
  }
  const orbit = moving ? Array.from({length: 5}, (_, i) =>
    draw({...scene.camera, azimuth: scene.camera.azimuth + (i + 1) * 0.015})) : [];
  return {
    rgba: btoa(binary), stats, orbit,
    renderer: debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER),
    version: gl.getParameter(gl.VERSION),
    userAgent: navigator.userAgent,
    samples: gl.getParameter(gl.SAMPLES),
  };
}

function inBrowser<T extends BrowserCapture | true>(html: string, resultScript: string): T {
  assert(process.env.CHROME, 'Set CHROME to a Chromium or Chrome headless shell executable');
  const scratch = mkdtempSync(join(tmpdir(), 'bezier-browser-'));
  try {
    const browserHTML = html + `<script>
      const result = document.createElement('script');
      result.type = 'application/json';
      result.id = 'golden-result';
      try {
        result.textContent = JSON.stringify(${resultScript});
      } catch (error) {
        result.textContent = JSON.stringify({error: error.stack});
      }
      document.body.append(result);
    </script>`;
    const htmlPath = join(scratch, 'scene.html');
    writeFileSync(htmlPath, browserHTML);
    const output = execFileSync(process.env.CHROME, [
      '--headless', '--disable-dev-shm-usage', '--disable-background-networking',
      ...(process.env.CHROME_NO_SANDBOX === '1' ? ['--no-sandbox'] : []),
      '--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader',
      '--force-device-scale-factor=1', '--window-size=1024,768',
      '--user-data-dir=' + join(scratch, 'profile'), '--dump-dom', pathToFileURL(htmlPath).href,
    ], {encoding: 'utf8', maxBuffer: 8 * 1024 * 1024, timeout: 300000, stdio: ['ignore', 'pipe', 'pipe']});
    const match = output.match(/<script type="application\/json" id="golden-result">([^<]*)<\/script>/);
    assert(match, 'Headless browser emitted no capture result');
    const result = JSON.parse(match[1]) as T | {error: string};
    if (typeof result === 'object' && 'error' in result) throw Error(result.error);
    return result;
  } finally {
    rmSync(scratch, {recursive: true, force: true});
  }
}

export function browser(scene: Scene, controls: RenderControls, framebuffer: Framebuffer, moving: boolean) {
  const args = JSON.stringify([scene, controls, ...framebuffer, 'v9']);
  const html = instrument('v9').replace('<script>', `<script>
    (${configure})(...${args});
  </script><script>`);
  const {rgba, ...metrics} = inBrowser<BrowserCapture>(html, `(${capture})(
    ${JSON.stringify(scene)}, ${JSON.stringify(framebuffer)}, ${moving})`);
  assert.match(metrics.renderer, /SwiftShader/i);
  return {rgba: Buffer.from(rgba, 'base64'), metrics};
}

function smokeControls(): true {
  const canvas = document.getElementById('view') as HTMLCanvasElement;
  const error = document.getElementById('error');
  if (!error) throw Error('Missing lab error status');
  const mode = document.getElementById('mode') as HTMLSelectElement;
  const gl = canvas.getContext('webgl2');
  if (!gl) throw Error(error.textContent || 'Missing WebGL 2');
  const step = (time: number): void => {
    if (window.framesToRun.length !== 1) throw Error(error.textContent || 'Stray animation loop');
    window.framesToRun.shift()!(time);
    if (error.textContent || gl.getError() || window.labStats?.glError) {
      throw Error(error.textContent || 'WebGL error');
    }
  };
  step(1000);
  mode.value = 'mesh';
  mode.dispatchEvent(new Event('input'));
  const water = document.getElementById('water') as HTMLInputElement;
  water.checked = false;
  water.dispatchEvent(new Event('input'));
  canvas.dispatchEvent(new WheelEvent('wheel', {deltaY: -150, shiftKey: true}));
  step(1050);
  if (window.labStats && window.labStats.mode !== 1) throw Error('Triangle mode did not activate');
  const pixel = new Uint8Array(4);
  gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
  if (!pixel[3] || gl.getError()) throw Error('Framebuffer readback failed');
  return true;
}

export function smokePrototypes(): void {
  for (const file of Object.keys(pins.entryPoints)) {
    const html = readFileSync(join(root, file), 'utf8').replace('<script>', `<script>
      window.framesToRun = [];
      window.requestAnimationFrame = callback => window.framesToRun.push(callback);
    </script><script>`);
    assert.equal(inBrowser<true>(html, `(${smokeControls})()`), true);
    console.log(file + ' passed browser smoke test');
  }
}
