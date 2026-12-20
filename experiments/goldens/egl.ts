import assert from 'node:assert/strict';
import {join, resolve} from 'node:path';
import {load, call, proto} from 'koffi';
import type {GLCommand} from './gl-commands.ts';
import type {Framebuffer} from './types.ts';

type Library = ReturnType<typeof load>;
type Pointer = bigint | null;
type Memory = Pointer | Buffer | Uint8Array | Int32Array | Uint32Array | Float32Array;
type DeleteObject = (count: number, names: Uint32Array) => void;
type GenerateObject = DeleteObject;
type StatusQuery = (object: number, parameter: number, value: Int32Array) => void;
type LogQuery = (object: number, capacity: number, length: null, text: Buffer) => void;

// The library's dynamic ABI declarations are the only untyped native boundary.
function bind<Args extends unknown[], Result>(library: Library, signature: string): (...args: Args) => Result {
  return library.func(signature);
}

const EGL = {
  none: 0x3038, redSize: 0x3024, greenSize: 0x3023, blueSize: 0x3022,
  alphaSize: 0x3021, depthSize: 0x3025, surfaceType: 0x3033, pbufferBit: 1,
  renderableType: 0x3040, es3Bit: 0x40, samples: 0x3031, width: 0x3057, height: 0x3056,
  clientVersion: 0x3098, openGlesApi: 0x30a0, surfacelessMesa: 0x31dd,
  platformAngle: 0x3202, angleType: 0x3203, angleVulkan: 0x3450,
  angleDeviceType: 0x3209, angleSwiftShader: 0x3487,
};

function openLibraries(): {egl: Library; gles: Library; angle: boolean} {
  const angle = process.env.ANGLE_DIR;
  if (angle) {
    assert(process.platform === 'darwin' || process.platform === 'linux', 'ANGLE_DIR requires macOS or Linux');
    const suffix = process.platform === 'darwin' ? '.dylib' : '.so';
    return {
      egl: load(join(resolve(angle), 'libEGL' + suffix)),
      gles: load(join(resolve(angle), 'libGLESv2' + suffix)), angle: true,
    };
  }
  assert.equal(process.platform, 'linux', 'Set ANGLE_DIR to the recorded Chromium ANGLE libraries on macOS');
  process.env.LIBGL_ALWAYS_SOFTWARE = '1';
  process.env.GALLIUM_DRIVER = 'llvmpipe';
  return {egl: load('libEGL.so.1'), gles: load('libGLESv2.so.2'), angle: false};
}

function getDisplay(egl: Library, angle: boolean): Pointer {
  if (!angle) {
    return bind<[number, Pointer, Pointer], Pointer>(egl,
      'void *eglGetPlatformDisplay(uint32_t platform, void *display, void *attributes)')(
      EGL.surfacelessMesa, null, null);
  }
  const getProc = bind<[string], Pointer>(egl, 'void *eglGetProcAddress(str name)');
  const address = getProc('eglGetPlatformDisplayEXT');
  assert(address, 'EGL_ANGLE_platform_angle entry point unavailable');
  const displayProc = proto('void *GetPlatformDisplay(uint32_t platform, void *display, const int32_t *attributes)');
  return call(address, displayProc, EGL.platformAngle, null, Int32Array.of(
    EGL.angleType, EGL.angleVulkan, EGL.angleDeviceType, EGL.angleSwiftShader, EGL.none,
  )) as Pointer;
}

