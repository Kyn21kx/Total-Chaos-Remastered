// Browser runtime for the Jai WASM build: WebGL2, input, audio and file access for main.wasm.
//
// Every function in `env` is a #foreign procedure on the Jai side (see wasm/modules/Wasm_Platform,
// the generated Wasm_GL module, and the patched Basic/Input/File modules). The module is wasm64,
// so pointers and s64 values arrive here as BigInt.
//
// The game's main loop blocks; build_wasm.py runs Binaryen's Asyncify on main.wasm so that
// wasm_swap_buffers() can unwind the stack, return to the browser, and resume on the next frame.

"use strict";

const JaiWasm = (() => {

let instance = null;
let memory = null;
let canvas = null;
let gl = null;

// ---------------------------------------------------------------------------------------------
// Memory helpers
// ---------------------------------------------------------------------------------------------

let cachedBuffer = null, u8 = null, dv = null;
function views() {
    if (memory.buffer !== cachedBuffer) {
        cachedBuffer = memory.buffer;
        u8 = new Uint8Array(cachedBuffer);
        dv = new DataView(cachedBuffer);
    }
}
const P = (p) => Number(p); // wasm64 pointer (BigInt) -> Number

const decoder = new TextDecoder();
function readString(ptr, count) {
    views();
    const p = P(ptr);
    return decoder.decode(u8.subarray(p, p + Number(count)));
}
function readCString(ptr) {
    views();
    let p = P(ptr), end = p;
    while (u8[end] !== 0) end++;
    return decoder.decode(u8.subarray(p, end));
}
function writeCString(str, ptr, maxBytes) {
    if (!ptr || maxBytes <= 0) return 0;
    views();
    const bytes = new TextEncoder().encode(str);
    const n = Math.min(bytes.length, maxBytes - 1);
    u8.set(bytes.subarray(0, n), P(ptr));
    u8[P(ptr) + n] = 0;
    return n;
}
function bytes(ptr, count) { views(); return u8.subarray(P(ptr), P(ptr) + count); }
function setI32(ptr, v) { views(); dv.setInt32(P(ptr), v, true); }
function getI32(ptr) { views(); return dv.getInt32(P(ptr), true); }
function getU64(ptr) { views(); return dv.getBigUint64(P(ptr), true); }
function setU64(ptr, v) { views(); dv.setBigUint64(P(ptr), BigInt(v), true); }

// ---------------------------------------------------------------------------------------------
// Console output
// ---------------------------------------------------------------------------------------------

let consoleBuffer = "", consoleIsError = false;
function writeConsole(str, isError) {
    if (consoleBuffer && consoleIsError !== isError) flushConsole();
    consoleIsError = isError;
    const lines = (consoleBuffer + str).split("\n");
    consoleBuffer = lines.pop();
    for (const line of lines) (isError ? console.error : console.log)(line);
}
function flushConsole() {
    if (consoleBuffer) (consoleIsError ? console.error : console.log)(consoleBuffer);
    consoleBuffer = "";
}

// ---------------------------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------------------------

const EVENT_KEY = 1, EVENT_TEXT = 2, EVENT_WHEEL = 3, EVENT_FOCUS = 4;
// Must match send_key_codes_to_js() in wasm/patches/Input/wasm.jai.
const KEY_CODE_NAMES = ["Backspace", "Tab", "Enter", "Escape", "Space", "Delete",
    "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "PageUp", "PageDown", "Home", "End", "Insert",
    "Pause", "ScrollLock", "Alt", "Ctrl", "Shift", "Meta", "F1", "PrintScreen",
    "Mouse0", "Mouse1", "Mouse2", "WheelUp", "WheelDown"];
const keyCodes = {};
const eventQueue = [];
let mouseX = 0, mouseY = 0;
let hasFocus = true;

function keyCodeFor(e) {
    const c = e.code;
    let m;
    if ((m = /^Key([A-Z])$/.exec(c))) return m[1].charCodeAt(0);
    if ((m = /^(?:Digit|Numpad)([0-9])$/.exec(c))) return m[1].charCodeAt(0);
    if ((m = /^F([0-9]+)$/.exec(c)) && keyCodes.F1 !== undefined) return keyCodes.F1 + Number(m[1]) - 1;
    const named = {
        Backspace: "Backspace", Tab: "Tab", Enter: "Enter", NumpadEnter: "Enter", Escape: "Escape", Space: "Space",
        Delete: "Delete", ArrowUp: "ArrowUp", ArrowDown: "ArrowDown", ArrowLeft: "ArrowLeft", ArrowRight: "ArrowRight",
        PageUp: "PageUp", PageDown: "PageDown", Home: "Home", End: "End", Insert: "Insert", Pause: "Pause",
        ScrollLock: "ScrollLock", AltLeft: "Alt", AltRight: "Alt", ControlLeft: "Ctrl", ControlRight: "Ctrl",
        ShiftLeft: "Shift", ShiftRight: "Shift", MetaLeft: "Meta", MetaRight: "Meta", PrintScreen: "PrintScreen",
    }[c];
    if (named && keyCodes[named] !== undefined) return keyCodes[named];
    if (e.key && e.key.length === 1) {
        const code = e.key.toUpperCase().charCodeAt(0);
        if (code < 128) return code;
    }
    return 0;
}

function modifiers(e) {
    return (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);
}

function pushKey(key, pressed, repeat, mods) {
    if (key) eventQueue.push({kind: EVENT_KEY, key, pressed: pressed ? 1 : 0, repeat: repeat ? 1 : 0, modifiers: mods});
}

function installInputHandlers() {
    const gameKeys = new Set(["Space", "Tab", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Backspace"]);
    window.addEventListener("keydown", (e) => {
        if (gameKeys.has(e.code) || (e.key && e.key.length === 1 && !e.ctrlKey && !e.metaKey)) e.preventDefault();
        pushKey(keyCodeFor(e), true, e.repeat, modifiers(e));
        if (e.key && [...e.key].length === 1 && !e.ctrlKey && !e.metaKey) {
            eventQueue.push({kind: EVENT_TEXT, utf32: e.key.codePointAt(0)});
        }
    });
    window.addEventListener("keyup", (e) => pushKey(keyCodeFor(e), false, false, modifiers(e)));

    const mouseKey = (button) => keyCodes[["Mouse0", "Mouse1", "Mouse2"][button]];
    const updateMouse = (e) => {
        const r = canvas.getBoundingClientRect();
        mouseX = Math.round((e.clientX - r.left) * canvas.width  / r.width);
        mouseY = Math.round((e.clientY - r.top)  * canvas.height / r.height);
    };
    window.addEventListener("mousemove", updateMouse);
    canvas.addEventListener("mousedown", (e) => { updateMouse(e); e.preventDefault(); pushKey(mouseKey(e.button), true, false, modifiers(e)); });
    window.addEventListener("mouseup",   (e) => { updateMouse(e); pushKey(mouseKey(e.button), false, false, modifiers(e)); });
    canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    canvas.addEventListener("wheel", (e) => {
        e.preventDefault();
        const delta = Math.round(-Math.sign(e.deltaY) * 120);
        if (delta) eventQueue.push({kind: EVENT_WHEEL, wheel: delta});
    }, {passive: false});

    const setFocus = (focused) => {
        if (hasFocus === focused) return;
        hasFocus = focused;
        eventQueue.push({kind: EVENT_FOCUS, pressed: focused ? 1 : 0});
    };
    window.addEventListener("blur",  () => setFocus(false));
    window.addEventListener("focus", () => setFocus(true));
    document.addEventListener("visibilitychange", () => setFocus(!document.hidden));
}

// ---------------------------------------------------------------------------------------------
// Files: fetched synchronously from the server, relative to index.html.
// ---------------------------------------------------------------------------------------------

const fileCache = new Map();
function loadFileSync(path) {
    if (fileCache.has(path)) return fileCache.get(path);
    let data = null;
    try {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", path, false);
        xhr.overrideMimeType("text/plain; charset=x-user-defined");
        xhr.send(null);
        if (xhr.status === 200 || (xhr.status === 0 && xhr.responseText)) {
            const text = xhr.responseText;
            data = new Uint8Array(text.length);
            for (let i = 0; i < text.length; i++) data[i] = text.charCodeAt(i) & 0xff;
        }
    } catch (err) {
        console.error(`Failed to load '${path}':`, err);
    }
    fileCache.set(path, data);
    return data;
}

// ---------------------------------------------------------------------------------------------
// Audio (WebAudio)
// ---------------------------------------------------------------------------------------------

let audioContext = null;
const sounds = [];            // handle -> {path, buffer, promise}
const soundByPath = new Map();
const voices = new Map();     // id -> voice
let nextVoiceId = 1;

function getAudioContext() {
    if (!audioContext) audioContext = new (window.AudioContext || window.webkitAudioContext)();
    return audioContext;
}

function loadSound(path) {
    if (soundByPath.has(path)) return soundByPath.get(path);
    const handle = sounds.length;
    const sound = {path, buffer: null, failed: false, promise: null};
    sounds.push(sound);
    soundByPath.set(path, handle);
    sound.promise = fetch(path)
        .then((r) => { if (!r.ok) throw new Error(`HTTP ${r.status}`); return r.arrayBuffer(); })
        .then((data) => getAudioContext().decodeAudioData(data))
        .then((buffer) => {
            sound.buffer = buffer;
            for (const v of voices.values()) if (v.sound === sound && !v.source && !v.paused && !v.finished) startVoice(v, 0);
        })
        .catch((err) => { sound.failed = true; console.error(`Failed to load audio '${path}':`, err); });
    return handle;
}

function startVoice(v, offset) {
    const ctx = getAudioContext();
    const source = ctx.createBufferSource();
    source.buffer = v.sound.buffer;
    source.loop = v.loop;
    source.connect(v.gain);
    source.onended = () => { if (v.source === source && !v.loop) { v.finished = true; v.source = null; } };
    source.start(0, offset % v.sound.buffer.duration);
    v.source = source;
    v.startTime = ctx.currentTime - offset;
}

function stopVoiceSource(v) {
    if (!v.source) return;
    v.source.onended = null;
    try { v.source.stop(); } catch (_) {}
    v.source.disconnect();
    v.source = null;
}

// ---------------------------------------------------------------------------------------------
// WebGL2 implementation of the GL procedures the program uses
// ---------------------------------------------------------------------------------------------

const GL_BACK = 0x0405, GL_TEXTURE_BINDING_2D = 0x8069,
      GL_INFO_LOG_LENGTH = 0x8B84, GL_UNPACK_ROW_LENGTH = 0x0CF2, GL_TEXTURE_MAX_ANISOTROPY_EXT = 0x84FE,
      GL_FRAMEBUFFER_BINDING = 0x8CA6, GL_CURRENT_PROGRAM = 0x8B8D, GL_ARRAY_BUFFER_BINDING = 0x8894,
      GL_VERTEX_ARRAY_BINDING = 0x85B5, GL_MAJOR_VERSION = 0x821B, GL_MINOR_VERSION = 0x821C;

const glObjects = [null];   // id -> WebGL object; 0 is "none"
function glNew(obj) { if (!obj) return 0; const id = glObjects.length; glObjects.push(obj); obj.__id = id; return id; }
const glGet = (id) => (id ? glObjects[id] : null);
function glFree(id) { if (id) glObjects[id] = null; }
const glId = (obj) => (obj && obj.__id) || 0;

const uniformLocations = [];          // id -> WebGLUniformLocation
const uniformIds = new Map();         // program id -> Map(name -> id)
let unpackRowLength = 0;
let anisotropicExt = null;
let boundFramebuffer = null;
let activeTextureUnit = 0;
const bound2DTextures = [];

function bytesPerPixel(format, type) {
    const channels = {0x1903: 1, 0x8227: 2, 0x1907: 3, 0x1908: 4, 0x1902: 1, 0x84F9: 1, 0x8D94: 1, 0x8228: 2, 0x8D98: 3, 0x8D99: 4}[format] || 4;
    if (type === 0x8363 || type === 0x8033 || type === 0x8034) return 2;                  // packed 16-bit
    if (type === 0x8C3B || type === 0x8C3E || type === 0x8368 || type === 0x84FA) return 4; // packed 32-bit
    const size = {0x1401: 1, 0x1400: 1, 0x1403: 2, 0x1402: 2, 0x140B: 2, 0x1405: 4, 0x1404: 4, 0x1406: 4}[type] || 1;
    return channels * size;
}
function pixelView(type, ptr, byteCount) {
    views();
    const p = P(ptr);
    const copy = (Ctor, size) => (p % size === 0 ? new Ctor(cachedBuffer, p, byteCount / size) : new Ctor(cachedBuffer.slice(p, p + byteCount)));
    if (type === 0x1406) return copy(Float32Array, 4);
    if (type === 0x1403 || type === 0x140B || type === 0x8363 || type === 0x8033 || type === 0x8034) return copy(Uint16Array, 2);
    if (type === 0x1402) return copy(Int16Array, 2);
    if (type === 0x1405 || type === 0x8C3B || type === 0x8C3E || type === 0x8368 || type === 0x84FA) return copy(Uint32Array, 4);
    if (type === 0x1404) return copy(Int32Array, 4);
    if (type === 0x1400) return new Int8Array(cachedBuffer, p, byteCount);
    return new Uint8Array(cachedBuffer, p, byteCount);
}

// Desktop GLSL (330 core) -> GLSL ES 3.00.
function convertShader(src, fixLiterals) {
    let out = src.replace(/^[ \t]*#version[^\n]*\n?/m, "");
    out = out.replace(/precision\s+(lowp|mediump|highp)\s+(float|int)\s*;/g, "");
    // Uniform initializers are not allowed in GLSL ES (WebGL zero-initializes uniforms).
    out = out.replace(/(\buniform\s+\w+\s+\w+)\s*=\s*[^;]+;/g, "$1;");
    if (fixLiterals) {
        // GLSL ES has no implicit int->float conversion. Fix the common cases.
        out = out.replace(/(\bfloat\s+\w+\s*=\s*)(-?\d+)(\s*;)/g, "$1$2.0$3");
        out = out.replace(/(\b\w+(?:\.\w+)?\s*(?:<=|>=|<|>|==|!=)\s*)(-?\d+)(?![\w.])/g, (m, lhs, num) =>
            /\b(?:int|i|j|k|count|index)\b/.test(lhs) ? m : `${lhs}${num}.0`);
    }
    return "#version 300 es\nprecision highp float;\nprecision highp int;\nprecision highp sampler2D;\n" + out;
}

function compileShader(shader, source) {
    for (const fix of [false, true]) {
        gl.shaderSource(shader, convertShader(source, fix));
        gl.compileShader(shader);
        if (gl.getShaderParameter(shader, gl.COMPILE_STATUS)) return;
    }
    console.error("Shader failed to compile:\n" + gl.getShaderInfoLog(shader) + "\n" + convertShader(source, true));
}

const glFunctions = {
    glGetError: () => gl.getError(),
    glViewport: (x, y, w, h) => gl.viewport(x, y, w, h),
    glScissor: (x, y, w, h) => gl.scissor(x, y, w, h),
    glEnable: (cap) => gl.enable(cap),
    glDisable: (cap) => gl.disable(cap),
    glBlendFunc: (s, d) => gl.blendFunc(s, d),
    glBlendFuncSeparate: (a, b, c, d) => gl.blendFuncSeparate(a, b, c, d),
    glBlendEquation: (m) => gl.blendEquation(m),
    glClearColor: (r, g, b, a) => gl.clearColor(r, g, b, a),
    glClear: (mask) => gl.clear(mask),
    glFlush: () => gl.flush(),
    glFinish: () => gl.finish(),
    glDepthFunc: (f) => gl.depthFunc(f),
    glDepthMask: (f) => gl.depthMask(!!f),
    glColorMask: (r, g, b, a) => gl.colorMask(!!r, !!g, !!b, !!a),
    glCullFace: (m) => gl.cullFace(m),
    glFrontFace: (m) => gl.frontFace(m),
    glLineWidth: (w) => gl.lineWidth(w),
    glPixelStorei: (pname, param) => {
        if (pname === GL_UNPACK_ROW_LENGTH) unpackRowLength = param;
        gl.pixelStorei(pname, param);
    },
    glGetIntegerv: (pname, ptr) => {
        let v;
        switch (pname) {
            case GL_TEXTURE_BINDING_2D: case GL_FRAMEBUFFER_BINDING: case GL_CURRENT_PROGRAM:
            case GL_ARRAY_BUFFER_BINDING: case GL_VERTEX_ARRAY_BINDING:
                v = glId(gl.getParameter(pname)); break;
            case GL_MAJOR_VERSION: v = 3; break;
            case GL_MINOR_VERSION: v = 0; break;
            default: {
                const r = gl.getParameter(pname);
                v = typeof r === "number" ? r : (typeof r === "boolean" ? (r ? 1 : 0) : (r && r.length ? r[0] : 0));
            }
        }
        setI32(ptr, v | 0);
    },

    // Buffers / vertex arrays
    glGenBuffers: (n, ptr) => { for (let i = 0; i < n; i++) setI32(ptr + BigInt(4 * i), glNew(gl.createBuffer())); },
    glDeleteBuffers: (n, ptr) => { for (let i = 0; i < n; i++) { const id = getI32(ptr + BigInt(4 * i)); gl.deleteBuffer(glGet(id)); glFree(id); } },
    glBindBuffer: (target, id) => gl.bindBuffer(target, glGet(id)),
    glBufferData: (target, size, data, usage) => {
        if (data) gl.bufferData(target, bytes(data, Number(size)), usage);
        else gl.bufferData(target, Number(size), usage);
    },
    glBufferSubData: (target, offset, size, data) => gl.bufferSubData(target, Number(offset), bytes(data, Number(size))),
    glGenVertexArrays: (n, ptr) => { for (let i = 0; i < n; i++) setI32(ptr + BigInt(4 * i), glNew(gl.createVertexArray())); },
    glBindVertexArray: (id) => gl.bindVertexArray(glGet(id)),
    glEnableVertexAttribArray: (i) => gl.enableVertexAttribArray(i),
    glDisableVertexAttribArray: (i) => gl.disableVertexAttribArray(i),
    glEnableVertexArrayAttrib: (vao, i) => {
        const prev = gl.getParameter(GL_VERTEX_ARRAY_BINDING);
        gl.bindVertexArray(glGet(vao));
        gl.enableVertexAttribArray(i);
        gl.bindVertexArray(prev);
    },
    glVertexAttribPointer: (i, size, type, normalized, stride, offset) => gl.vertexAttribPointer(i, size, type, !!normalized, stride, Number(offset)),
    glDrawArrays: (mode, first, count) => gl.drawArrays(mode, first, count),
    glDrawElements: (mode, count, type, offset) => gl.drawElements(mode, count, type, Number(offset)),
    glMapBuffer: () => { console.error("glMapBuffer is not available in WebGL2."); return 0n; },
    glUnmapBuffer: () => 0,

    // Textures
    glGenTextures: (n, ptr) => { for (let i = 0; i < n; i++) setI32(ptr + BigInt(4 * i), glNew(gl.createTexture())); },
    glDeleteTextures: (n, ptr) => { for (let i = 0; i < n; i++) { const id = getI32(ptr + BigInt(4 * i)); gl.deleteTexture(glGet(id)); glFree(id); } },
    glBindTexture: (target, id) => {
        if (target === gl.TEXTURE_2D) bound2DTextures[activeTextureUnit] = id;
        gl.bindTexture(target, glGet(id));
    },
    glActiveTexture: (unit) => { activeTextureUnit = unit - gl.TEXTURE0; gl.activeTexture(unit); },
    // Desktop GL silently edits the default texture when none is bound; WebGL logs an error instead.
    glTexParameteri: (target, pname, param) => {
        if (target === gl.TEXTURE_2D && !bound2DTextures[activeTextureUnit]) return;
        gl.texParameteri(target, pname, param);
    },
    glTexParameterf: (target, pname, param) => {
        if (target === gl.TEXTURE_2D && !bound2DTextures[activeTextureUnit]) return;
        if (pname === GL_TEXTURE_MAX_ANISOTROPY_EXT && !anisotropicExt) return;
        gl.texParameterf(target, pname, param);
    },
    glTexImage2D: (target, level, internalFormat, w, h, border, format, type, pixels) => {
        if (format === 0x80E1) format = gl.RGBA; // GL_BGRA is not in WebGL; channels will be swapped.
        let data = null;
        if (pixels) {
            const rowPixels = unpackRowLength || w;
            data = pixelView(type, pixels, (rowPixels * (h - 1) + w) * bytesPerPixel(format, type));
        }
        gl.texImage2D(target, level, internalFormat, w, h, border, format, type, data);
    },
    glTexSubImage2D: (target, level, x, y, w, h, format, type, pixels) => {
        const rowPixels = unpackRowLength || w;
        gl.texSubImage2D(target, level, x, y, w, h, format, type, pixelView(type, pixels, (rowPixels * (h - 1) + w) * bytesPerPixel(format, type)));
    },
    glGenerateMipmap: (target) => gl.generateMipmap(target),

    // Framebuffers
    glGenFramebuffers: (n, ptr) => { for (let i = 0; i < n; i++) setI32(ptr + BigInt(4 * i), glNew(gl.createFramebuffer())); },
    glDeleteFramebuffers: (n, ptr) => { for (let i = 0; i < n; i++) { const id = getI32(ptr + BigInt(4 * i)); gl.deleteFramebuffer(glGet(id)); glFree(id); } },
    glBindFramebuffer: (target, id) => { boundFramebuffer = glGet(id); gl.bindFramebuffer(target, boundFramebuffer); },
    glFramebufferTexture2D: (target, attachment, textarget, tex, level) => gl.framebufferTexture2D(target, attachment, textarget, glGet(tex), level),
    glFramebufferTexture: (target, attachment, tex, level) => gl.framebufferTexture2D(target, attachment, gl.TEXTURE_2D, glGet(tex), level),
    glFramebufferTextureLayer: (target, attachment, tex, level, layer) => gl.framebufferTextureLayer(target, attachment, glGet(tex), level, layer),
    glFramebufferRenderbuffer: (target, attachment, rbtarget, rb) => gl.framebufferRenderbuffer(target, attachment, rbtarget, glGet(rb)),
    glDeleteRenderbuffers: (n, ptr) => { for (let i = 0; i < n; i++) { const id = getI32(ptr + BigInt(4 * i)); gl.deleteRenderbuffer(glGet(id)); glFree(id); } },
    glBlitFramebuffer: (a, b, c, d, e, f, g, h, mask, filter) => gl.blitFramebuffer(a, b, c, d, e, f, g, h, mask, filter),
    glDrawBuffer: (buf) => {
        // WebGL2 only has drawBuffers: BACK for the canvas, COLOR_ATTACHMENTi for framebuffers.
        if (boundFramebuffer) gl.drawBuffers([buf === GL_BACK ? gl.COLOR_ATTACHMENT0 : buf]);
        else gl.drawBuffers([buf === 0 ? gl.NONE : gl.BACK]);
    },
    glReadBuffer: (src) => gl.readBuffer(boundFramebuffer ? (src === GL_BACK ? gl.COLOR_ATTACHMENT0 : src) : gl.BACK),
    glReadPixels: (x, y, w, h, format, type, ptr) => gl.readPixels(x, y, w, h, format, type, pixelView(type, ptr, w * h * bytesPerPixel(format, type))),

    // Shaders
    glCreateShader: (type) => glNew(gl.createShader(type)),
    glDeleteShader: (id) => { gl.deleteShader(glGet(id)); glFree(id); },
    glShaderSource: (shader, count, strings, lengths) => {
        let src = "";
        for (let i = 0; i < count; i++) {
            const s = getU64(strings + BigInt(8 * i));
            const len = lengths ? getI32(lengths + BigInt(4 * i)) : -1;
            src += len >= 0 ? readString(s, len) : readCString(s);
        }
        glGet(shader).__source = src;
    },
    glCompileShader: (id) => { const s = glGet(id); compileShader(s, s.__source || ""); },
    glGetShaderiv: (id, pname, ptr) => {
        const s = glGet(id);
        if (pname === GL_INFO_LOG_LENGTH) setI32(ptr, (gl.getShaderInfoLog(s) || "").length + 1);
        else { const v = gl.getShaderParameter(s, pname); setI32(ptr, typeof v === "number" ? v : (v ? 1 : 0)); }
    },
    glGetShaderInfoLog: (id, bufSize, lenPtr, logPtr) => {
        const n = writeCString(gl.getShaderInfoLog(glGet(id)) || "", logPtr, bufSize);
        if (lenPtr) setI32(lenPtr, n);
    },
    glCreateProgram: () => glNew(gl.createProgram()),
    glDeleteProgram: (id) => { gl.deleteProgram(glGet(id)); glFree(id); },
    glAttachShader: (p, s) => gl.attachShader(glGet(p), glGet(s)),
    glLinkProgram: (p) => gl.linkProgram(glGet(p)),
    glGetProgramiv: (id, pname, ptr) => {
        const p = glGet(id);
        if (pname === GL_INFO_LOG_LENGTH) setI32(ptr, (gl.getProgramInfoLog(p) || "").length + 1);
        else { const v = gl.getProgramParameter(p, pname); setI32(ptr, typeof v === "number" ? v : (v ? 1 : 0)); }
    },
    glGetProgramInfoLog: (id, bufSize, lenPtr, logPtr) => {
        const n = writeCString(gl.getProgramInfoLog(glGet(id)) || "", logPtr, bufSize);
        if (lenPtr) setI32(lenPtr, n);
    },
    glUseProgram: (id) => gl.useProgram(glGet(id)),
    glGetAttribLocation: (p, name) => gl.getAttribLocation(glGet(p), readCString(name)),
    glGetUniformLocation: (p, namePtr) => {
        const name = readCString(namePtr);
        let ids = uniformIds.get(p);
        if (!ids) uniformIds.set(p, ids = new Map());
        if (ids.has(name)) return ids.get(name);
        const loc = gl.getUniformLocation(glGet(p), name);
        let id = -1;
        if (loc) { id = uniformLocations.length; uniformLocations.push(loc); }
        ids.set(name, id);
        return id;
    },
    glUniform1i: (loc, v) => gl.uniform1i(uniformLocations[loc] ?? null, v),
    glUniform1f: (loc, v) => gl.uniform1f(uniformLocations[loc] ?? null, v),
    glUniform2f: (loc, x, y) => gl.uniform2f(uniformLocations[loc] ?? null, x, y),
    glUniform3f: (loc, x, y, z) => gl.uniform3f(uniformLocations[loc] ?? null, x, y, z),
    glUniform4f: (loc, x, y, z, w) => gl.uniform4f(uniformLocations[loc] ?? null, x, y, z, w),
    glUniform4fv: (loc, count, ptr) => gl.uniform4fv(uniformLocations[loc] ?? null, pixelView(0x1406, ptr, 16 * count)),
    glUniformMatrix4fv: (loc, count, transpose, ptr) => gl.uniformMatrix4fv(uniformLocations[loc] ?? null, !!transpose, pixelView(0x1406, ptr, 64 * count)),
};

// ---------------------------------------------------------------------------------------------
// Asyncify: suspend in wasm_swap_buffers, resume on the next animation frame.
// ---------------------------------------------------------------------------------------------

const ASYNCIFY_STACK_SIZE = 1024 * 1024; // Must match Wasm_Platform's ASYNCIFY_STACK_SIZE.
let asyncifyData = 0n;
let asyncState = "normal"; // normal | unwinding | rewinding
let onFrame = null;

class ExitSignal { constructor(status) { this.status = status; } }

function swapBuffers() {
    const exports = instance.exports;
    if (asyncState === "rewinding") {
        exports.asyncify_stop_rewind();
        asyncState = "normal";
        return;
    }
    setU64(asyncifyData, asyncifyData + 16n);
    setU64(asyncifyData + 8n, asyncifyData + BigInt(ASYNCIFY_STACK_SIZE));
    exports.asyncify_start_unwind(asyncifyData);
    asyncState = "unwinding";
}

// Frame statistics, handy for profiling: frames run and milliseconds spent inside the game.
const stats = {frames: 0, gameMs: 0};

function runMain(onExit, onError) {
    const exports = instance.exports;
    const t0 = performance.now();
    try {
        exports.main(0, 0n);
        stats.frames++;
        stats.gameMs += performance.now() - t0;
    } catch (e) {
        flushConsole();
        if (e instanceof ExitSignal) onExit(e.status);
        else onError(e);
        return;
    }
    if (asyncState === "unwinding") {
        exports.asyncify_stop_unwind();
        asyncState = "suspended";
        requestAnimationFrame(() => {
            if (onFrame) onFrame();
            exports.asyncify_start_rewind(asyncifyData);
            asyncState = "rewinding";
            runMain(onExit, onError);
        });
    } else {
        flushConsole();
        onExit(0);
    }
}

// ---------------------------------------------------------------------------------------------
// Imports
// ---------------------------------------------------------------------------------------------

const env = {
    // Runtime_Support
    wasm_write_string: (count, data, toStdErr) => writeConsole(readString(data, count), !!toStdErr),
    wasm_debug_break: () => { debugger; },
    wasm_exit: (status) => { throw new ExitSignal(status); },
    memcmp: (a, b, n) => {
        views();
        const pa = P(a), pb = P(b), len = Number(n);
        for (let i = 0; i < len; i++) { const d = u8[pa + i] - u8[pb + i]; if (d) return d; }
        return 0;
    },

    // Math for stb_truetype
    wasm_math_pow: Math.pow,
    wasm_math_fmod: (x, y) => x % y,
    wasm_math_cos: Math.cos,
    wasm_math_acos: Math.acos,

    // Window / canvas
    wasm_canvas_create: (width, height, title, titleCount) => {
        canvas.width = width;
        canvas.height = height;
        document.title = readString(title, titleCount);
        canvas.style.aspectRatio = `${width} / ${height}`;
    },
    wasm_canvas_width: () => canvas.width,
    wasm_canvas_height: () => canvas.height,
    wasm_mouse_x: () => mouseX,
    wasm_mouse_y: () => mouseY,
    wasm_has_focus: () => (hasFocus ? 1 : 0),
    wasm_swap_buffers: swapBuffers,

    // Events
    wasm_set_key_codes: (ptr, count) => { for (let i = 0; i < count; i++) keyCodes[KEY_CODE_NAMES[i]] = getI32(ptr + BigInt(4 * i)); },
    wasm_poll_event: (ptr) => {
        const e = eventQueue.shift();
        if (!e) return 0;
        const fields = [e.kind, e.key || 0, e.pressed || 0, e.repeat || 0, e.modifiers || 0, e.utf32 || 0, e.wheel || 0, e.width || 0, e.height || 0];
        fields.forEach((v, i) => setI32(ptr + BigInt(4 * i), v));
        return 1;
    },

    // Time
    wasm_now_seconds: () => performance.now() / 1000,
    wasm_epoch_seconds: () => Date.now() / 1000,

    // Files
    wasm_file_size: (path, count) => {
        const data = loadFileSync(readString(path, count));
        return BigInt(data ? data.length : -1);
    },
    wasm_file_read: (path, count, dest, size) => {
        const data = loadFileSync(readString(path, count));
        if (data) { views(); u8.set(data.subarray(0, Number(size)), P(dest)); }
    },

    // Audio
    wasm_audio_load: (path, count) => loadSound(readString(path, count)),
    wasm_audio_play: (handle, loop, gainValue) => {
        const sound = sounds[handle];
        if (!sound || sound.failed) return -1;
        const ctx = getAudioContext();
        const gain = ctx.createGain();
        gain.gain.value = gainValue;
        gain.connect(ctx.destination);
        const v = {sound, loop: !!loop, gain, source: null, startTime: 0, offset: 0, paused: false, finished: false};
        const id = nextVoiceId++;
        voices.set(id, v);
        if (sound.buffer) startVoice(v, 0);
        return id;
    },
    wasm_audio_set_gain: (id, value) => { const v = voices.get(id); if (v && v.gain.gain.value !== value) v.gain.gain.value = value; },
    wasm_audio_set_loop: (id, loop) => { const v = voices.get(id); if (v) { v.loop = !!loop; if (v.source) v.source.loop = v.loop; } },
    wasm_audio_set_paused: (id, paused) => {
        const v = voices.get(id);
        if (!v || v.paused === !!paused || v.finished) return;
        v.paused = !!paused;
        if (!v.sound.buffer) return;
        if (v.paused) {
            v.offset = (getAudioContext().currentTime - v.startTime) % v.sound.buffer.duration;
            stopVoiceSource(v);
        } else {
            startVoice(v, v.offset);
        }
    },
    wasm_audio_is_finished: (id) => { const v = voices.get(id); return !v || v.finished ? 1 : 0; },
    wasm_audio_release: (id) => {
        const v = voices.get(id);
        if (!v) return;
        stopVoiceSource(v);
        v.gain.disconnect();
        voices.delete(id);
    },

    ...glFunctions,
};

// ---------------------------------------------------------------------------------------------
// Startup
// ---------------------------------------------------------------------------------------------

function supportsMemory64() {
    // (module (memory i64 1))
    return WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 5, 3, 1, 4, 1]));
}

async function preloadAudio(paths, onProgress) {
    let done = 0;
    await Promise.all(paths.map((p) => sounds[loadSound(p)].promise.then(() => onProgress(++done, paths.length))));
}

async function load({canvas: canvasElement, wasmUrl = "main.wasm", manifestUrl = "manifest.json", onProgress = () => {}}) {
    if (!supportsMemory64()) {
        throw new Error("This browser does not support WebAssembly Memory64 (needed by Jai's wasm64 output). " +
                        "Use a recent Chrome, Edge or Firefox.");
    }
    canvas = canvasElement;
    gl = canvas.getContext("webgl2", {antialias: false, alpha: false, depth: false, stencil: false, premultipliedAlpha: false, preserveDrawingBuffer: false});
    if (!gl) throw new Error("WebGL2 is not available.");
    anisotropicExt = gl.getExtension("EXT_texture_filter_anisotropic");

    const imports = {env: new Proxy(env, {
        get(target, prop) {
            if (prop in target) return target[prop];
            return () => { throw new Error(`main.wasm called '${String(prop)}', which runtime.js does not implement.`); };
        },
    })};

    const manifest = await fetch(manifestUrl).then((r) => (r.ok ? r.json() : {})).catch(() => ({}));
    const [result] = await Promise.all([
        WebAssembly.instantiateStreaming(fetch(wasmUrl), imports),
        preloadAudio(manifest.preload_audio || [], onProgress),
    ]);
    instance = result.instance;
    memory = instance.exports.memory;
    asyncifyData = BigInt(instance.exports.wasm_asyncify_data());
    installInputHandlers();
}

function start({onExit = () => {}, onError = (e) => { throw e; }, onFrameCallback = null} = {}) {
    onFrame = onFrameCallback;
    if (audioContext && audioContext.state === "suspended") audioContext.resume();
    runMain(onExit, onError);
}

return {load, start, getAudioContext, stats};
})();
