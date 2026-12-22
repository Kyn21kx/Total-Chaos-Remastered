// Single-threaded WASM stand-in for the Thread module. The browser build runs on one thread,
// so the synchronization primitives are no-ops and threads cannot be started.

#module_parameters(DO_RACE_DETECTOR := false, LOAD_THREAD_GROUP := false);

Mutex :: struct { initialized: bool; }
init    :: (m: *Mutex, name := "", order: s32 = -1) { m.initialized = true; }
destroy :: (m: *Mutex) { m.initialized = false; }
lock    :: (m: *Mutex) {}
unlock  :: (m: *Mutex) {}

Semaphore :: struct { count: s32; }
init    :: (s: *Semaphore, initial_value: s32 = 0) { s.count = initial_value; }
destroy :: (s: *Semaphore) {}
signal  :: (s: *Semaphore) { s.count += 1; }

Condition_Variable :: struct { dummy: s32; }
init    :: (cv: *Condition_Variable) {}
destroy :: (cv: *Condition_Variable) {}
wake    :: (cv: *Condition_Variable) {}
wake_all :: (cv: *Condition_Variable) {}

Thread_Index :: s64;
Thread_Proc  :: #type (thread: *Thread) -> s64;

Thread :: struct {
    index: Thread_Index;
    proc:  Thread_Proc;
    data:  *void;
}

thread_init :: (thread: *Thread, proc: Thread_Proc, temporary_storage_size: s32 = 16384, starting_storage: *Temporary_Storage = null) -> bool {
    log_error("Threads are not available in the WASM build.\n");
    return false;
}
thread_start  :: (thread: *Thread) {}
thread_deinit :: (thread: *Thread) {}
thread_is_done :: (thread: *Thread, milliseconds: s32 = 0) -> bool { return true; }

get_thread_index :: () -> Thread_Index { return 0; }

#scope_module
#import "Basic";