export function withEgl<T>(size: Framebuffer, render: (native: GlesReplay) => T): T {
  const {egl, gles, angle} = openLibraries();
  const eglError = bind<[], number>(egl, 'int32_t eglGetError()');
  const initialize = bind<[Pointer, Int32Array, Int32Array], number>(egl,
    'uint32_t eglInitialize(void *display, int32_t *major, int32_t *minor)');
  const bindApi = bind<[number], number>(egl, 'uint32_t eglBindAPI(uint32_t api)');
  const choose = bind<[Pointer, Int32Array, Pointer[], number, Int32Array], number>(egl,
    'uint32_t eglChooseConfig(void *display, const int32_t *attributes, _Out_ void **config, int32_t capacity, int32_t *count)');
  const createSurface = bind<[Pointer, Pointer, Int32Array], Pointer>(egl,
    'void *eglCreatePbufferSurface(void *display, void *config, const int32_t *attributes)');
  const createContext = bind<[Pointer, Pointer, Pointer, Int32Array], Pointer>(egl,
    'void *eglCreateContext(void *display, void *config, void *share, const int32_t *attributes)');
  const makeCurrent = bind<[Pointer, Pointer, Pointer, Pointer], number>(egl,
    'uint32_t eglMakeCurrent(void *display, void *draw, void *read, void *context)');
  const destroyContext = bind<[Pointer, Pointer], number>(egl,
    'uint32_t eglDestroyContext(void *display, void *context)');
  const destroySurface = bind<[Pointer, Pointer], number>(egl,
    'uint32_t eglDestroySurface(void *display, void *surface)');
  const terminate = bind<[Pointer], number>(egl, 'uint32_t eglTerminate(void *display)');
  function check<S>(value: S, operation: string): asserts value {
    if (!value) throw Error(operation + ' failed (EGL error 0x' + eglError().toString(16) + ')');
  }

  const display = getDisplay(egl, angle);
  check(display, 'Find EGL display');
  const major = new Int32Array(1);
  const minor = new Int32Array(1);
  check(initialize(display, major, minor), 'Initialize EGL');
  let surface: Pointer = null;
  let context: Pointer = null;
  let current = false;
  let failed = false;
  try {
    check(bindApi(EGL.openGlesApi), 'Bind GLES');
    const config: Pointer[] = [null];
    const count = new Int32Array(1);
    check(choose(display, Int32Array.of(
      EGL.redSize, 8, EGL.greenSize, 8, EGL.blueSize, 8, EGL.depthSize, 24,
      EGL.surfaceType, EGL.pbufferBit, EGL.renderableType, EGL.es3Bit,
      EGL.samples, 4, EGL.alphaSize, 8, EGL.none,
    ), config, 1, count), 'Choose EGL config');
    assert(count[0] && config[0], 'No multisampled GLES 3 pbuffer config');
    surface = createSurface(display, config[0], Int32Array.of(EGL.width, size[0], EGL.height, size[1], EGL.none));
    check(surface, 'Create EGL pbuffer');
    context = createContext(display, config[0], null, Int32Array.of(EGL.clientVersion, 3, EGL.none));
    check(context, 'Create GLES context');
    check(makeCurrent(display, surface, surface, context), 'Make GLES context current');
    current = true;
    const native = new GlesReplay(gles, major[0] + '.' + minor[0]);
    assert(angle ? /swiftshader/i.test(native.info.renderer) : /llvmpipe/i.test(native.info.renderer),
      'Unexpected software renderer: ' + native.info.renderer);
    return render(native);
  } catch (error) {
    failed = true;
    throw error;
  } finally {
    const cleanupErrors: string[] = [];
    function release(success: number, operation: string): void {
      if (!success) cleanupErrors.push(operation + ' (EGL error 0x' + eglError().toString(16) + ')');
    }
    if (current) release(makeCurrent(display, null, null, null), 'Release current GLES context');
    if (context) release(destroyContext(display, context), 'Destroy GLES context');
    if (surface) release(destroySurface(display, surface), 'Destroy EGL pbuffer');
    release(terminate(display), 'Terminate EGL');
    // The per-capture worker exits after cleanup, releasing the loaded libraries.
    if (cleanupErrors.length) {
      if (failed) console.error(cleanupErrors.join('\n'));
      else throw Error(cleanupErrors.join('\n'));
    }
  }
}

