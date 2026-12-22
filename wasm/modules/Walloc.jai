// Default allocator for the WASM build, backed by walloc (https://github.com/wingo/walloc),
// linked in as an object file (the walloc.o shipped with the Jai wasm example).

#scope_module

walloc_malloc :: (size: s64) -> *void #foreign "malloc";
walloc_free   :: (p: *void)          #foreign "free";

#scope_export

allocator_proc :: (mode: Allocator_Mode, requested_size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    if #complete mode == {
        case .STARTUP;      #through;
        case .SHUTDOWN;     #through;
        case .THREAD_START; #through;
        case .THREAD_STOP;
            return null;

        case .ALLOCATE;
            return walloc_malloc(requested_size);

        case .RESIZE;
            result := walloc_malloc(requested_size);
            if result && old_memory {
                size_to_copy := ifx old_size < requested_size then old_size else requested_size;
                if size_to_copy > 0 memcpy(result, old_memory, size_to_copy);
                walloc_free(old_memory);
            }
            return result;

        case .FREE;
            if old_memory walloc_free(old_memory);
            return null;

        case .CREATE_HEAP; #through;
        case .DESTROY_HEAP;
            context.handling_assertion_failure = true;
            context.assertion_failed(#location(), "Walloc does not support multiple heaps.\n");
            context.handling_assertion_failure = false;
            return null;

        case .IS_THIS_YOURS;
            context.handling_assertion_failure = true;
            context.assertion_failed(#location(), "Walloc does not support IS_THIS_YOURS.\n");
            context.handling_assertion_failure = false;
            return null;

        case .CAPS;
            if old_memory { (cast(*string) old_memory).* = CAPS_VERSION_STRING; }
            return cast(*void) (Allocator_Caps.HINT_I_AM_A_GENERAL_HEAP_ALLOCATOR | .FREE | .ACTUALLY_RESIZE);

        case;
            context.handling_assertion_failure = true;
            context.assertion_failed(#location(), "Invalid or corrupt mode passed to Walloc.allocator_proc().\n");
            context.handling_assertion_failure = false;
            return null;
    }
}

#scope_file

CAPS_VERSION_STRING :: "Walloc";
