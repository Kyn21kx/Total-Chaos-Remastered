#!/usr/bin/env python3
"""
Builds the game for the web (WebAssembly + WebGL2 + WebAudio) into dist/wasm.

    python build_wasm.py            # build
    python build_wasm.py --serve    # build, then serve dist/wasm on http://localhost:8000

Requirements
  * Jai compiler     -- found via --jai, $JAI_PATH, `jai`/`jai.exe` on PATH (a jai.bat wrapper is followed),
                        or common install locations.
  * Emscripten SDK   -- only its LLVM/Binaryen tools are used (clang for stb_truetype, wasm-opt for
                        Asyncify). Found via --emsdk, $EMSDK, or emsdk directories on PATH.

How it works
  Jai can target wasm64 directly, but the stock platform modules (Window_Creation, Input, Simp's GL
  context, Sound_Player, freetype, File, System, Basic's clock) have no browser backend. This script:
    1. Copies the installed Basic, Input, File, System, Simp and stb_image* modules into
       .build/wasm/modules and patches in WASM branches (so local edits to those modules, e.g. Simp's
       shaders, carry over to the web build). Nothing in the Jai install or the game source is modified.
    2. Generates Wasm_GL, which binds the GL module's procedure table to WebGL2 functions in runtime.js.
    3. Adds wasm/modules (Window_Creation, Sound_Player, freetype shim on stb_truetype, Thread stub,
       allocator, platform layer).
    4. Compiles stb_truetype for wasm64, compiles the game with wasm/build.jai,
    5. Runs Binaryen's Asyncify so the game's blocking `while` main loop yields to the browser in
       Simp.swap_buffers(), then
    6. Copies the web runtime and assets into dist/wasm.

  The page needs a browser with WebAssembly Memory64 (Chrome/Edge 133+, Firefox 134+), served over HTTP.
"""

import argparse
import functools
import http.server
import json
import os
import re
import shutil
import socketserver
import subprocess
import sys
from pathlib import Path

ROOT        = Path(__file__).resolve().parent
WASM_SRC    = ROOT / "wasm"
BUILD_DIR   = ROOT / ".build" / "wasm"
GEN_MODULES = BUILD_DIR / "modules"
DIST_DIR    = ROOT / "dist" / "wasm"

ENTRY_FILE  = ROOT / "test.jai"
ASSETS_DIR  = ROOT / "assets"
ASSET_SKIP_SUFFIXES = {".asd"}             # Ableton analysis files, not game data.
AUDIO_SUFFIXES      = {".wav", ".ogg", ".mp3"}

EXE = ".exe" if os.name == "nt" else ""


class BuildError(Exception):
    pass


def log(msg):
    print(f"[build_wasm] {msg}", flush=True)


def run(cmd, **kwargs):
    log("$ " + " ".join(str(c) for c in cmd))
    result = subprocess.run([str(c) for c in cmd], **kwargs)
    if result.returncode != 0:
        raise BuildError(f"command failed with exit code {result.returncode}: {cmd[0]}")
    return result


# --------------------------------------------------------------------------------------------
# Tool discovery
# --------------------------------------------------------------------------------------------

def find_jai(explicit):
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    if os.environ.get("JAI_PATH"):
        p = Path(os.environ["JAI_PATH"])
        candidates += [p, p / "bin" / f"jai{EXE}"]

    for name in (f"jai{EXE}", "jai", "jai.bat", "jai.cmd"):
        found = shutil.which(name)
        if not found:
            continue
        found = Path(found)
        if found.suffix.lower() in (".bat", ".cmd"):
            # Follow a wrapper script to the real compiler.
            text = found.read_text(errors="ignore")
            for m in re.finditer(r'"?([A-Za-z]:[^"\r\n%]*?jai[^"\\/\r\n]*\.exe)"?', text):
                candidates.append(Path(m.group(1)))
        else:
            candidates.append(found)

    home = Path.home()
    candidates += [home / "Tools" / "jai" / "bin" / f"jai{EXE}", home / "jai" / "bin" / f"jai{EXE}",
                   Path("C:/jai/bin/jai.exe"), Path("/opt/jai/bin/jai-linux"), home / "jai" / "bin" / "jai-linux"]

    for c in candidates:
        if c.is_dir():
            c = c / "bin" / f"jai{EXE}"
        if c.is_file():
            jai = c.resolve()
            root = jai.parent.parent
            if (root / "modules" / "Basic").is_dir():
                return jai, root
    raise BuildError("Could not find the Jai compiler. Pass --jai <path to jai.exe> or set JAI_PATH.")