function bindGles(library: Library) {
  const from = <Args extends unknown[], Result = void>(signature: string) => bind<Args, Result>(library, signature);
  return {
    getString: from<[number], string | null>('str glGetString(uint32_t name)'),
    getFloat: from<[number, Float32Array]>('void glGetFloatv(uint32_t name, float *value)'),
    getInt: from<[number, Int32Array]>('void glGetIntegerv(uint32_t name, int32_t *value)'),
    finish: from<[]>('void glFinish()'),
    getError: from<[], number>('uint32_t glGetError()'),
    readPixels: from<[number, number, number, number, number, number, Uint8Array]>(
      'void glReadPixels(int32_t x, int32_t y, int32_t width, int32_t height, uint32_t format, uint32_t type, void *pixels)'),
    activeTexture: from<[number]>('void glActiveTexture(uint32_t unit)'),
    attachShader: from<[number, number]>('void glAttachShader(uint32_t program, uint32_t shader)'),
    bindFramebuffer: from<[number, number]>('void glBindFramebuffer(uint32_t target, uint32_t name)'),
    bindTexture: from<[number, number]>('void glBindTexture(uint32_t target, uint32_t name)'),
    bindVertexArray: from<[number]>('void glBindVertexArray(uint32_t name)'),
    blendEquation: from<[number]>('void glBlendEquation(uint32_t mode)'),
    blendFunc: from<[number, number]>('void glBlendFunc(uint32_t source, uint32_t destination)'),
    clear: from<[number]>('void glClear(uint32_t mask)'),
    clearColor: from<[number, number, number, number]>('void glClearColor(float r, float g, float b, float a)'),
    depthFunc: from<[number]>('void glDepthFunc(uint32_t mode)'),
    disable: from<[number]>('void glDisable(uint32_t capability)'),
    drawArrays: from<[number, number, number]>('void glDrawArrays(uint32_t mode, int32_t first, int32_t count)'),
    drawArraysInstanced: from<[number, number, number, number]>(
      'void glDrawArraysInstanced(uint32_t mode, int32_t first, int32_t count, int32_t instances)'),
    enable: from<[number]>('void glEnable(uint32_t capability)'),
    framebufferTexture2D: from<[number, number, number, number, number]>(
      'void glFramebufferTexture2D(uint32_t target, uint32_t attachment, uint32_t textureTarget, uint32_t texture, int32_t level)'),
    generateMipmap: from<[number]>('void glGenerateMipmap(uint32_t target)'),
    readBuffer: from<[number]>('void glReadBuffer(uint32_t source)'),
    texParameteri: from<[number, number, number]>('void glTexParameteri(uint32_t target, uint32_t pname, int32_t value)'),
    uniform1f: from<[number, number]>('void glUniform1f(int32_t location, float value)'),
    uniform1i: from<[number, number]>('void glUniform1i(int32_t location, int32_t value)'),
    useProgram: from<[number]>('void glUseProgram(uint32_t program)'),
    viewport: from<[number, number, number, number]>('void glViewport(int32_t x, int32_t y, int32_t width, int32_t height)'),
    createShader: from<[number], number>('uint32_t glCreateShader(uint32_t kind)'),
    createProgram: from<[], number>('uint32_t glCreateProgram()'),
    genTextures: from<Parameters<GenerateObject>>('void glGenTextures(int32_t count, uint32_t *names)'),
    genFramebuffers: from<Parameters<GenerateObject>>('void glGenFramebuffers(int32_t count, uint32_t *names)'),
    genVertexArrays: from<Parameters<GenerateObject>>('void glGenVertexArrays(int32_t count, uint32_t *names)'),
    deleteTextures: from<Parameters<DeleteObject>>('void glDeleteTextures(int32_t count, const uint32_t *names)'),
    deleteFramebuffers: from<Parameters<DeleteObject>>('void glDeleteFramebuffers(int32_t count, const uint32_t *names)'),
    shaderSource: from<[number, number, string[], null]>(
      'void glShaderSource(uint32_t shader, int32_t count, const char **source, const int32_t *lengths)'),
    compileShader: from<[number]>('void glCompileShader(uint32_t shader)'),
    linkProgram: from<[number]>('void glLinkProgram(uint32_t program)'),
    getShaderiv: from<Parameters<StatusQuery>>('void glGetShaderiv(uint32_t shader, uint32_t pname, int32_t *value)'),
    getProgramiv: from<Parameters<StatusQuery>>('void glGetProgramiv(uint32_t program, uint32_t pname, int32_t *value)'),
    getShaderLog: from<Parameters<LogQuery>>(
      'void glGetShaderInfoLog(uint32_t shader, int32_t size, int32_t *length, char *log)'),
    getProgramLog: from<Parameters<LogQuery>>(
      'void glGetProgramInfoLog(uint32_t program, int32_t size, int32_t *length, char *log)'),
    getUniformLocation: from<[number, string], number>('int32_t glGetUniformLocation(uint32_t program, str name)'),
    texImage2D: from<[number, number, number, number, number, number, number, number, Memory]>(
      'void glTexImage2D(uint32_t target, int32_t level, int32_t internal, int32_t width, int32_t height, int32_t border, uint32_t format, uint32_t type, const void *data)'),
    drawBuffers: from<[number, Uint32Array]>('void glDrawBuffers(int32_t count, const uint32_t *buffers)'),
    checkFramebufferStatus: from<[number], number>('uint32_t glCheckFramebufferStatus(uint32_t target)'),
    uniformMatrix4fv: from<[number, number, number, Float32Array]>(
      'void glUniformMatrix4fv(int32_t location, int32_t count, uint8_t transpose, const float *value)'),
    uniform2fv: from<[number, number, Float32Array]>('void glUniform2fv(int32_t location, int32_t count, const float *value)'),
    uniform3fv: from<[number, number, Float32Array]>('void glUniform3fv(int32_t location, int32_t count, const float *value)'),
    uniform4fv: from<[number, number, Float32Array]>('void glUniform4fv(int32_t location, int32_t count, const float *value)'),
  };
}

