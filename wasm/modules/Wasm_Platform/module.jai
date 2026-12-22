// Browser platform layer for the WASM build. Every #foreign here is implemented in wasm/web/runtime.js.
//
// ABI notes (wasm64): pointers and s64 arrive in JS as BigInt; s32/u32/float/float64 as Number.

#scope_export

// ---- Window / canvas ------------------------------------------------------------------------

wasm_canvas_create :: (width: s32, height: s32, title: *u8, title_count: s64) #foreign;
wasm_canvas_width  :: () -> s32 #foreign;
wasm_canvas_height :: () -> s32 #foreign;
wasm_mouse_x       :: () -> s32 #foreign;
wasm_mouse_y       :: () -> s32 #foreign;
wasm_has_focus     :: () -> s32 #foreign;

// Ends the frame: the browser presents the canvas and the program resumes on the next
// animation frame. Implemented with Asyncify (build_wasm.py instruments the module).
wasm_swap_buffers :: () #foreign;

// ---- Events ---------------------------------------------------------------------------------

Wasm_Event :: struct {
    kind:      s32; // WASM_EVENT_*
    key:       s32; // Key_Code value
    pressed:   s32;
    repeat:    s32;
    modifiers: s32; // bit 0 shift, 1 ctrl, 2 alt, 3 meta
    utf32:     s32;
    wheel:     s32;
    width:     s32;
    height:    s32;
}

WASM_EVENT_KEY    :: 1;
WASM_EVENT_TEXT   :: 2;
WASM_EVENT_WHEEL  :: 3;
WASM_EVENT_FOCUS  :: 4;
WASM_EVENT_RESIZE :: 5;
WASM_EVENT_QUIT   :: 6;

// Tells JS the numeric values of the non-ASCII Key_Codes, so they are never hard-coded there.
wasm_set_key_codes :: (codes: *s32, count: s32) #foreign;

// Returns 1 and fills 'event' if there was a pending event.
wasm_poll_event :: (event: *Wasm_Event) -> s32 #foreign;

// ---- Time -----------------------------------------------------------------------------------

wasm_now_seconds   :: () -> float64 #foreign; // Monotonic (performance.now()).
wasm_epoch_seconds :: () -> float64 #foreign; // Wall clock (Date.now()).

// ---- Files (synchronous, served over HTTP next to index.html) ---------------------------------

wasm_file_size :: (path: *u8, path_count: s64) -> s64 #foreign; // -1 if missing.
wasm_file_read :: (path: *u8, path_count: s64, dest: *u8, count: s64) #foreign;

wasm_read_entire_file :: (name: string) -> string, bool {
    size := wasm_file_size(name.data, name.count);
    if size < 0 return "", false;
    result: string;
    result.data  = alloc(size + 1);
    result.count = size;
    if size wasm_file_read(name.data, name.count, result.data, size);
    result.data[size] = 0;
    return result, true;
}

// ---- Audio (WebAudio) -----------------------------------------------------------------------

wasm_audio_load        :: (path: *u8, path_count: s64) -> s32 #foreign; // Sound handle, or -1.
wasm_audio_play        :: (sound: s32, loop: s32, gain: float) -> s32 #foreign; // Voice id.
wasm_audio_set_gain    :: (voice: s32, gain: float) #foreign;
wasm_audio_set_loop    :: (voice: s32, loop: s32) #foreign;
wasm_audio_set_paused  :: (voice: s32, paused: s32) #foreign;
wasm_audio_is_finished :: (voice: s32) -> s32 #foreign;
wasm_audio_release     :: (voice: s32) #foreign;

// GL: see the generated Wasm_GL module (build_wasm.py), which binds the GL module's
// procedure table to the WebGL2 implementations in runtime.js.

// ---- Asyncify -------------------------------------------------------------------------------

// Scratch space Asyncify uses to save the call stack while the program is suspended.
// Layout: [u64 current, u64 end, data...]. JS finds it through the exported getter.
ASYNCIFY_STACK_SIZE :: 1024 * 1024;
#scope_file
asyncify_data: [ASYNCIFY_STACK_SIZE] u8 #align 16;
#scope_export

#program_export
wasm_asyncify_data :: () -> *u8 #c_call {
    return asyncify_data.data;
}

#scope_module
#import "Basic";
