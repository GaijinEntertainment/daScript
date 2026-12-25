options gen2
options indenting = 4

require dastest/testing_boost
require audio/audio_wav
require audio/audio_boost
require daslib/jobque_boost
require daslib/fio
require strings
require math

// Exercises read_wav's integer-PCM decode paths (16 / 24 / 32-bit). write_wav only
// emits 16-bit, so the wider depths can't round-trip through the module — instead we
// hand-build a minimal mono RIFF/fmt/data WAV in memory at each depth (no binary
// fixtures committed) and assert read_wav reconstructs the samples, rate, and channels.

def private push_le(var a : array<uint8>; v, nbytes : int) {
    for (i in range(nbytes)) {
        a |> push(uint8((v >> (i * 8)) & 0xFF))   // nolint: PERF006 — 2..4 bytes, reserve is noise
    }
}

def private push_tag(var a : array<uint8>; s : string) {
    peek_data(s) $(bytes) {
        for (b in bytes) {
            a |> push(b)   // push_from rejects the peek_data temp (const#)
        }
    }
}

// Encode `samples` (-1..1) as signed little-endian PCM at `bits` depth, wrapped in a
// canonical mono WAV container.
def private build_wav(bits : int; samples : array<float>; sr : int) : array<uint8> {
    let bytes_per = bits / 8
    var data : array<uint8>
    for (s in samples) {
        var v = 0
        if (bits == 16) {
            v = clamp(int(s * 32768.0), -32768, 32767)
        } elif (bits == 24) {
            v = clamp(int(s * 8388608.0), -8388608, 8388607)
        } else {
            v = int(s * 2147483647.0)
        }
        push_le(data, v, bytes_per)
    }
    let data_size = length(data)
    var w : array<uint8>
    push_tag(w, "RIFF")
    push_le(w, 36 + data_size, 4)
    push_tag(w, "WAVE")
    push_tag(w, "fmt ")
    push_le(w, 16, 4)                // fmt chunk size
    push_le(w, 1, 2)                 // format = integer PCM
    push_le(w, 1, 2)                 // channels = mono
    push_le(w, sr, 4)
    push_le(w, sr * bytes_per, 4)    // byte rate (mono)
    push_le(w, bytes_per, 2)         // block align (mono)
    push_le(w, bits, 2)
    push_tag(w, "data")
    push_le(w, data_size, 4)
    w |> push_from(data)
    return <- w
}

[test(description = "read_wav decodes 16, 24 and 32-bit integer PCM back to the original samples, rate and channel count")]
def test_read_wav_bit_depths(t : T?) {
    t |> run("read_wav decodes 16 / 24 / 32-bit integer PCM (mono)") @(t : T?) {
        let sr = 44100
        let want = [0.0, 0.5, -0.5, 0.25, 0.999, -0.999]
        for (bits in [16, 24, 32]) {
            let tmp = create_temp_file_result("das_read_wav_test", ".wav")   // unique writable path (no cwd assumptions / collisions)
            if (!(tmp is value)) {
                t |> success(false, "temp file created ({bits}-bit)")
                continue
            }
            let path = tmp as value
            var inscope bytes <- build_wav(bits, want, sr)
            var wrote = false
            fopen(path, "wb") $(f) {
                if (f != null) {
                    fwrite(f, bytes)
                    wrote = true
                }
            }
            t |> success(wrote, "wrote {bits}-bit wav")
            var inscope got : array<float>
            var gsr = 0
            var gch = 0
            let ok = read_wav(path, got, gsr, gch)
            t |> success(ok, "read_wav ok ({bits}-bit)")
            t |> success(gsr == sr, "rate preserved ({bits}-bit)")
            t |> success(gch == 1, "mono ({bits}-bit)")
            t |> success(length(got) == length(want), "sample count ({bits}-bit)")
            let tol = bits == 16 ? 0.0001 : 0.000002   // 1 quantum at the depth + truncation slack
            for (i in range(min(length(got), length(want)))) {
                t |> success(abs(got[i] - want[i]) < tol, "sample {i} within tol ({bits}-bit)")
            }
            remove(path)
        }
    }
}

[test(description = "write_wav rejects invalid input and reports a failure to open its file")]
def test_write_wav_guards(t : T?) {
    t |> run("write_wav rejects invalid input and reports open failure") @(t : T?) {
        let tmp = create_temp_file_result("das_write_wav_guard", ".wav")
        if (!(tmp is value)) {
            t |> failure("could not create a temp file")
            return
        }
        let path = tmp as value
        t |> success(!write_wav(path, [0.0, 0.5, -0.5], 44100u, 0), "rejects channels <= 0 (would divide by zero)")
        t |> success(!write_wav(path, [0.0, 0.5, -0.5], 44100u, 2), "rejects a non-frame-aligned sample count")
        t |> success(write_wav(path, [0.0, 0.5, -0.5, 0.25], 44100u, 2), "writes valid frame-aligned input")
        t |> success(!write_wav("/nonexistent_dir_xyzzy_das/x.wav", [0.0], 44100u, 1), "returns false on an unwritable path")
        remove(path)
    }
}

def private silent_wav(frames : int) : string {
    let tmp = create_temp_file_result("das_decoder_seek", ".wav")
    if (!(tmp is value)) return ""
    var samples : array<float>
    samples |> resize(frames)
    return write_wav(tmp as value, samples, uint(MA_SAMPLE_RATE), 1) ? tmp as value : ""
}

