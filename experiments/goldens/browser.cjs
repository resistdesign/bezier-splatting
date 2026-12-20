const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {mkdtempSync, readFileSync, rmSync, writeFileSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {join} = require('node:path');
const {pathToFileURL} = require('node:url');
const {configure} = require('./drive.cjs');
const {instrument, root} = require('./source.cjs');
const {entryPoints} = require('./prototypes.json');

function capture(scene, framebuffer, moving) {
  const {gl, frame, setCamera, config} = window.golden;
  const [width, height] = framebuffer;
  const debug = gl.getExtension('WEBGL_debug_renderer_info');
  const stats = [];
  const fencePixel = new Uint8Array(4);
  let draws = 0;
  for (const method of ['drawArrays', 'drawArraysInstanced']) {
    const original = gl[method].bind(gl);
    gl[method] = (...args) => { draws++; original(...args); };
  }
  function draw(camera) {
    setCamera(camera);
    draws = 0;
    const start = performance.now();
    frame(scene.waveSeconds * 1000);
    const submitMs = performance.now() - start;
    gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, fencePixel);
    if (gl.getError() || window.labStats.glError) throw Error('WebGL frame failed');
    return {
      submitMs, completedMs: performance.now() - start, drawCalls: draws,
      ...window.labStats, config: config(),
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

function inBrowser(html, resultScript) {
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
    const result = JSON.parse(match[1]);
    assert(!result.error, result.error);
    return result;
  } finally {
    rmSync(scratch, {recursive: true, force: true});
  }
}

function browser(scene, controls, framebuffer, moving) {
  const args = JSON.stringify([scene, controls, ...framebuffer, 'v9']);
  const html = instrument('v9').replace('<script>', `<script>
    (${configure})(...${args});
  </script><script>`);
  const {rgba, ...metrics} = inBrowser(html, `(${capture})(
    ${JSON.stringify(scene)}, ${JSON.stringify(framebuffer)}, ${moving})`);
  assert.match(metrics.renderer, /SwiftShader/i);
  return {rgba: Buffer.from(rgba, 'base64'), metrics};
}

function smokeControls() {
  const canvas = document.getElementById('view');
  const error = document.getElementById('error');
  const mode = document.getElementById('mode');
  const gl = canvas.getContext('webgl2');
  if (!gl) throw Error(error.textContent || 'Missing WebGL 2');
  function step(time) {
    if (window.framesToRun.length !== 1) throw Error(error.textContent || 'Stray animation loop');
    window.framesToRun.shift()(time);
    if (error.textContent || gl.getError() || window.labStats?.glError) {
      throw Error(error.textContent || 'WebGL error');
    }
  }
  step(1000);
  mode.value = 'mesh';
  mode.dispatchEvent(new Event('input'));
  const water = document.getElementById('water');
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

function smokePrototypes() {
  for (const file of Object.keys(entryPoints)) {
    const html = readFileSync(join(root, file), 'utf8').replace('<script>', `<script>
      window.framesToRun = [];
      window.requestAnimationFrame = callback => window.framesToRun.push(callback);
    </script><script>`);
    assert.equal(inBrowser(html, `(${smokeControls})()`), true);
    console.log(file + ' passed browser smoke test');
  }
}

module.exports = {browser, smokePrototypes};