def find_emsdk_bin(explicit):
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    if os.environ.get("EMSDK"):
        candidates.append(Path(os.environ["EMSDK"]))
    for entry in os.environ.get("PATH", "").split(os.pathsep):
        if "emsdk" in entry.lower():
            p = Path(entry)
            candidates += [p, p.parent, p.parent.parent]
    candidates += [Path.home() / "emsdk", Path.home() / "Personal" / "emsdk"]

    for c in candidates:
        for bin_dir in (c / "upstream" / "bin", c / "bin", c):
            if (bin_dir / f"wasm-opt{EXE}").is_file() and (bin_dir / f"clang{EXE}").is_file():
                return bin_dir.resolve()

    # Fall back to tools that are on PATH individually.
    clang, wasm_opt = shutil.which("clang"), shutil.which("wasm-opt")
    if clang and wasm_opt and Path(clang).parent == Path(wasm_opt).parent:
        return Path(clang).parent
    raise BuildError("Could not find the Emscripten SDK (need clang + wasm-opt from emsdk/upstream/bin). "
                     "Pass --emsdk <path> or set EMSDK.")


# --------------------------------------------------------------------------------------------
# Patched copies of upstream modules
# --------------------------------------------------------------------------------------------

def patch(path, pattern, replacement, what, flags=re.S):
    text = path.read_text(encoding="utf-8")
    new_text, count = re.subn(pattern, replacement, text, count=1, flags=flags)
    if count != 1:
        raise BuildError(f"Could not apply WASM patch '{what}' to {path}. "
                         f"The installed module changed; update the patch in build_wasm.py.")
    path.write_text(new_text, encoding="utf-8")


def copy_module(jai_root, name):
    src = jai_root / "modules" / name
    dst = GEN_MODULES / name
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns("examples", "*.dll", "*.lib", "*.so", "*.a", "*.dylib"))
    return dst


def generate_basic(jai_root):
    dst = copy_module(jai_root, "Basic")
    shutil.copy(WASM_SRC / "patches" / "Basic" / "wasm.jai", dst / "wasm.jai")
    patch(dst / "module.jai", r"#if OS == \{(\s*)case \.WINDOWS;(\s*)#load \"windows\.jai\";",
          '#if OS == {\\1case .WASM;      #load "wasm.jai";  // Added by build_wasm.py\\1case .WINDOWS;\\2#load "windows.jai";',
          "Basic OS backend")


def generate_input(jai_root):
    dst = copy_module(jai_root, "Input")
    shutil.copy(WASM_SRC / "patches" / "Input" / "wasm.jai", dst / "wasm.jai")
    patch(dst / "module.jai", r"(#if OS == \.WINDOWS \{\s*#load \"windows\.jai\";)",
          '#if OS == .WASM {\n    #load "wasm.jai";  // Added by build_wasm.py\n} else \\1', "Input backend")


def generate_file(jai_root):
    dst = copy_module(jai_root, "File")
    shutil.copy(WASM_SRC / "patches" / "File" / "wasm.jai", dst / "wasm.jai")
    patch(dst / "module.jai", r"#if OS == \{(\s*)case \.WINDOWS;",
          r'#if OS == {\1case .WASM;       #load "wasm.jai";  // Added by build_wasm.py\1case .WINDOWS;',
          "File OS backend")


def generate_system(jai_root):
    """System is a single-file module; put a WASM branch in front of its per-OS #if chain."""
    dst = GEN_MODULES / "System.jai"
    shutil.copy(jai_root / "modules" / "System.jai", dst)
    branch = (WASM_SRC / "patches" / "System" / "wasm_branch.jai").read_text(encoding="utf-8").rstrip()
    patch(dst, r"\n#if OS == \.WINDOWS \{(\s*)#scope_file",
          lambda m: "\n" + branch + " #if OS == .WINDOWS {" + m.group(1) + "#scope_file", "System OS backend")


