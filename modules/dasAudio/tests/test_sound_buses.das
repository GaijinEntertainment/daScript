options gen2
require _audio_output_fixture
require audio/audio_boost
require daslib/jobque_boost
require math
require dastest/testing_boost

//! Sound buses, read sample by sample off a mixer the test drives.
//! Every source is a constant, so a sample over it is the gain.

let BLOCK = 480         // 10 ms
let MUSIC = 1
let EFFECTS = 2

def private play_constant(value : float; bus : int = 0) : SID {
    var samples <- constant_pcm(value)
    return play_sound_loop_from_pcm(MA_SAMPLE_RATE, 1, samples, bus = bus)
}

def private level_after(blocks : int) : float {
    for (_ in range(blocks - 1)) {
        render(BLOCK)
    }
    let last <- render(BLOCK)
    return last[BLOCK - 1]
}

def private near(t : T?; got, want : float; what : string) {
    t |> success(abs(got - want) < 0.0005, "{what}: {got}, not {want}")
}

def private status_gain(box : SeqBox?) : float {
    var got = AudioChannelStatus()
    box |> read() $(sample : AudioChannelStatus) { got = sample }
    return got.gain
}

def private peak(samples : array<float>) : float {
    var top = 0.0
    for (sample in samples) {
        top = max(top, abs(sample))
    }
    return top
}

[test(description = "A bus volume scales the sounds of that bus alone, multiplies the player's volume and the master volume, and a game volume set later keeps the player's; a bus out of range is bus 0, which has no volume.", timeout = 1200)]
def test_bus_volumes_multiply(t : T?) {
    with_manual_mixer() $ {
        play_constant(0.1)
        play_constant(0.2, MUSIC)
        play_constant(0.4, EFFECTS)
        t |> near(level_after(4), 0.7, "every gain at 1")
        set_bus_volume(MUSIC, 0.5)
        t |> near(level_after(4), 0.6, "music at half")
        set_bus_player_volume(MUSIC, 0.5)
        t |> near(level_after(8), 0.55, "... times the player's half")
        set_bus_volume(MUSIC, 1.0)
        t |> near(level_after(4), 0.6, "the player's half outlives a game volume")
        set_global_volume(0.5)
        t |> near(level_after(8), 0.3, "the master volume is over the buses")
        set_bus_volume(0, 0.0)
        set_bus_volume(MAX_SOUND_BUSES, 0.0)
        set_bus_volume(-1, 0.0)
        t |> near(level_after(4), 0.3, "no volume for a bus outside the table")
        play_constant(0.1, MAX_SOUND_BUSES)
        t |> near(level_after(4), 0.35, "a sound asked onto one plays on bus 0")
    }
}

[test(description = "Volumes set before the first sound, or repeated beside it, hold from its first sample: a muted master, a muted player volume and a muted bus let nothing through.", timeout = 1200)]
def test_volume_set_before_a_sound(t : T?) {
    for (kind in range(3)) {
        with_manual_mixer() $ {
            let mute = $ {
                if (kind == 0) {
                    set_global_volume(0.0)
                } elif (kind == 1) {
                    set_bus_player_volume(MUSIC, 0.0)
                } else {
                    set_bus_volume(MUSIC, 0.0)
                }
            }
            invoke(mute)
            play_constant(0.5, MUSIC)
            invoke(mute)
            t |> equal(peak(render(BLOCK)), 0.0, "kind {kind}: no blip as the sound starts")
        }
    }
}

