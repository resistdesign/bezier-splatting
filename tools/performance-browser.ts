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
import reportedLake from '../tests/performance/reported-lake.json' with {type:'json'};

type InstrumentedWindow = Window & {
  golden: {gl: WebGL2RenderingContext; frame(ms: number): void; setCamera(camera: Camera): void};
  labStats: Record<string, unknown>;
  v9Profile: Record<string, Record<string, number>>;
  v9Replay?: Record<string, unknown>;
  readLightMap(): string;
};

function withPassTimers(html: string): string {
  // Insert observation into a transient copy of the validated v9 HTML. Keep the frozen file byte-identical.
  const insert = (marker: string, before: string, after = '') => {
    assert.equal(html.split(marker).length, 2, 'Missing or ambiguous v9 marker: ' + marker);
    html = html.replace(marker, () => before + '\n' + marker + '\n' + after);
  };
  insert('function renderTerrain(p,vp,c,eye,clip,shadowPass){', '',
    'const profileName = shadowPass ? "shadow" : clip ? "reflection" : "terrain"; const profileBegin = performance.now();');
  insert('const candidates=useCull?chunks.filter(ch=>!outsideFrustum(ch,8,c.radius,vp,clip,c.y,ch.size)).flatMap(ch=>ch.list):patches;',
    'const profilePlan = performance.now();');
  insert('for(const {patch,n} of ordered){', `const profileSubmit = performance.now();
    if (window.v9Replay && !shadowPass) {
      window.v9Replay[profileName] = ordered.map(({patch,n}) => [
        Math.round((patch.origin[1]+R)/S)*N+Math.round((patch.origin[0]+R)/S),n]);
    }`);
  insert('if(!clip&&!shadowPass)mainVisible=visible;',
    'window.v9Profile[profileName] = {planner_ms: profileSubmit-profilePlan, submit_ms: performance.now()-profileBegin, candidates: candidates.length, patches: visible, cells: count};');
  insert('if(lightActive)drawProjectedLight(c,t/1000);', 'const profileLight = performance.now();',
    'if(lightActive)window.v9Profile.projected_light = {submit_ms: performance.now()-profileLight};');
  insert('function resolveWater(){', '', 'const profileDepth = performance.now();');
  insert('F(p,"patchSize",WATER_S);F(p,"radius",WATER_RADIUS);',
    'if (window.v9Replay) window.v9Replay.water = [];');
  insert('I(p,"n",n);V2(p,"origin",patch.origin);gl.drawArraysInstanced(gl.TRIANGLE_STRIP,0,4,n*n);',
    `if (window.v9Replay) window.v9Replay.water.push([
      Math.round((patch.origin[1]+R)/WATER_S)*WATER_N+Math.round((patch.origin[0]+R)/WATER_S),n]);`);
  insert('// One fullscreen resolve: nearest water vs opaque terrain; shade only visible water.',
    'window.v9Profile.water_depth = {submit_ms: performance.now()-profileDepth, cells: waterCount, patches: waterPatches}; const profileOptics = performance.now();');
  insert('waterUniforms(waterResolveProgram,true);bindTex(waterResolveProgram,"waterDepth",waterDepthTarget.d,7);\n  gl.drawArrays(gl.TRIANGLES,0,3);', '',
    'window.v9Profile.water_optical = {submit_ms: performance.now()-profileOptics, triangles: 1};');
  insert('function drawProjectedLight(c,time){', `window.readLightMap = () => {
    const previous = gl.getParameter(gl.FRAMEBUFFER_BINDING);
    gl.bindFramebuffer(gl.FRAMEBUFFER,lightTarget.f);
    const bytes = new Uint8Array(LIGHT_DIM * LIGHT_DIM * 4);
    gl.readPixels(0,0,LIGHT_DIM,LIGHT_DIM,gl.RGBA,gl.UNSIGNED_BYTE,bytes);
    gl.bindFramebuffer(gl.FRAMEBUFFER,previous);
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = LIGHT_DIM;
    const image = new ImageData(LIGHT_DIM,LIGHT_DIM);
    // Framebuffer row zero corresponds to minimum source Z.
    for (let i = 0; i < bytes.length; i += 4) {
      image.data[i] = image.data[i+1] = image.data[i+2] = bytes[i];
      image.data[i+3] = 255;
    }
    canvas.getContext("2d").putImageData(image,0,0);
    return canvas.toDataURL();
  };`);
  return html;
}