def generate_stb_image_modules(jai_root):
    """stb_image* ship no wasm libraries. The game loads no images, so make their procedures plain
    imports: anything that gets referenced must then be provided by runtime.js (verify() checks)."""
    for name in ("stb_image", "stb_image_write", "stb_image_resize"):
        dst = copy_module(jai_root, name)
        for f in (dst / "module.jai", dst / "bindings.jai"):
            text = f.read_text(encoding="utf-8")
            text = re.sub(r"#foreign\s+" + name + r"\b", "#foreign", text)
            text = re.sub(r"\s*#elsewhere\s+" + name + r"\b", "", text)
            filler = "#scope_module\n    FILE :: void;" if f.name == "module.jai" else "// WASM: procedures are JS imports."
            text = text.replace("#assert false;", filler)
            f.write_text(text, encoding="utf-8")


def generate_simp(jai_root):
    dst = copy_module(jai_root, "Simp")
    module, gl = dst / "module.jai", dst / "backend" / "gl.jai"

    patch(module,
          r"(get_render_dimensions :: \(window: Window_Type\) -> \(width: s32, height: s32\) \{\s*?\n)(\s*)#if OS == \.WINDOWS \{",
          "\\1\\2#if OS == .WASM {\n\\2    return wasm_canvas_width(), wasm_canvas_height();\n\\2} else #if OS == .WINDOWS {",
          "Simp.get_render_dimensions")
    with module.open("a", encoding="utf-8") as f:
        f.write('\n#scope_module\n#if OS == .WASM {  // Added by build_wasm.py\n'
                '    #import "Wasm_Platform";\n    Wasm_GL :: #import "Wasm_GL";\n}\n')

    patch(gl, r"#if OS == \.WINDOWS \{(\s*)hglrc, hdc",
          "#if OS == .WASM {\\1the_gl_context = 1;\n        } else #if OS == .WINDOWS {\\1hglrc, hdc",
          "Simp GL context creation")
    patch(gl, r"#if OS != \.ANDROID \{([^\n]*\n\s*)gl_load\(\*gl\);",
          "#if OS == .WASM {\n            Wasm_GL.wasm_gl_load();\n        } else #if OS != .ANDROID {\\1gl_load(*gl);",
          "Simp GL procedure loading")
    patch(gl, r"#if OS == \.WINDOWS \{(\s*)the_gl_context: HGLRC;",
          "#if OS == .WASM {\\1the_gl_context: s64;\n} else #if OS == .WINDOWS {\\1the_gl_context: HGLRC;",
          "Simp GL context globals")
    patch(gl, r"#if OS == \.WINDOWS \{(\s*)dc := GetDC\(window\);(\s*)SwapBuffers\(dc\);",
          "#if OS == .WASM {\\1wasm_swap_buffers();\n    } else #if OS == .WINDOWS {\\1dc := GetDC(window);\\2SwapBuffers(dc);",
          "Simp.swap_buffers")
    patch(gl, r"#if OS == \.WINDOWS \{(\s*)success := wglMakeCurrent",
          "#if OS == .WASM {\n            // Single WebGL context; nothing to make current.\n        } else #if OS == .WINDOWS {\\1success := wglMakeCurrent",
          "Simp make-current")
    patch(gl, r"#if OS == \.WINDOWS \{(\s*)Backend_Platform_Specific :: struct \{ ?\}",
          "#if OS == .WASM {\\1Backend_Platform_Specific :: struct { }\\1Window_Info_Platform_Specific :: struct { }\n"
          "} else #if OS == .WINDOWS {\\1Backend_Platform_Specific :: struct { }",
          "Simp platform structs")
    # Use the GLES shader prefixes (#version 300 es). runtime.js also converts any remaining desktop GLSL.
    patch(gl, r"#if OS == \.ANDROID \{(\s*)PREFIX_V",
          "#if OS == .ANDROID || OS == .WASM {\\1PREFIX_V", "Simp shader prefixes")


