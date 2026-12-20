import enums from './gl-enums.json' with {type: 'json'};

// Calls made by the pinned WebGL source, in the order given to the native replayer.
type CreateCommands = {
  createShader: [handle: number, kind: number];
  createProgram: [handle: number];
  createTexture: [handle: number];
  createFramebuffer: [handle: number];
  createVertexArray: [handle: number];
  getUniformLocation: [handle: number, program: number, name: string];
};
type StateCommands = {
  activeTexture: [unit: number];
  attachShader: [program: number, shader: number];
  bindFramebuffer: [target: number, framebuffer: number | null];
  bindTexture: [target: number, texture: number | null];
  bindVertexArray: [vao: number | null];
  blendEquation: [mode: number];
  blendFunc: [source: number, destination: number];
  clear: [mask: number];
  clearColor: [r: number, g: number, b: number, a: number];
  depthFunc: [mode: number];
  disable: [capability: number];
  drawArrays: [mode: number, first: number, count: number];
  drawArraysInstanced: [mode: number, first: number, count: number, instances: number];
  enable: [capability: number];
  framebufferTexture2D: [target: number, attachment: number, textureTarget: number, texture: number | null, level: number];
  generateMipmap: [target: number];
  readBuffer: [source: number];
  texParameteri: [target: number, parameter: number, value: number];
  uniform1f: [location: number, value: number];
  uniform1i: [location: number, value: number];
  useProgram: [program: number | null];
  viewport: [x: number, y: number, width: number, height: number];
};
type Commands = CreateCommands & StateCommands & {
  deleteTexture: [texture: number | null];
  deleteFramebuffer: [framebuffer: number | null];
  shaderSource: [shader: number, source: string];
  compileShader: [shader: number];
  linkProgram: [program: number];
  texImage2D: [target: number, level: number, internal: number, width: number, height: number,
    border: number, format: number, type: number, data: Uint8Array | null];
  drawBuffers: [buffers: number[]];
  checkFramebufferStatus: [target: number];
  uniformMatrix4fv: [location: number, transpose: boolean, values: Float32Array];
  uniform2fv: [location: number, values: number[] | Float32Array];
  uniform3fv: [location: number, values: number[] | Float32Array];
  uniform4fv: [location: number, values: number[] | Float32Array];
};
export type GLCommand = {[K in keyof Commands]: [name: K, ...args: Commands[K]]}[keyof Commands];

const returns: Record<keyof CreateCommands, true> = {
  createShader: true, createProgram: true, createTexture: true, createFramebuffer: true,
  createVertexArray: true, getUniformLocation: true,
};
const queries: Record<string, boolean | string | number | null> = {
  getExtension: null, getError: 0, getShaderParameter: true, getProgramParameter: true,
  getShaderInfoLog: '', getProgramInfoLog: '',
};
export function recordGL(commands: GLCommand[] | undefined, pointLimit: number): object {
  let handle = 0;
  return new Proxy(enums, {
    get(constants, name: string) {
      if (Object.hasOwn(constants, name)) return constants[name as keyof typeof enums];
      if (name === 'getParameter') return (parameter: number) => {
        if (parameter !== enums.ALIASED_POINT_SIZE_RANGE) throw Error('Unsupported GL parameter ' + parameter);
        return [1, pointLimit];
      };
      if (name === 'checkFramebufferStatus') return (target: number) => {
        commands?.push([name, target]);
        return enums.FRAMEBUFFER_COMPLETE;
      };
      if (Object.hasOwn(queries, name)) return () => queries[name];
      if (/^[A-Z]/.test(name)) throw Error('Unknown GL constant ' + name);
      // This is the untyped VM bridge. Snapshot mutable inputs at call time, as WebGL does.
      return (...args: unknown[]) => {
        const result = Object.hasOwn(returns, name) ? ++handle : undefined;
        if (commands) {
          const values = args.map(arg => {
            if (Array.isArray(arg)) return arg.slice();
            if (ArrayBuffer.isView(arg) && 'slice' in arg) {
              return (arg as Uint8Array | Float32Array).slice();
            }
            return arg;
          });
          commands.push((result === undefined ? [name, ...values] : [name, result, ...values]) as GLCommand);
        }
        return result;
      };
    },
  });
}