[test(description = "A paused bus silences its sounds and the ones that start on it later, leaves the other buses playing, and when it resumes a sound paused by itself stays paused until its own resume.", timeout = 1200)]
def test_bus_pause(t : T?) {
    with_manual_mixer() $ {
        play_constant(0.1, EFFECTS)
        play_constant(0.2, MUSIC)
        let held = play_constant(0.4, MUSIC)
        t |> near(level_after(4), 0.7, "all three play")
        set_pause(held, true)
        set_bus_pause(MUSIC, true)
        t |> near(level_after(4), 0.1, "effects alone")
        let later = play_constant(0.3, MUSIC)
        t |> near(peak(render(BLOCK)), 0.1, "a sound started on the paused bus is not heard")
        set_pause(later, false)
        t |> near(level_after(4), 0.1, "its own resume does not lift the bus's pause")
        set_bus_pause(MUSIC, false)
        t |> near(level_after(4), 0.6, "all but the sound paused by itself")
        stop(later)
        set_pause(held, false)
        t |> near(level_after(4), 0.7, "... which its own resume brings back")
    }
}

[test(description = "A bus fade is linear and ends on time to the callback, a set_volume fade that runs with it ends on its own time, and a player volume set in the middle keeps the time the bus fade has left.", timeout = 1200)]
def test_fades_do_not_cut_each_other(t : T?) {
    with_manual_mixer() $ {
        let sid = play_constant(0.8, MUSIC)
        t |> near(level_after(4), 0.8, "full")
        set_bus_volume(MUSIC, 0.0, 0.2)
        t |> success(abs(level_after(10) - 0.4) < 0.01, "half way down after half the time")
        set_volume(sid, 0.5, 0.05)
        t |> success(abs(level_after(5) - 0.8 * 0.25 * 0.5) < 0.01, "both fades, each at its pace")
        t |> success(level_after(4) > 0.01, "still fading one callback before the end")
        t |> near(level_after(2), 0.0, "silent at the end")
        set_bus_volume(MUSIC, 1.0, 0.2)
        level_after(10)
        set_bus_player_volume(MUSIC, 0.25)
        t |> success(level_after(9) > 0.105, "the fade keeps its remaining time")
        t |> near(level_after(2), 0.1, "and ends at the product")
    }
}

[test(description = "A set_volume fade of a sound paused by itself, by its bus, by the global pause or by global pitch 0 waits, and goes on from where it stood after the resume; a jump lands at once.", timeout = 1200)]
def test_paused_fade_waits(t : T?) {
    for (kind in range(4)) {
        with_manual_mixer() $ {
            let sid = play_constant(0.8, MUSIC)
            level_after(4)
            let hold = $(paused : bool) {
                if (kind == 0) {
                    set_pause(sid, paused)
                } elif (kind == 1) {
                    set_bus_pause(MUSIC, paused)
                } elif (kind == 2) {
                    set_global_pause(paused)
                } else {
                    set_global_pitch(paused ? 0.0 : 1.0)
                }
            }
            invoke(hold, true)
            level_after(4)
            set_volume(sid, 0.0, 0.2)
            t |> near(level_after(30), 0.0, "kind {kind}: held")
            invoke(hold, false)
            t |> success(abs(level_after(10) - 0.4) < 0.01, "kind {kind}: half way at half time")
            t |> near(level_after(11), 0.0, "kind {kind}: the fade ends")
            invoke(hold, true)
            level_after(4)
            set_volume(sid, 0.5)
            invoke(hold, false)
            t |> near(level_after(4), 0.4, "kind {kind}: a jump made on hold")
        }
    }
}

[test(description = "Dragging the player volume, a new value a callback, never jumps: every sample is within one 25 ms ramp's step of the one before.", timeout = 1200)]
def test_player_volume_drag_has_no_click(t : T?) {
    with_manual_mixer() $ {
        play_constant(0.8, MUSIC)
        level_after(4)
        var before = 0.8
        var jump = 0.0
        for (i in range(12)) {
            set_bus_player_volume(MUSIC, i % 2 == 0 ? 0.0 : 1.0)
            var inscope samples <- render(i % 3 == 0 ? 1190 : BLOCK)
            for (sample in samples) {
                jump = max(jump, abs(sample - before))
                before = sample
            }
        }
        t |> success(jump < 0.002, "the largest step between samples: {jump}")
    }
}