def generate_wasm_gl(jai_root, sources):
    """Binds every GL procedure the program mentions to a JS import of the same name."""
    gl_dir = jai_root / "modules" / "GL"
    glad = (gl_dir / "glad_core.jai").read_text(encoding="utf-8", errors="ignore")
    m = re.search(r"GL_Procedures :: struct[^{]*\{(.*?)\n\}", glad, re.S)
    if not m:
        raise BuildError("Could not find GL_Procedures in the GL module.")
    signatures = {}
    for line in m.group(1).splitlines():
        sm = re.match(r"\s*(gl[A-Z]\w*)\s*:\s*(\(.*\)(?:\s*->\s*[^#]+?)?)\s*#c_call\s*;", line)
        if sm:
            signatures.setdefault(sm.group(1), sm.group(2).strip())

    used = set()
    for src in sources:
        used |= set(re.findall(r"\b(gl[A-Z]\w*)\b", src.read_text(encoding="utf-8", errors="ignore")))
    used |= {"glGetError", "glGetIntegerv"}
    names = sorted(n for n in used if n in signatures)

    out = ["// Generated by build_wasm.py -- do not edit.",
           "// Points the GL module's procedure table at WebGL2 implementations in runtime.js.", "",
           '#import "GL";', "", "wasm_gl_load :: () {"]
    out += [f"    gl.{n} = wasm_{n};" for n in names]
    out += ["}", "", "#scope_file", ""]
    out += [f'wasm_{n} :: {signatures[n]} #foreign "{n}";' for n in names]
    (GEN_MODULES / "Wasm_GL").mkdir(parents=True, exist_ok=True)
    (GEN_MODULES / "Wasm_GL" / "module.jai").write_text("\n".join(out) + "\n", encoding="utf-8")
    return names


# --------------------------------------------------------------------------------------------
# Build steps
# --------------------------------------------------------------------------------------------

def compile_c(emsdk_bin):
    obj = BUILD_DIR / "stbtt_wasm.o"
    run([emsdk_bin / f"clang{EXE}", "--target=wasm64", "-O2", "-mbulk-memory", "-nostdlib", "-ffreestanding",
         "-c", WASM_SRC / "c" / "stbtt_wasm.c", "-o", obj])
    return obj


def compile_jai(jai, jai_root, objects):
    out_dir = BUILD_DIR / "out"
    out_dir.mkdir(parents=True, exist_ok=True)
    walloc = jai_root / "examples" / "wasm" / "walloc.o"
    if not walloc.is_file():
        raise BuildError(f"Missing {walloc} (ships with the Jai compiler's wasm example).")
    cmd = [jai, "-quiet", WASM_SRC / "build.jai", "-",
           ENTRY_FILE.as_posix(), out_dir.as_posix() + "/", GEN_MODULES.as_posix(), walloc.as_posix()]
    cmd += [o.as_posix() for o in objects]
    run(cmd, cwd=ROOT)
    wasm = out_dir / "main.wasm"
    if not wasm.is_file():
        raise BuildError("The Jai compiler did not produce main.wasm.")
    return wasm


def asyncify(emsdk_bin, wasm_in, wasm_out):
    run([emsdk_bin / f"wasm-opt{EXE}", wasm_in, "-o", wasm_out,
         "--enable-memory64", "--enable-bulk-memory", "--enable-sign-ext", "--enable-mutable-globals",
         "--enable-nontrapping-float-to-int",
         "--asyncify",
         "--pass-arg=asyncify-imports@env.wasm_swap_buffers",
         "--pass-arg=asyncify-ignore-indirect",
         "-O2"])


def copy_web_files():
    if DIST_DIR.exists():
        shutil.rmtree(DIST_DIR)
    DIST_DIR.mkdir(parents=True)
    for f in (WASM_SRC / "web").iterdir():
        shutil.copy(f, DIST_DIR / f.name)

    audio = []
    for src in sorted(ASSETS_DIR.rglob("*")):
        if not src.is_file() or src.suffix.lower() in ASSET_SKIP_SUFFIXES:
            continue
        rel = src.relative_to(ROOT).as_posix()
        dst = DIST_DIR / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        if src.suffix.lower() in AUDIO_SUFFIXES:
            audio.append(rel)
    (DIST_DIR / "manifest.json").write_text(json.dumps({"preload_audio": audio}, indent=2), encoding="utf-8")


def verify(wasm_path, gl_names):
    """Static checks on the final module: header, Memory64, exports, and that every import is implemented."""
    data = wasm_path.read_bytes()
    if data[:4] != b"\0asm":
        raise BuildError("main.wasm is not a WebAssembly module.")

    imports, exports, memory64 = parse_wasm_interface(data)
    if not memory64:
        raise BuildError("main.wasm does not use Memory64; the Jai backend output is unexpected.")
    for needed in ("main", "memory", "wasm_asyncify_data", "asyncify_start_unwind", "asyncify_stop_unwind",
                   "asyncify_start_rewind", "asyncify_stop_rewind"):
        if needed not in exports:
            raise BuildError(f"main.wasm is missing the export '{needed}'.")

    runtime = (DIST_DIR / "runtime.js").read_text(encoding="utf-8")
    implemented = set(re.findall(r"^\s*(\w+)\s*(?::|\()", runtime, re.M))
    missing = sorted(name for module, name in imports if module == "env" and name not in implemented)
    if missing:
        raise BuildError("runtime.js does not implement these imports: " + ", ".join(missing))

    log(f"verified: {len(data) / 1e6:.2f} MB, {len(imports)} imports (all implemented), "
        f"{len(gl_names)} GL procedures bound, Memory64 + Asyncify exports present")


