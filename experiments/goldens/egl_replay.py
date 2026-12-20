"""Replay the pinned WebGL renderer's frame commands in a native GLES 3 pbuffer."""

import argparse
import base64
import ctypes as c
import json
import os
from pathlib import Path
from time import perf_counter

from png import save

P, I, U, F, B = c.c_void_p, c.c_int, c.c_uint, c.c_float, c.c_ubyte


def bind(lib, name, result, *args):
    function = getattr(lib, name)
    function.restype = result
    function.argtypes = args
    return function


class EGL:
    def __init__(self, width, height):
        angle = os.environ.get("ANGLE_DIR")
        if angle:
            suffix = ".dylib" if os.uname().sysname == "Darwin" else ".so"
            egl = c.CDLL(str(Path(angle) / ("libEGL" + suffix)))
            gles = c.CDLL(str(Path(angle) / ("libGLESv2" + suffix)))
            proc = bind(egl, "eglGetProcAddress", P, c.c_char_p)
            display_fn = c.CFUNCTYPE(P, U, P, P)(proc(b"eglGetPlatformDisplayEXT"))
            # ANGLE_PLATFORM_ANGLE, ANGLE_TYPE_VULKAN, ANGLE_DEVICE_TYPE_SWIFTSHADER.
            display = display_fn(0x3202, None, (I * 5)(0x3203, 0x3450, 0x3209, 0x3487, 0x3038))
        else:
            os.environ["LIBGL_ALWAYS_SOFTWARE"] = "1"
            os.environ["GALLIUM_DRIVER"] = "llvmpipe"
            egl = c.CDLL("libEGL.so.1")
            gles = c.CDLL("libGLESv2.so.2")
            display = bind(egl, "eglGetPlatformDisplay", P, U, P, P)(0x31DD, None, None)
        self.gles = gles
        self.functions = {}
        self.handles = {None: 0}
        major, minor = I(), I()
        assert bind(egl, "eglInitialize", U, P, P, P)(display, c.byref(major), c.byref(minor)), "eglInitialize"
        assert bind(egl, "eglBindAPI", U, U)(0x30A0), "eglBindAPI (GLES)"
        choose = bind(egl, "eglChooseConfig", U, P, P, P, I, P)
        attributes = (I * 17)(0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3025, 24,
                              0x3033, 1, 0x3040, 0x40, 0x3031, 4, 0x3021, 8, 0x3038)
        config, count = P(), I()
        assert choose(display, attributes, c.byref(config), 1, c.byref(count)) and count.value, "multisampled EGL config"
        surface = bind(egl, "eglCreatePbufferSurface", P, P, P, P)(
            display, config, (I * 5)(0x3057, width, 0x3056, height, 0x3038))
        context = bind(egl, "eglCreateContext", P, P, P, P, P)(
            display, config, None, (I * 3)(0x3098, 3, 0x3038))
        assert surface and context, "EGL pbuffer and GLES context"
        assert bind(egl, "eglMakeCurrent", U, P, P, P, P)(display, surface, surface, context), "eglMakeCurrent"
        self.renderer = self.call("GetString", c.c_char_p, (U,), 0x1F01).decode()
        assert any(name in self.renderer.lower() for name in ("swiftshader", "llvmpipe")), self.renderer
        version = self.call("GetString", c.c_char_p, (U,), 0x1F02).decode()
        point_range = (F * 2)()
        self.call("GetFloatv", None, (U, P), 0x846D, point_range)
        samples = I()
        self.call("GetIntegerv", None, (U, P), 0x80A9, c.byref(samples))
        self.info = dict(renderer=self.renderer, version=version, samples=samples.value,
                         pointLimit=point_range[1], egl=f"{major.value}.{minor.value}")

    def call(self, name, result, types, *args):
        if name not in self.functions:
            self.functions[name] = bind(self.gles, "gl" + name, result, *types)
        return self.functions[name](*args)

    def check_status(self, handle, status, kind):
        success = I()
        self.call("Get" + kind + "iv", None, (U, U, P), handle, status, c.byref(success))
        if not success.value:
            message = c.create_string_buffer(8192)
            self.call("Get" + kind + "InfoLog", None, (U, I, P, P), handle, len(message), None, message)
            raise RuntimeError(message.value.decode())

    def replay(self, commands):
        h = self.handles
        for name, args, *out in commands:
            if name in SIMPLE:
                signature = SIMPLE[name]
                values = [h[arg] if code in "hl" else arg for code, arg in zip(signature, args, strict=True)]
                self.call(name[0].upper() + name[1:], None, tuple(TYPES[t] for t in signature), *values)
            elif name in CREATE:
                native = CREATE[name]
                if native.startswith("Gen"):
                    obj = U()
                    self.call(native, None, (I, P), 1, c.byref(obj))
                    h[out[0]] = obj.value
                else:
                    h[out[0]] = self.call(native, U, (U,) * len(args), *args)
            elif name in ("deleteTexture", "deleteFramebuffer"):
                obj = U(h[args[0]])
                self.call("DeleteTextures" if name == "deleteTexture" else "DeleteFramebuffers",
                          None, (I, P), 1, c.byref(obj))
            elif name == "shaderSource":
                shader, source = args
                text = c.c_char_p(source.encode())
                self.call("ShaderSource", None, (U, I, P, P), h[shader], 1, c.byref(text), None)
            elif name in ("compileShader", "linkProgram"):
                obj = h[args[0]]
                if name == "compileShader":
                    self.call("CompileShader", None, (U,), obj)
                    self.check_status(obj, 0x8B81, "Shader")
                else:
                    self.call("LinkProgram", None, (U,), obj)
                    self.check_status(obj, 0x8B82, "Program")
            elif name == "getUniformLocation":
                program, uniform = args
                h[out[0]] = self.call("GetUniformLocation", I, (U, c.c_char_p), h[program], uniform.encode())
            elif name == "texImage2D":
                *params, pixels = args
                data = None if pixels is None else base64.b64decode(pixels["bytes"])
                self.call("TexImage2D", None, (U, I, I, I, I, I, U, U, P), *params, data)
            elif name == "drawBuffers":
                buffers, = args
                self.call("DrawBuffers", None, (I, P), len(buffers), (U * len(buffers))(*buffers))
            elif name == "checkFramebufferStatus":
                status = self.call("CheckFramebufferStatus", U, (U,), *args)
                assert status == 0x8CD5, f"Incomplete framebuffer: 0x{status:x}"
            elif name == "uniformMatrix4fv":
                location, transpose, matrix = args
                self.call("UniformMatrix4fv", None, (I, I, B, P), h[location], len(matrix) // 16,
                          transpose, (F * len(matrix))(*matrix))
            elif name in ("uniform2fv", "uniform3fv", "uniform4fv"):
                location, values = args
                components = int(name[-3])
                self.call("Uniform" + name[-3:], None, (I, I, P), h[location],
                          len(values) // components, (F * len(values))(*values))
            else:
                raise ValueError("Unhandled GL call " + name)
        self.finish()

    def finish(self):
        self.call("Finish", None, ())
        error = self.call("GetError", U, ())
        assert not error, f"GLES error 0x{error:x}"

    def capture(self, path, width, height):
        rgba = (B * (width * height * 4))()
        self.call("ReadPixels", None, (I, I, I, I, U, U, P), 0, 0, width, height,
                  0x1908, 0x1401, rgba)
        self.finish()
        save(path, width, height, bytes(rgba))


TYPES = {"u": U, "i": I, "h": U, "l": I, "f": F}
SIMPLE = {
    "activeTexture": "u", "attachShader": "hh", "bindFramebuffer": "uh", "bindTexture": "uh",
    "bindVertexArray": "h", "blendEquation": "u", "blendFunc": "uu", "clear": "u",
    "clearColor": "ffff", "depthFunc": "u", "disable": "u", "drawArrays": "uii",
    "drawArraysInstanced": "uiii", "enable": "u", "framebufferTexture2D": "uuuhi",
    "generateMipmap": "u", "readBuffer": "u", "texParameteri": "uui", "uniform1f": "lf",
    "uniform1i": "li", "useProgram": "h", "viewport": "iiii",
}
CREATE = {
    "createFramebuffer": "GenFramebuffers", "createProgram": "CreateProgram",
    "createShader": "CreateShader", "createTexture": "GenTextures", "createVertexArray": "GenVertexArrays",
}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("width", type=int)
    parser.add_argument("height", type=int)
    parser.add_argument("--trace", type=Path)
    parser.add_argument("--image", type=Path)
    args = parser.parse_args()
    native = EGL(args.width, args.height)
    report = native.info
    if args.trace:
        trace = json.loads(args.trace.read_text())
        native.replay(trace["initial"])
        frame_times = []
        for frame in trace["warm"]:
            native.replay(frame)
        for frame in trace["static"]:
            start = perf_counter()
            native.replay(frame)
            frame_times.append((perf_counter() - start) * 1000)
        native.capture(args.image, args.width, args.height)
        report["completedMs"] = frame_times
        report["orbitCompletedMs"] = []
        for frame in trace["orbit"]:
            start = perf_counter()
            native.replay(frame)
            report["orbitCompletedMs"].append((perf_counter() - start) * 1000)
    print(json.dumps(report))