async function lakeControls(settings: Scene, width: number, height: number) {
  const browser = window as unknown as InstrumentedWindow;
  const {gl, frame, setCamera} = browser.golden;
  const debug = gl.getExtension('WEBGL_debug_renderer_info');
  const adapter = debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER);
  if (!/Radeon.*5300M/i.test(adapter)) throw Error('Expected Radeon Pro 5300M, received ' + adapter);
  function check(id: string, enabled: boolean) {
    (document.getElementById(id) as HTMLInputElement).checked = enabled;
  }
  const captures: Record<string, unknown> = {};
  for (const control of ['full', 'no-gain', 'no-loss', 'no-redistribution', 'ground', 'ground-unfiltered',
    'flat', 'no-reflection', 'earlier-phase', 'ground-fixed']) {
    setCamera(settings.camera);
    check('adaptive', control !== 'ground-fixed');
    check('water', !control.startsWith('ground'));
    check('inspectLight', control.startsWith('ground'));
    check('waterSplats', control !== 'flat');
    check('reflection', control !== 'no-reflection');
    check('caustics', !['no-gain', 'no-redistribution', 'ground-unfiltered', 'ground-fixed'].includes(control));
    check('waveShadows', !['no-loss', 'no-redistribution', 'ground-unfiltered', 'ground-fixed'].includes(control));
    check('waterTint', control !== 'ground-unfiltered' && control !== 'ground-fixed');
    const phase = control === 'earlier-phase' ? 0.5 : settings.waveSeconds;
    browser.v9Profile = {};
    frame(phase * 1000);
    const canvas = gl.canvas as HTMLCanvasElement;
    await fetch('/capture/' + control, {method: 'POST', body: canvas.toDataURL()});
    if (control === 'full') await fetch('/capture/full-irradiance', {method: 'POST', body: browser.readLightMap()});
    captures[control] = {...browser.labStats, phase, passes: browser.v9Profile};
  }
  if (gl.drawingBufferWidth !== width || gl.drawingBufferHeight !== height) throw Error('Unexpected framebuffer size');
  return {adapter, settings, width, height, captures, pointSizeLimits: Array.from(gl.getParameter(gl.ALIASED_POINT_SIZE_RANGE))};
}

async function measure(settings: Scene & {close: Camera}, width: number, height: number, sustained: boolean, replay: boolean) {
  const browser = window as unknown as InstrumentedWindow;
  const {gl, frame, setCamera} = browser.golden;
  const debug = gl.getExtension('WEBGL_debug_renderer_info');
  const adapter = debug ? gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER);
  if (!/Radeon.*5300M/i.test(adapter)) throw Error('Expected Radeon Pro 5300M, received ' + adapter);
  const report = {adapter, userAgent: navigator.userAgent, dpr: devicePixelRatio, width, height,
    version: gl.getParameter(gl.VERSION), settings, sustained, phases: {} as Record<string, unknown>,
    replay: {} as Record<string, unknown>};
  let draws = 0;
  const draw = gl.drawArrays.bind(gl);
  const instanced = gl.drawArraysInstanced.bind(gl);
  gl.drawArrays = (...args) => { draws++; draw(...args); };
  gl.drawArraysInstanced = (...args) => { draws++; instanced(...args); };
  const wait = () => new Promise<number>(resolve => requestAnimationFrame(resolve));
  const phases = settings.name === 'owner' ? ['stationary', 'orbit', 'close-orbit', 'close-stationary', 'pan-zoom'] : ['stationary', 'orbit'];
  for (const phase of phases) {
    const chosen = phase.startsWith('close') ? settings.close : settings.camera;
    const count = sustained ? 90 : settings.name === 'large-world' ? 12 : 30;
    const records: unknown[] = [];
    for (let repeat = 0; repeat < (sustained ? 3 : 2); repeat++) {
      setCamera(chosen);
      for (let i = 0; i < 6; i++) {
        await wait();
        browser.v9Profile = {};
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
        browser.v9Profile = {};
        if (replay && repeat === 0 && i === count - 1) browser.v9Replay = {};
        const started = performance.now();
        frame(settings.waveSeconds * 1000 + i * (1000 / 60));
        records.push({...browser.labStats, passes: browser.v9Profile, repeat, raf_ms: now - previous, submit_ms: performance.now() - started, draws});
        if (browser.v9Replay) {
          report.replay[phase] = browser.v9Replay;
          browser.v9Replay = undefined;
        }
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

const [name, widthInput, heightInput, output, mode] = process.argv.slice(2);
const entry = name === reportedLake.name ? reportedLake : workloads.find(workload => workload.name === name);
const width = Number(widthInput);
const height = Number(heightInput);
assert(entry && Number.isSafeInteger(width) && width > 0 && Number.isSafeInteger(height) && height > 0 && output && process.env.CHROME && (!mode || mode === 'sustained' || mode === 'replay' || (mode === 'controls' && name === reportedLake.name)),
  'Usage: CHROME=... node tools/performance-browser.ts WORKLOAD PIXEL_WIDTH PIXEL_HEIGHT NEW_OUTPUT [sustained|replay|controls]');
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
    } else if (/^\/capture\/(stationary|orbit|close-orbit|close-stationary|pan-zoom|full|no-gain|no-loss|no-redistribution|ground|ground-unfiltered|flat|no-reflection|earlier-phase|ground-fixed|full-irradiance)$/.test(request.url ?? '')) {
      writeFileSync(join(directory, request.url!.split('/').pop() + '.png'), Buffer.from(payload.split(',')[1], 'base64'));
    }
    response.end('OK');
    return;
  }
  const controls = manifest.renderControls as RenderControls;
  const html = withPassTimers(instrument('v9')).replace('<script>', `<script>
  window.v9Profile = {};
  const context = HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext = function(type, options) {
    return context.call(this, type, type === 'webgl2' ? {...options, powerPreference: 'high-performance'} : options);
  };
  (${configure})(${JSON.stringify(scene)},${JSON.stringify(controls)},${width},${height},'v9');
  </script><script>`);
  response.setHeader('Content-Type', 'text/html; charset=utf-8');
  response.end(html + `<script>
  (${mode === 'controls' ? lakeControls : measure})(${JSON.stringify(scene)},${width},${height},${mode === 'sustained'},${mode === 'replay'})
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