[test(description = "A sound that ignores the global volume ignores its bus's too, a 3D sound gets the bus volume over its distance, and the status gain reads the sound, bus and master volumes multiplied.", timeout = 1200)]
def test_gain_of_a_sound(t : T?) {
    with_manual_mixer() $ {
        set_bus_volume(MUSIC, 0.5)
        let sid = play_constant(0.4, MUSIC)
        var status = seq_box_create()
        set_status_update(sid, status)
        set_volume(sid, 0.5, 0.0)
        set_global_volume(0.5)
        t |> near(level_after(8), 0.05, "sound x bus x master")
        t |> near(status_gain(status), 0.125, "the status gain")
        set_ignore_global_volume(sid, true)
        t |> near(level_after(4), 0.2, "the sound's own volume alone")
        stop(sid)
        level_after(4)
        set_hrtf_budget(0)
        var samples <- constant_pcm(0.4)
        play_3d_sound_loop_from_pcm(float3(1., 0., 0.), default_attenuation(),
                                    MA_SAMPLE_RATE, 1, samples, bus = MUSIC)
        let half = level_after(8)
        set_bus_volume(MUSIC, 1.0)
        let full = level_after(8)
        t |> success(half > 0.01, "the 3D sound is heard: {half}")
        t |> near(full, half * 2.0, "its bus at 1 is twice its bus at half")
        status |> seq_box_release
    }
}

[test(description = "A fade ends exactly at its target however small its step is: below the float precision per frame, and below it per callback.", timeout = 1200)]
def test_fine_fade_arrives(t : T?) {
    for (target, time in [0.50005, 0.5000005], [2.0, 0.5]) {
        with_manual_mixer() $ {
            let sid = play_constant(0.8)
            var status = seq_box_create()
            set_status_update(sid, status)
            set_volume(sid, 0.5)
            level_after(4)
            set_volume(sid, target, time)
            // rounding makes the slow fade a few percent late
            level_after(int(time * 100.0) + 20)
            let got = status_gain(status)
            t |> success(abs(got - target) < 1e-7, "to {target}: {got}")
            status |> seq_box_release
        }
    }
}

[test(description = "A resume and a pause in one callback leave the sound paused.", timeout = 1200)]
def test_repause_before_the_resume_fades_in(t : T?) {
    with_manual_mixer() $ {
        let sid = play_constant(0.5)
        level_after(4)
        set_pause(sid, true)
        t |> near(level_after(4), 0.0, "paused")
        var status = seq_box_create()
        set_status_update(sid, status)
        set_pause(sid, false)
        set_pause(sid, true)
        level_after(4)
        var got = AudioChannelStatus()
        status |> read() $(sample : AudioChannelStatus) { got = sample }
        t |> equal(got.state, AudioChannelState.paused, "still paused")
        status |> seq_box_release
    }
}

[test(description = "A paused sound, 2D or 3D, takes a bus volume fade at once, so its resume starts at the new volume; a sound that starts on a paused bus reports gain -1 until it mixes.", timeout = 1200)]
def test_paused_sound_takes_a_bus_change(t : T?) {
    for (is3d in [false, true]) {
        with_manual_mixer() $ {
            set_hrtf_budget(0)
            var status = seq_box_create()
            set_bus_pause(MUSIC, true)
            var samples <- constant_pcm(0.4)
            var sid = INVALID_SID
            if (is3d) {
                sid = play_3d_sound_loop_from_pcm(float3(1., 0., 0.), default_attenuation(),
                                                  MA_SAMPLE_RATE, 1, samples, bus = MUSIC)
            } else {
                sid = play_sound_loop_from_pcm(MA_SAMPLE_RATE, 1, samples, bus = MUSIC)
            }
            set_status_update(sid, status)
            level_after(4)
            t |> equal(status_gain(status), -1.0, "3D {is3d}: not mixed yet")
            set_bus_pause(MUSIC, false)
            level_after(4)
            let full = status_gain(status)
            t |> success(full > 0.01, "3D {is3d}: heard at {full}")
            set_pause(sid, true)
            level_after(4)
            set_bus_volume(MUSIC, 0.5, 0.05)
            level_after(8)
            t |> near(status_gain(status), full * 0.5, "3D {is3d}: the gain on hold")
            status |> seq_box_release
        }
    }
}

