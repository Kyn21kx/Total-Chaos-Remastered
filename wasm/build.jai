// WASM build metaprogram for the game. Normally invoked by build_wasm.py:
//
//     jai wasm/build.jai - <entry.jai> <output_dir> <generated_modules_dir> <object files...>
//
// Jai can only target wasm64 (Memory64). The produced .wasm is post-processed by
// build_wasm.py (Asyncify) so the game's blocking main loop can yield to the browser.

#run {
    set_build_options_dc(.{do_output = false});

    args := get_build_options().compile_time_command_line;
    if args.count < 3 {
        compiler_report("Usage: jai wasm/build.jai - <entry.jai> <output_dir> <generated_modules_dir> [object files...]");
        return;
    }
    entry_file    := args[0];
    output_dir    := args[1];
    generated_dir := args[2];
    objects       := array_view(args, 3);

    w := compiler_create_workspace("Wasm");

    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);

    options.output_type                         = .EXECUTABLE;
    options.backend                             = .LLVM; // WASM requires the LLVM backend.
    options.os_target                           = .WASM;
    options.cpu_target                          = .CUSTOM;
    options.emit_debug_info                     = .NONE;
    options.backtrace_on_crash                  = .OFF; // Not supported on WASM.
    options.output_path                         = output_dir;
    options.intermediate_path                   = tprint("%/../obj", output_dir);
    options.output_executable_name              = "main";
    options.llvm_options.target_system_features = "+bulk-memory";
    options.llvm_options.enable_split_modules   = false;
    options.llvm_options.function_sections      = true;
    options.llvm_options.output_bitcode         = false;
    set_optimization(*options, .OPTIMIZED);

    // Module search order: generated (patched upstream) modules, our wasm platform modules, then the stock ones.
    import_paths: [..] string;
    array_add(*import_paths, generated_dir);
    array_add(*import_paths, tprint("%modules", #filepath));
    for options.import_path array_add(*import_paths, it);
    options.import_path = import_paths;

    STACK_SIZE :: 1024 * 1024;
    linker_args: [..] string;
    array_add(*linker_args, "--stack-first", "-z", tprint("stack-size=%", STACK_SIZE));
    for objects array_add(*linker_args, it);
    options.additional_linker_arguments = linker_args;

    set_build_options(options, w);

    remap_import(w, "*", "Default_Allocator", "Walloc");

    add_build_string("#import \"Wasm_Platform\";", w);
    add_build_file(entry_file, w);
}

#import "Basic";
#import "Compiler";
