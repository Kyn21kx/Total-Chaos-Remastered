// WASM backend for the File module. build_wasm.py #loads this from a copy of the File module.
//
// Reads fetch files that sit next to index.html (synchronously, see runtime.js). There is no
// writable file system in the browser: writes go to an in-memory buffer that is dropped on close.

File :: struct {
    name:     string;
    data:     string;
    position: s64;
    writable: bool;
    valid:    bool;
}

file_open :: (name: string, for_writing := false, keep_existing_content := false, log_errors := false) -> File, bool {
    f: File;
    f.name = copy_string(name);
    if for_writing {
        f.writable = true;
        f.valid    = true;
        return f, true;
    }

    data, ok := wasm_read_entire_file(name);
    if !ok {
        if log_errors log_error("Could not open file \"%\" (not found on the server).\n", name);
        free(f.name);
        return .{}, false;
    }
    f.data  = data;
    f.valid = true;
    return f, true;
}

file_close :: (file: *File) {
    free(file.data.data);
    free(file.name.data);
    file.* = .{};
}

is_valid :: (file: File) -> bool {
    return file.valid;
}

file_read :: (f: File, vdata: *void, bytes_to_read: s64) -> (success: bool, total_read: s64) {
    // File is passed by value (as in the native API), so reads always start from the stored position.
    available := f.data.count - f.position;
    count := ifx bytes_to_read < available then bytes_to_read else available;
    if count > 0 memcpy(vdata, f.data.data + f.position, count);
    return count == bytes_to_read, count;
}

file_length :: (file: File) -> s64, bool {
    return file.data.count, file.valid;
}

file_current_position :: (f: File) -> s64, bool {
    return f.position, f.valid;
}

file_set_position :: (f: File, pos: s64) -> bool {
    return false; // File is passed by value; seeking is not supported.
}

read_entire_file :: (f: File, zero_terminated := false) -> string, bool {
    if !f.valid return "", false;
    result := alloc_string(f.data.count + ifx zero_terminated then 1 else 0);
    memcpy(result.data, f.data.data, f.data.count);
    if zero_terminated {
        result.data[f.data.count] = 0;
        result.count -= 1;
    }
    return result, true;
}

file_write :: (file: *File, data: *void, length: s64) -> bool {
    if !file.writable return false;
    return true; // Discarded: the browser has no writable file system.
}

file_delete :: (filename: string) -> bool { return false; }
file_move   :: (name_old: string, name_new: string) -> bool { return false; }

os_make_directory_if_it_does_not_exist :: (name: string) -> directory_now_exists: bool {
    return false;
}

#scope_file
#import "Wasm_Platform";
