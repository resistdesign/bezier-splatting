import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {configure} from '../experiments/goldens/drive.ts';
import {instrument, verifyPrototypes} from '../experiments/goldens/source.ts';
import type {Camera, Scene, RenderControls} from '../experiments/goldens/types.ts';
import manifest from '../experiments/goldens/scenes.json' with {type:'json'};
import workloads from '../tests/performance/workloads.json' with {type:'json'};

type InstrumentedWindow = Window & {
  golden: {gl: WebGL2RenderingContext; frame(ms: number): void; setCamera(camera: Camera): void};
  labStats: Record<string, unknown>;
};

async function measure(settings: Scene & {close: Camera}, width: number, height: number) {
  const browser = window as unknown as InstrumentedWindow;
  const {gl, frame, setCamera} = browser.golden;
  const debug = gl.getExtension('WEBGL_debug_renderer_info');
  const adapter = debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER);
  if (!/Radeon.*5300M/i.test(adapter)) throw Error('Expected Radeon Pro 5300M, received ' + adapter);
  const report = {adapter, userAgent: navigator.userAgent, dpr: devicePixelRatio, width, height,
    version: gl.getParameter(gl.VERSION), settings, phases: {} as Record<string, unknown>};
  let draws = 0;
  const draw = gl.drawArrays.bind(gl);
  const instanced = gl.drawArraysInstanced.bind(gl);
  gl.drawArrays = (...args) => { draws++; draw(...args); };
  gl.drawArraysInstanced = (...args) => { draws++; instanced(...args); };
  const wait = () => new Promise<number>(resolve => requestAnimationFrame(resolve));
  const phases = settings.name === 'owner' ? ['stationary', 'orbit', 'close-orbit', 'close-stationary', 'pan-zoom'] : ['stationary', 'orbit'];
  for (const phase of phases) {
    const chosen = phase.startsWith('close') ? settings.close : settings.camera;
    const count = settings.name === 'large-world' ? 12 : 30;
    const records: unknown[] = [];
    for (let repeat = 0; repeat < 2; repeat++) {
      setCamera(chosen);
      for (let i = 0; i < 6; i++) {
        await wait();
        frame(settings.waveSeconds * 1000);
      }
      let previous = await wait();
      for (let i = 0; i < count; i++) {
        const now = await wait();
        const current = {...chosen, pivot: [...chosen.pivot]} as Camera;
        if (['orbit', 'close-orbit', 'pan-zoom'].includes(phase)) current.azimuth += (i + 1) * 0.015;
        if (phase === 'pan-zoom') {
          current.pivot = [current.pivot[0] + Math.sin(i * 0.12) * 2, current.pivot[1], current.pivot[2]];
          current.distance *= 1 + 0.15 * Math.sin(i * 0.12);
        }
        setCamera(current);
        draws = 0;
        const started = performance.now();
        frame(settings.waveSeconds * 1000 + i * (1000 / 60));
        records.push({...browser.labStats, repeat, raf_ms: now - previous, submit_ms: performance.now() - started, draws});
        previous = now;
      }
      if (repeat === 0) {
        const canvas = gl.canvas as HTMLCanvasElement;
        const image = canvas.toDataURL();
        await fetch('/capture/' + phase, {method: 'POST', body: image});
      }
    }
    report.phases[phase] = records;
  }
  if (gl.drawingBufferWidth !== width || gl.drawingBufferHeight !== height) throw Error('Unexpected framebuffer size');
  return report;
}

const [name, widthInput, heightInput, output] = process.argv.slice(2);
const entry = workloads.find(workload => workload.name === name);
const width = Number(widthInput);
const height = Number(heightInput);
assert(entry && Number.isSafeInteger(width) && width > 0 && Number.isSafeInteger(height) && height > 0 && output && process.env.CHROME,
  'Usage: CHROME=... node tools/performance-browser.ts WORKLOAD PIXEL_WIDTH PIXEL_HEIGHT NEW_OUTPUT');
verifyPrototypes();
const directory = resolve(output);
mkdirSync(directory);
const scratch = mkdtempSync(join(tmpdir(), 'bezier92-browser-'));
const scene = {...entry, exportVersion:'v9'} as unknown as Scene & {close: Camera};
const {createServer} = await import('node:http');
let done: (value: void) => void;
const finished = new Promise<void>(resolve => { done = resolve; });
let failure = '';
const server = createServer(async (request, response) => {
  if (request.method === 'POST') {
    const chunks: Buffer[] = [];
    for await (const chunk of request) chunks.push(chunk);
    const payload = Buffer.concat(chunks).toString();
    if (request.url === '/result') {
      const result = JSON.parse(payload);
      if (result.error) failure = result.error;
      writeFileSync(join(directory, 'report.json'), JSON.stringify(result));
      done();
    } else if (/^\/capture\/(stationary|orbit|close-orbit|close-stationary|pan-zoom)$/.test(request.url ?? '')) {
      writeFileSync(join(directory, request.url!.split('/').pop() + '.png'), Buffer.from(payload.split(',')[1], 'base64'));
    }
    response.end('OK');
    return;
  }
  const controls = manifest.renderControls as RenderControls;
  const html = instrument('v9').replace('<script>', `<script>
  const context = HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext = function(type, options) {
    return context.call(this, type, type === 'webgl2' ? {...options, powerPreference: 'high-performance'} : options);
  };
  (${configure})(${JSON.stringify(scene)},${JSON.stringify(controls)},${width},${height},'v9');
  </script><script>`);
  response.setHeader('Content-Type', 'text/html; charset=utf-8');
  response.end(html + `<script>
  (${measure})(${JSON.stringify(scene)},${width},${height})
    .then(value => fetch('/result',{method:'POST',body:JSON.stringify(value)}))
    .catch(error => fetch('/result',{method:'POST',body:JSON.stringify({error:String(error)})}));
  </script>`);
});
await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve));
const address = server.address();
assert(address && typeof address !== 'string');
const chrome = spawn(process.env.CHROME, ['--start-maximized', '--force-device-scale-factor=1',
  '--disable-background-networking', '--no-first-run', '--disable-sync', '--user-data-dir=' + scratch,
  '--use-angle=metal', '--force_high_performance_gpu', '--disable-software-rasterizer', '--app=http://127.0.0.1:' + address.port],
  {stdio: ['ignore','ignore','inherit']});
let deadline: ReturnType<typeof setTimeout> | undefined;
try {
  await Promise.race([finished, new Promise<never>((_, reject) => {
    deadline = setTimeout(() => reject(Error('Timed out waiting for physical WebGL')), 180000);
    chrome.once('error', reject);
    chrome.once('exit', code => reject(Error('Chrome exited ' + code)));
  })]);
  assert(!failure, failure);
} finally {
  clearTimeout(deadline);
  const exited = chrome.exitCode !== null || chrome.signalCode !== null || chrome.pid === undefined
    ? Promise.resolve() : new Promise<void>(resolve => chrome.once('exit', () => resolve()));
  chrome.kill();
  server.close();
  await exited;
  rmSync(scratch, {recursive: true, force: true});
}