export class GlesReplay {
  readonly info: {renderer: string; version: string; samples: number; pointLimit: number; egl: string};
  private readonly api: ReturnType<typeof bindGles>;
  private readonly objects = new Map<number, number>();

  constructor(library: Library, egl: string) {
    this.api = bindGles(library);
    const renderer = this.api.getString(0x1f01);
    const version = this.api.getString(0x1f02);
    assert(renderer && version, 'GLES context did not report renderer/version');
    const points = new Float32Array(2);
    const samples = new Int32Array(1);
    this.api.getFloat(0x846d, points);
    this.api.getInt(0x80a9, samples);
    this.info = {renderer, version, samples: samples[0], pointLimit: points[1], egl};
  }

  private object(handle: number | null): number {
    if (handle === null) return 0;
    const value = this.objects.get(handle);
    assert(value !== undefined, 'Unknown WebGL handle ' + handle);
    return value;
  }

  private generate(handle: number, generate: GenerateObject): void {
    const names = new Uint32Array(1);
    generate(1, names);
    assert(names[0], 'GLES returned an empty object name');
    this.objects.set(handle, names[0]);
  }

  private remove(handle: number | null, remove: DeleteObject): void {
    if (handle === null) return;
    remove(1, Uint32Array.of(this.object(handle)));
    this.objects.delete(handle);
  }

  private checkStatus(object: number, parameter: number, getStatus: StatusQuery, getLog: LogQuery): void {
    const success = new Int32Array(1);
    getStatus(object, parameter, success);
    if (success[0]) return;
    const text = Buffer.alloc(8192);
    getLog(object, text.length, null, text);
    throw Error('GLES shader/program failed: ' + text.toString('utf8', 0, text.indexOf(0)));
  }

