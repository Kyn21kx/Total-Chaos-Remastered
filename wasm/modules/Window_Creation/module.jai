// WASM implementation of the Window_Creation API: the "window" is the page's <canvas>.
// The canvas backbuffer keeps the requested size; CSS scales it to fit the browser window.

#module_parameters(DEFAULT_MSAA: s32 = 0);

WT :: #import "Window_Type";
Window_Type :: WT.Window_Type;

DEFAULT_WINDOW_CREATION_COLOR :: float.[.15,.15,.2];

create_window :: (width: int, height: int, window_name: string, window_x := 0, window_y := 0, parent: Window_Type = 0, background_color_rgb := DEFAULT_WINDOW_CREATION_COLOR, wanted_msaa: s32 = DEFAULT_MSAA) -> Window_Type {
    wasm_canvas_create(xx width, xx height, window_name.data, window_name.count);
    return 1;
}

get_mouse_pointer_position :: (window: Window_Type, right_handed: bool) -> x: int, y: int, success: bool {
    x, y := cast(int) wasm_mouse_x(), cast(int) wasm_mouse_y();
    if right_handed y = wasm_canvas_height() - y;
    return x, y, true;
}

get_mouse_pointer_position :: inline (right_handed := false) -> x: int, y: int, success: bool {
    x, y, success := get_mouse_pointer_position(1, right_handed);
    return x, y, success;
}

get_dimensions :: (window: Window_Type, right_handed: bool) -> (x: s32, y: s32, width: s32, height: s32, success := true) {
    return 0, 0, wasm_canvas_width(), wasm_canvas_height();
}

toggle_fullscreen :: (window: Window_Type, desire_fullscreen: bool, saved: *Saved_Window_Info) -> success: bool, width: s32, height: s32 {
    return false, wasm_canvas_width(), wasm_canvas_height();
}

Saved_Window_Info :: struct { dummy: s32; }

#scope_module
#import "Basic";
#import "Wasm_Platform";
