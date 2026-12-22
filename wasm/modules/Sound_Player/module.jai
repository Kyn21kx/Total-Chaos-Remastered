// WASM stand-in for the Sound_Player module, playing through WebAudio (see runtime.js).
//
// Mirrors the parts of the Sound_Player API the game uses. Decoding and mixing happen in the
// browser; this side only tracks streams and pushes volume / pause / loop state each update().
// Like the native module, a stream that finishes playing is dropped from the live list.

#module_parameters(VERBOSE := false);

Sound_Category :: enum u32 {
    GENERAL_SFX :: 0;
    AMBIENCES   :: 1;
    FOOTSTEPS   :: 2;
    UI          :: 3;
    MUSIC       :: 4;
}

MAX_SOUND_CATEGORIES :: #run enum_highest_value(Sound_Category) + 1;

Sound_Data :: struct {
    using resource: struct {
        name: string;
        full_path: string;
        loaded := false;
        skip_load := false;
    };

    volume_scale: float = 1;
    wasm_handle: s32 = -1;
}

Sound_Stream :: struct {
    UserFlags :: enum u32 {
        REPEATING              :: 0x1;
        SPATIALIZED            :: 0x2;
        MUSIC                  :: 0x10;
        IS_FOOTSTEP            :: 0x40;
        DO_NOT_KILL            :: 0x80;
        PAUSED_DUE_TO_MENU     :: 0x100;
        WAS_PAUSED_DUE_TO_MENU :: 0x200;
        AMBIENT                :: 0x400;
    }

    user_data_u64:      u64;
    user_data_pointer: *void;
    manager_id: s64;
    entity_id:  s64;
    sound_name: string;

    user_flags: UserFlags;

    sound_data: *Sound_Data;
    category:   Sound_Category;

    universe_volume_scale := 1.0;
    user_volume_scale     := 1.0;

    play_cursor: float64 = 0;
    inaudible   := false;
    rate_scale  := 1.0;

    current_rate: float = 1;
    desired_rate: float = 1;

    wasm_voice: s32 = -1;
}

Output_Device :: struct {
    name: string;
    hints: [] string;
    device_index: s64;
}

Sound_Player_Config :: struct {
    update_from_a_thread := true;
    audible_when_window_is_not_in_focus := false;
    keep_sounds_alive_by_default := true;
    seconds_to_fill_ahead := 2.4 / 60.0;
    set_async_thread_priority: () -> ();
    release_asset: (stream: *Sound_Stream, data: *Sound_Data);
}

master_volume: float = 1;
mix_levels: [MAX_SOUND_CATEGORIES] float = .[1, 1, 1, 1, 1];

get_devices :: () -> [] Output_Device {
    return .[];
}

sound_player_init :: (given_config: Sound_Player_Config) -> bool {
    return true;
}

sound_player_shutdown :: () {
    for live_streams wasm_audio_release(it.wasm_voice);
    array_reset(*live_streams);
}

load_audio_file :: (filename: string, optional := false) -> Sound_Data {
    data: Sound_Data;
    data.name      = copy_string(filename);
    data.full_path = data.name;
    data.wasm_handle = wasm_audio_load(filename.data, filename.count);
    data.loaded = data.wasm_handle >= 0;
    if !data.loaded && !optional log_error("Unable to load audio file '%'.\n", filename);
    return data;
}

make_stream :: (data: *Sound_Data, category := Sound_Category.GENERAL_SFX) -> *Sound_Stream {
    stream := New(Sound_Stream);
    stream.sound_data = data;
    stream.category   = category;
    if data stream.sound_name = data.name;
    return stream;
}

set_repeating :: (stream: *Sound_Stream, repeating: bool) {
    if repeating stream.user_flags |= .REPEATING;
    else         stream.user_flags &= ~.REPEATING;
}

start_playing :: (stream: *Sound_Stream) {
    if !stream || !stream.sound_data || stream.sound_data.wasm_handle < 0 return;
    if stream.wasm_voice >= 0 return; // Already playing.

    stream.wasm_voice = wasm_audio_play(stream.sound_data.wasm_handle, xx ((stream.user_flags & .REPEATING) != 0), get_gain(stream));
    if stream.current_rate == 0 wasm_audio_set_paused(stream.wasm_voice, 1);
    array_add(*live_streams, stream);
}

stop_stream_abruptly :: (stream: *Sound_Stream) {
    if !stream || stream.wasm_voice < 0 return;
    wasm_audio_release(stream.wasm_voice);
    stream.wasm_voice = -1;
    array_unordered_remove_by_value(*live_streams, stream);
}

stop_all_sounds_abruptly :: () {
    for live_streams {
        wasm_audio_release(it.wasm_voice);
        it.wasm_voice = -1;
    }
    array_reset(*live_streams);
}

set_master_volume :: (value: float) {
    master_volume = value;
}

update :: () {
    for stream: live_streams {
        voice := stream.wasm_voice;

        if wasm_audio_is_finished(voice) {
            wasm_audio_release(voice);
            stream.wasm_voice = -1;
            remove stream;
            continue;
        }

        // The native mixer advances play_cursor once a stream is being mixed.
        if stream.play_cursor <= 0 stream.play_cursor = 1;

        wasm_audio_set_paused(voice, xx (stream.current_rate == 0));
        wasm_audio_set_loop(voice, xx ((stream.user_flags & .REPEATING) != 0));
        wasm_audio_set_gain(voice, get_gain(stream));
    }
}

perceptual_to_linear :: (x: float) -> float {
    LOG10_OF_2 :: 0.30103;
    EXPONENT :float= (1 / (2 * LOG10_OF_2));
    if x <= 0 return 0;
    return pow(x, EXPONENT);
}

#scope_file

live_streams: [..] *Sound_Stream;

get_gain :: (stream: *Sound_Stream) -> float {
    if stream.inaudible return 0;
    volume := stream.sound_data.volume_scale * stream.user_volume_scale * stream.universe_volume_scale;
    volume *= master_volume * mix_levels[stream.category];
    return perceptual_to_linear(volume);
}

#import "Basic";
#import "Math";
#import "Wasm_Platform";