  private execute(command: GLCommand): void {
    const api = this.api;
    const h = (handle: number | null) => this.object(handle);
    switch (command[0]) {
      case 'activeTexture': api.activeTexture(command[1]); break;
      case 'attachShader': api.attachShader(h(command[1]), h(command[2])); break;
      case 'bindFramebuffer': api.bindFramebuffer(command[1], h(command[2])); break;
      case 'bindTexture': api.bindTexture(command[1], h(command[2])); break;
      case 'bindVertexArray': api.bindVertexArray(h(command[1])); break;
      case 'blendEquation': api.blendEquation(command[1]); break;
      case 'blendFunc': api.blendFunc(command[1], command[2]); break;
      case 'clear': api.clear(command[1]); break;
      case 'clearColor': api.clearColor(command[1], command[2], command[3], command[4]); break;
      case 'depthFunc': api.depthFunc(command[1]); break;
      case 'disable': api.disable(command[1]); break;
      case 'drawArrays': api.drawArrays(command[1], command[2], command[3]); break;
      case 'drawArraysInstanced': api.drawArraysInstanced(command[1], command[2], command[3], command[4]); break;
      case 'enable': api.enable(command[1]); break;
      case 'framebufferTexture2D': api.framebufferTexture2D(command[1], command[2], command[3], h(command[4]), command[5]); break;
      case 'generateMipmap': api.generateMipmap(command[1]); break;
      case 'readBuffer': api.readBuffer(command[1]); break;
      case 'texParameteri': api.texParameteri(command[1], command[2], command[3]); break;
      case 'uniform1f': api.uniform1f(h(command[1]), command[2]); break;
      case 'uniform1i': api.uniform1i(h(command[1]), command[2]); break;
      case 'useProgram': api.useProgram(h(command[1])); break;
      case 'viewport': api.viewport(command[1], command[2], command[3], command[4]); break;
      case 'createShader': this.objects.set(command[1], api.createShader(command[2])); break;
      case 'createProgram': this.objects.set(command[1], api.createProgram()); break;
      case 'createTexture': this.generate(command[1], api.genTextures); break;
      case 'createFramebuffer': this.generate(command[1], api.genFramebuffers); break;
      case 'createVertexArray': this.generate(command[1], api.genVertexArrays); break;
      case 'deleteTexture': this.remove(command[1], api.deleteTextures); break;
      case 'deleteFramebuffer': this.remove(command[1], api.deleteFramebuffers); break;
      case 'shaderSource': api.shaderSource(h(command[1]), 1, [command[2]], null); break;
      case 'compileShader':
        api.compileShader(h(command[1]));
        this.checkStatus(h(command[1]), 0x8b81, api.getShaderiv, api.getShaderLog);
        break;
      case 'linkProgram':
        api.linkProgram(h(command[1]));
        this.checkStatus(h(command[1]), 0x8b82, api.getProgramiv, api.getProgramLog);
        break;
      case 'getUniformLocation': this.objects.set(command[1], api.getUniformLocation(h(command[2]), command[3])); break;
      case 'texImage2D': api.texImage2D(command[1], command[2], command[3], command[4], command[5], command[6], command[7], command[8], command[9]); break;
      case 'drawBuffers': api.drawBuffers(command[1].length, Uint32Array.from(command[1])); break;
      case 'checkFramebufferStatus': {
        const status = api.checkFramebufferStatus(command[1]);
        assert.equal(status, 0x8cd5, 'Incomplete framebuffer: 0x' + status.toString(16));
        break;
      }
      case 'uniformMatrix4fv': api.uniformMatrix4fv(h(command[1]), command[3].length / 16, Number(command[2]), command[3]); break;
      case 'uniform2fv': api.uniform2fv(h(command[1]), command[2].length / 2, Float32Array.from(command[2])); break;
      case 'uniform3fv': api.uniform3fv(h(command[1]), command[2].length / 3, Float32Array.from(command[2])); break;
      case 'uniform4fv': api.uniform4fv(h(command[1]), command[2].length / 4, Float32Array.from(command[2])); break;
      default: {
        const unhandled: never = command;
        throw Error('Unhandled GL call ' + String(unhandled));
      }
    }
  }

  replay(commands: GLCommand[]): void {
    for (const command of commands) this.execute(command);
    this.finish();
  }

  private finish(): void {
    this.api.finish();
    const error = this.api.getError();
    assert.equal(error, 0, 'GLES error 0x' + error.toString(16));
  }

  capture([width, height]: Framebuffer): Uint8Array {
    const rgba = new Uint8Array(width * height * 4);
    this.api.readPixels(0, 0, width, height, 0x1908, 0x1401, rgba);
    this.finish();
    return rgba;
  }
}