[test(description = "After a decoder seeks, ma_decoder_get_cursor_in_pcm_frames and ma_decoder_get_available_frames write the frame it landed on and the frames left through their out pointers, even with the result discarded")]
def test_decoder_out_pointers_after_seek(t : T?) {
    let path = silent_wav(4800)
    if (empty(path)) {
        t |> failure("could not write a temp wav")
        return
    }
    var decoder = new ma_decoder
    var config <- ma_decoder_config_init(ma_format.ma_format_f32, 1u, uint(MA_SAMPLE_RATE))
    t |> equal(ma_decoder_init_file(path, unsafe(addr(config)), decoder), ma_result.MA_SUCCESS)
    t |> equal(ma_decoder_seek_to_pcm_frame(decoder, 1000ul), ma_result.MA_SUCCESS)
    var cursor = 0ul
    ma_decoder_get_cursor_in_pcm_frames(decoder, unsafe(addr(cursor)))
    t |> equal(cursor, 1000ul)
    var available = 0ul
    ma_decoder_get_available_frames(decoder, unsafe(addr(available)))
    t |> equal(available, 3800ul)
    ma_decoder_uninit(decoder)
    unsafe {
        delete decoder
    }
    remove(path)
}

[test(description = "set_playback_position on a decoded sound that does not loop publishes the frame it seeked to instead of jumping back to the start", timeout = 1200)]
def test_streaming_seek_publishes_new_position(t : T?) {
    let path = silent_wav(2 * MA_SAMPLE_RATE)
    if (empty(path)) {
        t |> failure("could not write a temp wav")
        return
    }
    sound_set_null_device(true)
    with_audio_system() $ {
        var status = seq_box_create()
        batch() $ {
            let sid = play_sound_from_file(path, MA_SAMPLE_RATE, 1)
            set_status_update(sid, status)
            set_playback_position(sid, 72000ul)
        }
        var position = 0ul
        for (_ in range(200)) {
            status |> read() $(s : AudioChannelStatus) { position = s.playback_position }
            if (position != 0ul) break
            sleep(10u)
        }
        t |> success(position >= 72000ul, "playback continues from frame 72000, got {position}")
        status |> seq_box_release
    }
    sound_set_null_device(false)
    remove(path)
}

[test(description = "A 3D sound decoded from a file publishes an advancing playback position", timeout = 1200)]
def test_3d_file_sound_publishes_position(t : T?) {
    let path = silent_wav(2 * MA_SAMPLE_RATE)
    if (empty(path)) {
        t |> failure("could not write a temp wav")
        return
    }
    sound_set_null_device(true)
    with_audio_system() $ {
        var status = seq_box_create()
        batch() $ {
            let sid = play_3d_sound_from_file(path, float3(1., 0., 0.), default_attenuation(),
                                              MA_SAMPLE_RATE, 1)
            set_status_update(sid, status)
        }
        var position = 0ul
        for (_ in range(200)) {
            status |> read() $(s : AudioChannelStatus) { position = s.playback_position }
            if (position != 0ul) break
            sleep(10u)
        }
        t |> success(position > 0ul, "the 3D channel never advanced")
        status |> seq_box_release
    }
    sound_set_null_device(false)
    remove(path)
}

[test(description = "A 3D PCM stream consumes the frames appended to it", timeout = 1200)]
def test_3d_pcm_stream_consumes_frames(t : T?) {
    sound_set_null_device(true)
    with_audio_system() $ {
        var status = seq_box_create()
        let sid = play_3d_sound_from_pcm_stream(float3(1., 0., 0.), default_attenuation(),
                                                MA_SAMPLE_RATE, 1)
        set_status_update(sid, status)
        var data : array<float>
        data |> resize(960)
        append_to_pcm(sid, data)
        var consumed = 0ul
        for (_ in range(200)) {
            status |> read() $(s : AudioChannelStatus) { consumed = s.consumed_position }
            if (consumed != 0ul) break
            sleep(10u)
        }
        t |> success(consumed > 0ul, "the 3D stream never consumed a frame")
        stop(sid)
        unset_status_update(sid)
        status |> seq_box_release
    }
    sound_set_null_device(false)
}

[test(description = "a chunk size above the file ends the chunk at the end of the file")]
def test_wav_chunk_larger_than_the_file(t : T?) {
    var samples : array<float>
    var rate, channels : int
    var unknown : array<uint8>
    unknown |> push_tag("RIFF....WAVEjunk")
    unknown |> push_le(-8, 4)
    unknown |> resize(64)
    t |> success(!decode_wav(unknown, samples, rate, channels), "no format chunk")
    var streamed : array<uint8>
    streamed |> push_tag("RIFF")
    streamed |> push_le(-1, 4)
    streamed |> push_tag("WAVEfmt ")
    streamed |> push_le(16, 4)
    streamed |> push_le(65537, 4)
    streamed |> push_le(48000, 4)
    streamed |> push_le(96000, 4)
    streamed |> push_le(1048578, 4)
    streamed |> push_tag("data")
    streamed |> push_le(-1, 4)
    streamed |> resize(length(streamed) + 200)
    t |> success(decode_wav(streamed, samples, rate, channels))
    t |> equal(length(samples), 100)
    t |> equal(rate, 48000)
}
