// WASM platform hooks for Basic. build_wasm.py #loads this from a copy of the Basic module.

sleep_milliseconds :: (milliseconds: s32) {
    // Blocking is not possible on the browser's main thread; frames are paced by requestAnimationFrame.
}

set_working_directory :: (s: string) -> bool {
    return true; // Paths are resolved relative to index.html.
}

get_working_directory :: () -> result: string {
    return ".";
}

exit :: (status: s32) {
    wasm_exit(status);
}

current_time_consensus :: () -> Apollo_Time {
    return APOLLO_TIME_FOR_JAN_1_1970 + microseconds_to_apollo(cast(s64) (wasm_epoch_seconds() * 1_000_000.0));
}

current_time_monotonic :: () -> Apollo_Time {
    return microseconds_to_apollo(cast(s64) (wasm_now_seconds() * 1_000_000.0));
}

#scope_file

wasm_exit          :: (status: s32) #foreign;
wasm_now_seconds   :: () -> float64 #foreign;
wasm_epoch_seconds :: () -> float64 #foreign;
