// WASM backend for the Input module. build_wasm.py #loads this from a copy of the Input module.
// Browser events are queued in runtime.js and drained here once per frame.

update_window_events :: () {
    if !initted {
        initted = true;
        send_key_codes_to_js();
        input_application_has_focus = wasm_has_focus() != 0;
    }

    input_per_frame_event_and_flag_update();

    e: Wasm_Event;
    while wasm_poll_event(*e) {
        if e.kind == {
            case WASM_EVENT_KEY;
                key := cast(Key_Code) e.key;
                if cast(s64) key >= NUM_BUTTON_STATES continue;

                event: Event;
                event.type        = .KEYBOARD;
                event.key_pressed = xx e.pressed;
                event.key_code    = key;
                event.repeat      = e.repeat != 0;
                event.shift_pressed    = (e.modifiers & 1) != 0;
                event.ctrl_pressed     = (e.modifiers & 2) != 0;
                event.alt_pressed      = (e.modifiers & 4) != 0;
                event.cmd_meta_pressed = (e.modifiers & 8) != 0;

                if !event.repeat {
                    input_button_states[key] |= ifx e.pressed then (Key_Current_State.DOWN | .START) else .END;
                }
                array_add(*events_this_frame, event);

            case WASM_EVENT_TEXT;
                event: Event;
                event.type  = .TEXT_INPUT;
                event.utf32 = xx e.utf32;
                array_add(*events_this_frame, event);

            case WASM_EVENT_WHEEL;
                event: Event;
                event.type = .MOUSE_WHEEL;
                event.typical_wheel_delta = 120;
                event.wheel_delta = e.wheel;
                mouse_delta_z += e.wheel;
                array_add(*events_this_frame, event);

            case WASM_EVENT_FOCUS;
                input_application_has_focus = e.pressed != 0;
                if !input_application_has_focus {
                    // Release everything, so keys don't stay stuck while the page is in the background.
                    for * input_button_states if it.* & .DOWN  it.* |= .END;
                }

            case WASM_EVENT_RESIZE;
                record := array_add(*pending_resizes);
                record.window = 1;
                record.width  = e.width;
                record.height = e.height;

            case WASM_EVENT_QUIT;
                event: Event;
                event.type = .QUIT;
                array_add(*events_this_frame, event);
        }
    }
}

#scope_file

initted := false;

send_key_codes_to_js :: () {
    // Order must match KEY_CODE_NAMES in runtime.js.
    codes := s32.[
        xx Key_Code.BACKSPACE, xx Key_Code.TAB, xx Key_Code.ENTER, xx Key_Code.ESCAPE, xx Key_Code.SPACEBAR, xx Key_Code.DELETE,
        xx Key_Code.ARROW_UP, xx Key_Code.ARROW_DOWN, xx Key_Code.ARROW_LEFT, xx Key_Code.ARROW_RIGHT,
        xx Key_Code.PAGE_UP, xx Key_Code.PAGE_DOWN, xx Key_Code.HOME, xx Key_Code.END, xx Key_Code.INSERT,
        xx Key_Code.PAUSE, xx Key_Code.SCROLL_LOCK, xx Key_Code.ALT, xx Key_Code.CTRL, xx Key_Code.SHIFT, xx Key_Code.CMD,
        xx Key_Code.F1, xx Key_Code.PRINT_SCREEN,
        xx Key_Code.MOUSE_BUTTON_LEFT, xx Key_Code.MOUSE_BUTTON_MIDDLE, xx Key_Code.MOUSE_BUTTON_RIGHT,
        xx Key_Code.MOUSE_WHEEL_UP, xx Key_Code.MOUSE_WHEEL_DOWN,
    ];
    wasm_set_key_codes(codes.data, codes.count);
}

#import "Wasm_Platform";