[test(description = "A 3D sound whose bus fades to zero during the global pause is silent from the first resumed sample, once the limiter has drained what it held.", timeout = 1200)]
def test_3d_sound_resumes_at_the_new_gain(t : T?) {
    with_manual_mixer() $ {
        set_hrtf_budget(0)
        var samples <- constant_pcm(0.4)
        play_3d_sound_loop_from_pcm(float3(1., 0., 0.), default_attenuation(),
                                    MA_SAMPLE_RATE, 1, samples, bus = MUSIC)
        t |> success(level_after(8) > 0.01, "heard before the pause")
        set_global_pause(true)
        level_after(2)
        set_bus_volume(MUSIC, 0.0, 0.05)
        level_after(8)
        set_global_pause(false)
        // the limiter holds less than a block; a 3D ramp would span four
        let resumed <- render(BLOCK * 4)
        var top = 0.0
        for (i in range(BLOCK, BLOCK * 4)) {
            top = max(top, abs(resumed[i]))
        }
        t |> equal(top, 0.0, "nothing after the block the limiter held")
    }
}

[test(description = "A ramp takes its length in frames whatever the channel count, and every channel of a frame gets the same gain.", timeout = 1200)]
def test_ramp_counts_frames_not_samples(t : T?) {
    let frames = 8
    for (channels in [1, 2, 4, 6]) {
        var volume_mixer : ma_volume_mixer
        var inscope input <- [for (_ in range(frames * channels)); 1.0]
        var inscope output <- [for (_ in range(frames * channels)); 0.0]
        unsafe {
            ma_volume_mixer_init(addr(volume_mixer), uint(channels))
            ma_volume_mixer_set_volume_over_time(addr(volume_mixer), 0.0, uint64(frames))
            for (i in range(frames)) {
                ma_volume_mixer_process_pcm_frames(addr(volume_mixer), addr(input[i * channels]),
                                                   addr(output[i * channels]), 1ul)
            }
        }
        for (i in range(frames * channels)) {
            let want = 1.0 - float(i / channels) / float(frames)
            t |> near(output[i], want, "{channels} channels, sample {i}")
        }
        t |> equal(volume_mixer.volume, 0.0, "{channels} channels: at the target")
    }
}

[test(description = "An immediate gain survives a fade in the same mixer batch.")]
def test_initial_volume_before_fade(t : T?) {
    for (spatial in [false, true]) {
        with_manual_mixer() $ {
            set_hrtf_budget(0)
            var pcm <- constant_pcm(0.4)
            var sid = INVALID_SID
            if (spatial) {
                sid = play_3d_sound_from_pcm(float3(1., 0., 0.), default_attenuation(),
                                              MA_SAMPLE_RATE, 1, pcm)
            } else {
                sid = play_sound_from_pcm(MA_SAMPLE_RATE, 1, pcm)
            }
            set_volume(sid, 0.02, 0.)
            set_volume(sid, 0.02, 0.08)
            let first = peak(render(BLOCK))
            let settled = level_after(10)
            t |> success(settled > 0.0001, "audible output for 3D={spatial}")
            t |> near(first, settled, "initial gain for 3D={spatial}")

            // A different target must still ramp from the jump.
            set_volume(sid, 0., 0.)
            set_volume(sid, 0.2, 0.08)
            let start = level_after(1)
            let middle = level_after(3)
            let end = level_after(5)
            t |> near(start, end / 8., "first 10 ms for 3D={spatial}")
            t |> near(middle, end / 2., "halfway for 3D={spatial}")
            t |> near(end, settled * 10., "new target for 3D={spatial}")
        }
    }
}
