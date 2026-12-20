const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const vm = require('node:vm');
const {performance} = require('node:perf_hooks');
const {configure} = require('./drive.cjs');
const pins = require('./prototypes.json');
const enums = require('./gl-enums.json');

const root = join(__dirname, '../..');
const git = (...args) => execFileSync('git', args, {cwd: root, maxBuffer: 8 * 1024 * 1024});

function verifyPrototypes() {
  for (const file of [...Object.keys(pins.entryPoints), ...pins.preservedExperiments]) {
    const snapshot = git('show', pins.snapshot + ':' + file);
    assert.deepEqual(readFileSync(join(root, file)), snapshot, file + ' differs from the frozen snapshot');
    if (pins.entryPoints[file]) {
      assert.deepEqual(git('show', pins.entryPoints[file] + ':' + file), snapshot, file + ' pin differs');
    }
    if (file.endsWith('.html')) new vm.Script(snapshot.toString().split('<script>')[1].split('</script>')[0]);
  }
}

function instrument(version) {
  const file = pins.sources[version];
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

const returns = new Set([
  'createShader', 'createProgram', 'createTexture', 'createFramebuffer',
  'createVertexArray', 'getUniformLocation',
]);
const queries = {
  getExtension: null,
  getError: 0,
  getShaderParameter: true,
  getProgramParameter: true,
  getShaderInfoLog: '',
  getProgramInfoLog: '',
};

function recordGL(commands, pointLimit) {
  let handle = 0;
  return new Proxy(enums, {get(constants, name) {
    if (name in constants) return constants[name];
    if (name === 'getParameter') return parameter => {
      assert.equal(parameter, enums.ALIASED_POINT_SIZE_RANGE);
      return [1, pointLimit];
    };
    if (name === 'checkFramebufferStatus') return target => {
      if (commands) commands.push([name, [target]]);
      return enums.FRAMEBUFFER_COMPLETE;
    };
    if (name in queries) return () => queries[name];
    if (/^[A-Z]/.test(name)) throw Error('Unknown GL constant ' + name);
    return (...args) => {
      // The fixture run needs no trace. Large height textures are encoded only for replay.
      if (!commands) return returns.has(name) ? ++handle : undefined;
      const values = args.map(arg => {
        if (arg instanceof Uint8Array) return {bytes: Buffer.from(arg).toString('base64')};
        if (ArrayBuffer.isView(arg)) return Array.from(arg);
        return arg;
      });
      if (!returns.has(name)) {
        commands.push([name, values]);
        return;
      }
      commands.push([name, values, ++handle]);
      return handle;
    };
  }});
}

function runSource(scene, controls, [width, height], version, {commands, pointLimit = 32} = {}) {
  const gl = recordGL(commands, pointLimit);
  const nodes = new Map();
  const window = {};
  let exported;
  function getElementById(id) {
    if (!nodes.has(id)) nodes.set(id, {style: {}, value: '', checked: false, textContent: '',
      clientWidth: width, clientHeight: height, getContext: () => gl, addEventListener() {}});
    return nodes.get(id);
  }
  const document = {
    getElementById,
    addEventListener() {},
    createElement: () => ({click() {}, remove() {}}),
    body: {appendChild() {}},
  };
  const context = vm.createContext({
    window, document, console, Uint8Array, performance, devicePixelRatio: 1,
    setTimeout() {},
    Blob: class { constructor(parts) { exported = parts.join(''); } },
    URL: {createObjectURL() { return 'blob:fixture'; }},
  });
  const html = instrument(version);
  // Set the scene before the prototype calls generate() so its initial upload is canonical.
  vm.runInContext(`(${configure})(...args)`, Object.assign(context, {args: [scene, controls, width, height, version]}));
  vm.runInContext(html.split('<script>')[1].split('</script>')[0], context, {filename: pins.sources[version]});
  assert.ok(window.golden, getElementById('error').textContent);
  getElementById('exportTerrain').onclick();
  return {window, exported, error: () => getElementById('error').textContent};
}

module.exports = {verifyPrototypes, instrument, runSource, root};
