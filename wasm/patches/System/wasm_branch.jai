#if OS == .WASM {  // Added by build_wasm.py: the browser has no process, user or OS errors.
    OS_Error_Code :: s32;

    get_username :: () -> string, success: bool { return "", false; }
    get_home_directory :: (username := "") -> string, success: bool { return "", false; }
    get_machinename :: () -> string { return "browser"; }

    // Paths are resolved relative to index.html, so the "executable" lives in the page's directory.
    get_path_of_running_executable :: () -> string /* Temporary Storage */ { return "./main.wasm"; }

    get_number_of_processors :: ($type: Processor_Query_Type = .PERFORMANCE_LOGICAL) -> count: s32 { return 1; }

    get_error_value :: () -> OS_Error_Code { return 0; }
    get_error_string :: (error_code: OS_Error_Code) -> string { return "Unknown error"; }
    get_error_value_and_string :: () -> (error_code: OS_Error_Code, description: string) { return 0, "Unknown error"; }
} else