def parse_wasm_interface(data):
    def leb(pos):
        result = shift = 0
        while True:
            b = data[pos]; pos += 1
            result |= (b & 0x7F) << shift; shift += 7
            if b < 0x80:
                return result, pos

    def name(pos):
        n, pos = leb(pos)
        return data[pos:pos + n].decode("utf-8"), pos + n

    def limits(pos):
        flags = data[pos]; pos += 1
        _, pos = leb(pos)
        if flags & 1:
            _, pos = leb(pos)
        return flags, pos

    imports, exports, memory64 = [], set(), False
    pos = 8
    while pos < len(data):
        section, pos = data[pos], pos + 1
        size, pos = leb(pos)
        end = pos + size
        if section == 2:  # imports
            count, p = leb(pos)
            for _ in range(count):
                module, p = name(p)
                field, p = name(p)
                kind, p = data[p], p + 1
                if kind == 0:   _, p = leb(p)
                elif kind == 1: p += 1; _, p = limits(p)
                elif kind == 2:
                    flags, p = limits(p); memory64 |= bool(flags & 4)
                elif kind == 3: p += 2
                imports.append((module, field))
        elif section == 5:  # memories
            count, p = leb(pos)
            for _ in range(count):
                flags, p = limits(p); memory64 |= bool(flags & 4)
        elif section == 7:  # exports
            count, p = leb(pos)
            for _ in range(count):
                field, p = name(p)
                p += 1
                _, p = leb(p)
                exports.add(field)
        pos = end
    return imports, exports, memory64


def serve(port):
    class Handler(http.server.SimpleHTTPRequestHandler):
        extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                          ".wasm": "application/wasm", ".js": "text/javascript"}

    handler = functools.partial(Handler, directory=str(DIST_DIR))
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    with socketserver.ThreadingTCPServer(("127.0.0.1", port), handler) as httpd:
        log(f"serving {DIST_DIR} at http://localhost:{port}/  (Ctrl+C to stop)")
        httpd.serve_forever()


def main():
    parser = argparse.ArgumentParser(description="Build the game for WebAssembly into dist/wasm.")
    parser.add_argument("--jai", help="path to the Jai compiler (jai.exe)")
    parser.add_argument("--emsdk", help="path to the Emscripten SDK")
    parser.add_argument("--serve", action="store_true", help="serve dist/wasm after building")
    parser.add_argument("--port", type=int, default=8000)
    args = parser.parse_args()

    try:
        jai, jai_root = find_jai(args.jai)
        emsdk_bin = find_emsdk_bin(args.emsdk)
        log(f"jai:   {jai}")
        log(f"emsdk: {emsdk_bin}")

        if BUILD_DIR.exists():
            shutil.rmtree(BUILD_DIR)
        GEN_MODULES.mkdir(parents=True)

        log("generating WASM versions of Basic, Input, File, System, Simp, stb_image*")
        generate_basic(jai_root)
        generate_input(jai_root)
        generate_file(jai_root)
        generate_system(jai_root)
        generate_simp(jai_root)
        generate_stb_image_modules(jai_root)
        sources = list(ROOT.glob("*.jai")) + list((GEN_MODULES / "Simp").rglob("*.jai"))
        gl_names = generate_wasm_gl(jai_root, sources)

        obj = compile_c(emsdk_bin)
        raw_wasm = compile_jai(jai, jai_root, [obj])

        copy_web_files()
        final_wasm = DIST_DIR / "main.wasm"
        asyncify(emsdk_bin, raw_wasm, final_wasm)
        verify(final_wasm, gl_names)
        log(f"done: {DIST_DIR}")
    except BuildError as e:
        print(f"[build_wasm] ERROR: {e}", file=sys.stderr)
        return 1

    if args.serve:
        serve(args.port)
    return 0


if __name__ == "__main__":
    sys.exit(main())
