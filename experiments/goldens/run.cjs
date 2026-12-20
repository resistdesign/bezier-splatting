const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const {mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} = require('node:fs');
const {join, resolve} = require('node:path');
const {tmpdir} = require('node:os');
const os = require('node:os');
const {browser, smokePrototypes} = require('./browser.cjs');
const {verifyPrototypes, runSource, root} = require('./source.cjs');
const {fixture, compareFixture} = require('./fixture.cjs');
const {scenes, framebuffer, renderControls} = require('./scenes.json');

const references = join(root, 'docs/goldens');
const expectedPath = join(references, 'fixtures.json');
const json = (file, data) => writeFileSync(file, JSON.stringify(data, null, 2) + '\n');
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const python = (script, args, input) => execFileSync(process.env.PYTHON || 'python3',
  [join(__dirname, script), ...args], {encoding: 'utf8', input});

function nativeCapture(scene, controls, scratch, image) {
  const dimensions = framebuffer.map(String);
  const {pointLimit} = JSON.parse(python('egl_replay.py', dimensions));
  const commands = [];
  const {window} = runSource(scene, controls, framebuffer, 'v9', {commands, pointLimit});
  const {setCamera, frame} = window.golden;
  const trace = {initial: commands.splice(0), warm: [], static: [], orbit: []};
  const metrics = {stats: [], orbit: []};
  function render(camera, phase, log) {
    setCamera(camera);
    frame(scene.waveSeconds * 1000);
    const calls = commands.splice(0);
    trace[phase].push(calls);
    if (log) metrics[log].push({
      ...window.labStats, config: window.golden.config(),
      drawCalls: calls.filter(([name]) => ['drawArrays', 'drawArraysInstanced'].includes(name)).length,
    });
  }
  for (let i = 0; i < 2; i++) render(scene.camera, 'warm');
  for (let i = 0; i < 5; i++) render(scene.camera, 'static', 'stats');
  if (scene.triangleComparison) {
    for (let i = 0; i < 5; i++) {
      render({...scene.camera, azimuth: scene.camera.azimuth + (i + 1) * 0.015}, 'orbit', 'orbit');
    }
  }
  const tracePath = join(scratch, 'trace.json');
  writeFileSync(tracePath, JSON.stringify(trace));
  const native = JSON.parse(python('egl_replay.py', [...dimensions, '--trace', tracePath, '--image', image]));
  return {...metrics, ...native};
}

function validateFrames(scene, controls, metrics) {
  const frames = [...metrics.stats, ...metrics.orbit];
  for (const frame of frames) {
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

function run() {
  const [mode, output] = process.argv.slice(2);
  if (mode === 'smoke' && process.argv.length === 3) {
    verifyPrototypes();
    smokePrototypes();
    return;
  }
  assert(['fixtures', 'browser', 'egl'].includes(mode) && output && process.argv.length === 4,
    'Usage: node experiments/goldens/run.cjs smoke OR fixtures|browser|egl OUTPUT_DIRECTORY');
  const destination = resolve(output);
  mkdirSync(destination, {recursive: true});
  verifyPrototypes();

  if (mode === 'fixtures') {
    const expected = JSON.parse(readFileSync(expectedPath));
    const actual = {};
    for (const scene of scenes) {
      const controls = {...renderControls, ...scene.renderOverrides};
      const result = fixture(scene, controls, framebuffer);
      actual[scene.name] = result.expected;
      writeFileSync(join(destination, scene.name + '.json'), result.exported);
      compareFixture(result.expected, expected[scene.name]);
      console.log(scene.name + ' ' + result.expected.sha256);
    }
    json(join(destination, 'fixture-results.json'), actual);
    return;
  }

  const scratch = mkdtempSync(join(tmpdir(), 'bezier-goldens-'));
  const report = {host: {
    platform: os.platform(), release: os.release(), arch: os.arch(),
    cpu: os.cpus()[0]?.model, logicalCpuCount: os.cpus().length, node: process.version,
  }, captures: {}};
  try {
    for (const scene of scenes) {
      const variants = scene.triangleComparison ? ['adaptive', 'mesh'] : ['adaptive'];
      for (const variant of variants) {
        const controls = {...renderControls, ...scene.renderOverrides, mode: variant};
        const name = scene.name + (variant === 'mesh' ? '-triangles' : '');
        const image = join(destination, name + '.png');
        let metrics;
        if (mode === 'browser') {
          const result = browser(scene, controls, framebuffer, Boolean(scene.triangleComparison));
          metrics = result.metrics;
          python('encode.py', [...framebuffer.map(String), image], result.rgba);
        } else metrics = nativeCapture(scene, controls, scratch, image);
        validateFrames(scene, controls, metrics);
        report.captures[name] = {...metrics, pngSha256: sha256(readFileSync(image))};
        console.log(name + ' ' + report.captures[name].pngSha256);
        json(join(destination, 'render-results.json'), report);
      }
    }
  } finally {
    rmSync(scratch, {recursive: true, force: true});
  }
}

run();
