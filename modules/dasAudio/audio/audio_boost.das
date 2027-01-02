options gen2
options indenting = 4
options persistent_heap
require daslib/runtime_memory public
options gc
options no_global_variables = false
options no_unused_block_arguments = false
options no_unused_function_arguments = false

module audio_boost shared private

//! Audio playback, mixing, 3D spatial audio, and effects.
//!
//! Provides a high-level API for playing sounds from files, PCM arrays, and PCM streams.
//! Supports volume, pan, pitch, 3D positioning with HRTF, distance attenuation,
//! Doppler effect, I3DL2 reverb presets, and look-ahead limiting.
//!
//! PCM playback can opt out of global pause.
//! Set its ``ignore_global_pause`` argument to true.
//! Individual pause/stop controls and master volume still apply.
//! Ordinary sources and their buffered samples remain paused.
//! Device or browser-context suspension still prevents all playback.
//! Restart persistent audio contexts after an SDK audio upgrade
//! before using newly introduced commands.
//!
//! All audio commands are archive-serialized and shipped to the audio thread through a
//! byte ``Stream``. Stream bytes are owned C++-side, so cleanup is automatic: either
//! side can free without coordinating with the other (no "collect channel" needed).
//! Use `with_audio_system` to initialize and finalize the audio system.

require audio public
require math
require strings
require daslib/strings_convert
require daslib/clargs
require daslib/rtti

require daslib/array_boost
require daslib/jobque_boost
require daslib/apply_in_context
require daslib/archive
require daslib/cmp

let public SPEED_OF_SOUND = 343.3f
//! Speed of sound in m/s, used for Doppler calculations.
let public MAX_SPEED_OF_OBJECT = SPEED_OF_SOUND / 2.
//! Maximum object velocity for Doppler effect (half speed of sound).
let private LOG2 = log(2.0)

// audio config
// MA_SAMPLE_RATE is defined in the C++ audio module (from HRTF_SAMPLE_RATE CMake define, default 48000)
let public MA_CHANNELS = 2
//! Number of output audio channels (always 2, stereo).
let public MA_HRTF = true
//! Whether HRTF spatial audio is enabled.

// limiter config
let MA_LIMITER_THRESHOLD = 0.95
let MA_LIMITER_ATTACK_TIME = 0.0001
let MA_LIMITER_RELEASE_TIME = .01

//! Sound ID — a unique handle for every playing sound. Returned by all play functions.
typedef public SID = uint64

let public INVALID_SID : SID = 0ul
//! Sentinel value meaning "no sound" or "invalid sound ID".

//! Playback state of an audio channel.
enum public AudioChannelState {
    stopped
    //! Channel has finished playing.
    stopping
    //! Channel is fading out and will stop.
    playing
    //! Channel is actively playing audio.
    paused
    //! Channel is paused.
    starting
    //! Channel has been created but has not started playing yet.
}

struct public AudioChannelStatus {
    //! Status snapshot of a playing sound, published into a ``SeqBox``.
    state : AudioChannelState
    //! Current playback state.
    playback_position : uint64
    //! Current playback position in PCM frames.
    consumed_position : uint64
    //! Frames of actual audio consumed (excludes silence padding).
    stream_queued_frames, stream_underrun_frames, stream_underruns : uint64
    //! Number of PCM frames currently buffered for stream playback.
    //! Cumulative PCM frames requested after the stream queue ran dry.
    //! Number of stream reads that could not fill the requested output.
    stream_que_length : int
    //! Number of pending PCM chunks in the stream queue.
    gain : float = -1.
    //! Gain the last mix ended at, 3D distance included; -1 before it.
}

struct public PlaybackBufferStats {
    //! Threaded browser audio-device counters, timings and buffering state; unavailable fields are zero.
    callbacks : uint64 //! AudioWorklet callback count.
    underrun_frames : uint64 //! Frames requested while PCM was unavailable.
    underruns : uint64 //! Callbacks that entered recovery after a ring read ran short.
    recovery_frames : uint64 //! Output frames held in recovery while the PCM ring refills.
    recoveries : uint64 //! Transitions from unavailable PCM back to playback.
    refills : uint64 //! Producer refill count.
    wait_timeouts : uint64 //! Producer waits that timed out.
    max_mix_us : uint64 //! Largest producer mix duration in microseconds.
    max_wake_us : uint64 //! Largest producer wake delay in microseconds.
    max_callback_gap_us : uint64 //! Largest interval between device callbacks in microseconds.
    queued_frames : uint64 //! Queued PCM frames sampled at the start of the last device callback.
    capacity_frames : uint64 //! PCM ring capacity in frames.
}
def public get_playback_diagnostics() : PlaybackBufferStats {
    //! Samples threaded browser device counters; unavailable counters are zero.
    //! Values are read independently and do not form an atomic transaction.
    let snapshot = sound_playback_diagnostics()
    return PlaybackBufferStats(callbacks = snapshot.callbacks,
                               underrun_frames = snapshot.underrun_frames,
        underruns = snapshot.underruns, recovery_frames = snapshot.recovery_frames,
        recoveries = snapshot.recoveries, refills = snapshot.refills,
        wait_timeouts = snapshot.wait_timeouts, max_mix_us = snapshot.max_mix_us,
        max_wake_us = snapshot.max_wake_us, max_callback_gap_us = snapshot.max_callback_gap_us,
        queued_frames = snapshot.queued_frames, capacity_frames = snapshot.capacity_frames)
}

struct public AudioSystemStats {
    callbacks : uint64
    //! Number of audio callbacks observed since the current stats-box registration began.
    max_mix_ms, max_callback_gap_ms : double
    //! Longest mixer execution time observed during the current registration, in milliseconds.
    //! Longest interval between audio callbacks during the current registration, in milliseconds; focus suspension can make this large.
    utilization_pct : float
    //! Mixer CPU utilization over the last ~1 second, in percent (0..100+).
    hrtf_count : int
    //! Number of channels currently routed through HRTF.
    total_3d : int
    //! Total active is3D channels (denominator of the HRTF/simulated split).
}

//! Distance attenuation coefficients for 3D audio.
//! Use the helper functions (inverse_distance_attenuation, linear_attenuation, etc.) to create instances.
[safe_when_uninitialized]
struct public Attenuation {
    A, B, C, D : float
    E : float = 1.
    F : float
}

def public compute_attenuation(attn : Attenuation; d : float) {
    //! compute attenuation given distance
    let d2 = d * d
    let denom = attn.D * d2 + attn.E * d + attn.F
    if (denom == 0.) return 1.
    return clamp((attn.A * d2 + attn.B * d + attn.C) / denom, 0., 1.)
}

def public inverse_distance_attenuation(dmin : float) {
    //! DEFAULT ATTENUATION MODEL
    //! fades with inverse distance, i.e. dmin / (d + dmin)
    // ( dmin / (d + dmin) )
    return Attenuation(A = 0., B = 0., C = dmin, D = 0., E = 1., F = dmin)
}

def public linear_attenuation(dmax : float) {
    //! fades linearly with distance, i.e 1 - d / dmax
    // ( -1/dmax * d + 1 ) / 1
    return Attenuation(A = 0., B = -1. / dmax, C = 1., D = 0., E = 0., F = 1.)
}

def public quadratic_attenuation(dmax : float) {
    //! fades quadratically with distance, i.e 1 - d^2 / dmax^2
    // ( -1/dmax^2 * d^2 + 1 ) / 1
    return Attenuation(A = -1. / dmax / dmax, B = 0., C = 1., D = 0., E = 0., F = 1.)
}

def public inverse_square_attenuation(dmin : float) {
    //! fades with inverse square distance, i.e. dmin^2 / (d^2 + dmin^2)
    // ( dmin^2 / (d^2 + dmin^2) )
    let dmin2 = dmin * dmin
    return Attenuation(A = 0., B = 0., C = dmin2, D = 1., E = 0., F = dmin2)
}

def public default_attenuation {
    //! default attenuation
    //! 1 / (d + 1)
    return inverse_distance_attenuation(1.)
}

class AudioSource {
    bitrate : int = MA_SAMPLE_RATE  // samples per second
    channels : int = 1              // 1 or 2
    def ready : bool => true
    def abstract get_samples(nframes : int) : array<float>
    def abstract append(var data : array<float>) : bool
    def abstract append_temporary(data : array<float>) : bool
    def set_position(pos : uint64) : uint64 => 0ul
    def update_status(var status : AudioChannelStatus) {
        status.stream_que_length = 0
    }
}

struct private GainFade {
    value : float = 1.
    target : float = 1.
    step : float            // change per frame, 0 is a jump
    frames : uint64         // length of this callback's ramp, 0 is a jump
    moved : bool            // value changed in this callback
}

def private fade_to(var fade : GainFade; target, time : float) {
    fade.target = target
    fade.step = time > 0. ? abs(target - fade.value) / (time * float(MA_SAMPLE_RATE)) : 0.
}

// A fade that runs keeps the time it has left when that is longer; a
// jump still to come stays a jump.
def private retarget(var fade : GainFade; target, time : float) {
    if (fade.value == fade.target) {
        fade_to(fade, target, time)
    } elif (fade.step == 0.) {
        fade.target = target
    } else {
        let left = abs(fade.target - fade.value) / fade.step / float(MA_SAMPLE_RATE)
        fade_to(fade, target, max(left, time))
    }
}

def private advance(var fade : GainFade; frames : uint64) {
    let left = abs(fade.target - fade.value)
    let reach = fade.step * float(frames)
    fade.moved = left > 0.
    fade.frames = 0ul
    return if (!fade.moved)
    if (fade.step > 0.) {
        fade.frames = min(uint64(ceil(left / fade.step)), frames)
    }
    let next = fade.value + (fade.value < fade.target ? reach : -reach)
    if (fade.step == 0. || reach >= left) {
        fade.value = fade.target
    } elif (next == fade.value) {
        // the step is below the float precision and would never arrive
        fade.value = fade.target
        fade.frames = 0ul
    } else {
        fade.value = next
    }
}

class AudioChannel {
    sid    : SID = INVALID_SID
    paused : bool = false
    pause_fade : float = 1.0        // current fade level (0=silent, 1=full)
    pause_fade_target : float = 1.0 // 0=fading to pause, 1=fading to play
    pause_fade_step : float = 1.0 / (0.002 * float(MA_SAMPLE_RATE)) // ~2ms ramp at the configured sample rate
    ignoreGlobalPause : bool = false
    ignoreGlobalVolume : bool = false  // no master volume, no bus gain
    bus : int = 0
    want_paused : bool = false      // its own pause, apart from its bus's
    mixed : bool = false            // false until the first mix; the published gain is then -1
    stop   : bool = false
    pitch  : float = 1.
    volume : GainFade = GainFade()
    source : AudioSource?
    resampler : ma_resampler
    channel_converter : ma_channel_converter      // HRTF mode for is3D: 2 -> MA_CHANNELS. Non-3D: source.channels -> MA_CHANNELS
    channel_converter_sim : ma_channel_converter  // simulated-3D mode: source.channels -> MA_CHANNELS (built in set3D, used when !is_hrtf)
    volume_mixer : ma_volume_mixer
    playback_position : uint64 = 0ul
    position3d : float3
    velocity3d : float3
    doppler : float = 1.
    attenuation : Attenuation = default_attenuation()
    is3D : bool = false
    is_hrtf : bool = true      // runtime per-channel mode; rewritten each frame by update_hrtf's budget
    setup3D : bool = true
    @do_not_delete status : SeqBox? = null
    @do_not_delete reverb : I3DL2Reverb?
    @do_not_delete chorus : ma_chorus?
    hrtf : ma_hrtf
    def AudioChannel(var src : AudioSource?) {
        source = src
    }
    def init_in_place {
        // resampler
        var resampler_config <- ma_resampler_config_init(
            ma_format.ma_format_f32,
            uint(source.channels),
            uint(source.bitrate),
            uint(MA_SAMPLE_RATE),
            ma_resample_algorithm.ma_resample_algorithm_linear
        )
        ma_resampler_disable_linear_filtering(unsafe(addr(resampler_config)))
        ma_resampler_init(unsafe(addr(resampler_config)), unsafe(addr(resampler)))
        // channel converter
        var channel_converter_config <- ma_channel_converter_config_init(
            ma_format.ma_format_f32,
            uint(source.channels),
            null,
            uint(MA_CHANNELS),
            null,
            ma_channel_mix_mode.ma_channel_mix_mode_default
        )
        ma_channel_converter_init(unsafe(addr(channel_converter_config)),
                                  unsafe(addr(channel_converter)))
        // volume mixer
        ma_volume_mixer_init(unsafe(addr(volume_mixer)), 1u)
    }
    def set3D {
        is3D = true
        // simulated-3D converter: source.channels -> MA_CHANNELS (mono->stereo upmix for mono sources)
        var sim_config <- ma_channel_converter_config_init(
            ma_format.ma_format_f32,
            uint(source.channels),
            null,
            uint(MA_CHANNELS),
            null,
            ma_channel_mix_mode.ma_channel_mix_mode_default
        )
        ma_channel_converter_init(unsafe(addr(sim_config)), unsafe(addr(channel_converter_sim)))
        if (MA_HRTF) {
            ma_hrtf_init(unsafe(addr(hrtf)), uint(MA_SAMPLE_RATE))
            ma_channel_converter_uninit(unsafe(addr(channel_converter)))
            // HRTF always emits stereo, so the converter's input is 2ch regardless of source.channels
            var channel_converter_config <- ma_channel_converter_config_init(
                ma_format.ma_format_f32,
                2u,
                null,
                uint(MA_CHANNELS),
                null,
                ma_channel_mix_mode.ma_channel_mix_mode_default
            )
            ma_channel_converter_init(unsafe(addr(channel_converter_config)),
                                      unsafe(addr(channel_converter)))
        }
    }
    def finalize {
        unsafe {
            delete source
        }
        ma_volume_mixer_uninit(unsafe(addr(volume_mixer)))
        ma_channel_converter_uninit(unsafe(addr(channel_converter)))
        if (is3D) {
            ma_channel_converter_uninit(unsafe(addr(channel_converter_sim)))
        }
        ma_resampler_uninit(unsafe(addr(resampler)))
        if (status != null) {
            status |> seq_box_release
        }
        if (reverb != null) {
            unsafe {
                delete reverb
            }
        }
        if (chorus != null) {
            unsafe {
                delete chorus
            }
        }
        if (MA_HRTF && is3D) {
            ma_hrtf_uninit(unsafe(addr(hrtf)))
        }
    }
    def publish_status(state : AudioChannelState) {
        // Wait-free: build the snapshot on the audio stack and hand the bytes to the box. Nothing
        // here can block, allocate, or run code belonging to whoever is reading.
        return if (status == null)
        var snapshot = AudioChannelStatus(state = state, playback_position = playback_position,
                                          gain = mixed ? volume_mixer.volume : -1.)
        source->update_status(snapshot)
        status |> publish(snapshot)
    }
    def report_eos {
        publish_status(AudioChannelState.stopped)
    }
    [arch(at="../ARCHITECTURE.md#channel-pause-fades")]
    def mix(var data : array<float>#; channels, rate : int; dt : float) : bool {  // nolint:STYLE037,STYLE038 - one DSP stage per branch, linear pipeline
        if (!source->ready() || g_pitch == 0.) return true
        if (stop && (paused || volume_mixer.volume == 0.)) return false
        if (paused) {
            publish_status(AudioChannelState.paused)
            return true
        }
        let inputRate = uint(float(source.bitrate) * pitch * doppler * g_pitch)
        ma_resampler_set_rate(unsafe(addr(resampler)), inputRate, uint(rate))
        var outputFrames = uint64(data |> length / channels)
        var inputFrames = ma_resampler_get_required_input_frame_count(unsafe(addr(resampler)), outputFrames)
        var samples <- source->get_samples(int(inputFrames))
        if (empty(samples)) return false    // reached end of stream
        if (length(samples) < int(inputFrames) * channels) {
            samples |> resize(int(inputFrames) * channels)
        }
        if (inputFrames != outputFrames) {
            // resample
            var temp : array<float>
            temp |> resize(int(outputFrames) * source.channels)
            ma_resampler_process_pcm_frames(unsafe(addr(resampler)),
                unsafe(addr(samples[0])),
                unsafe(addr(inputFrames)),
                unsafe(addr(temp[0])),
                unsafe(addr(outputFrames)))
            delete samples
            samples <- temp
        }
        // hrtf — only when this channel is routed through HRTF (top-N by distance per update_hrtf budget)
        var nSoundChannels = source.channels
        if (is3D && MA_HRTF && is_hrtf) {
            // void ma_hrtf_process_frames(ma_hrtf * hrtf, float * pOut, const float * pIn, ma_uint32 nChannels, ma_uint32 frameCount)
            var temp : array<float>
            temp |> resize(int(outputFrames) * 2)
            ma_hrtf_process_frames(unsafe(addr(hrtf)),
                unsafe(addr(temp[0])),
                unsafe(addr(samples[0])),
                uint(source.channels),
                uint(outputFrames))
            nSoundChannels = 2      // HRTF always produces stereo
            delete samples
            samples <- temp
        }
        // reverb
        if (reverb != null) {
            var temp : array<float>
            temp |> resize(int(outputFrames) * channels)
            if (nSoundChannels == 1) {
                reverb |> process_mono(unsafe(addr(samples[0])), unsafe(addr(temp[0])),
                                       int(outputFrames))
            } elif (nSoundChannels == 2) {
                reverb |> process_stereo(unsafe(addr(samples[0])), unsafe(addr(temp[0])),
                                         int(outputFrames))
            } else {
                panic("unsupported channel count {channels}")
            }
            delete samples
            samples <- temp
        }
        // chorus
        if (chorus != null && nSoundChannels == 2) {
            var temp : array<float>
            temp |> resize(int(outputFrames) * 2)
            chorus_process(chorus, unsafe(addr(samples[0])), unsafe(addr(temp[0])),
                           int(outputFrames))
            delete samples
            samples <- temp
        }
        // convert channels — for is3D channels, pick the converter sized to the upstream stage:
        //   HRTF mode    -> samples are 2ch, use `channel_converter` (2 -> MA_CHANNELS)
        //   simulated 3D -> samples are source.channels, use `channel_converter_sim` (handles the mono->stereo upmix)
        var channel_data : array<float>
        channel_data |> resize(data |> length)
        let converter_to_use = (is3D && !is_hrtf
            ? unsafe(addr(channel_converter_sim))
            : unsafe(addr(channel_converter)))
        ma_channel_converter_process_pcm_frames(converter_to_use,
            unsafe(addr(channel_data[0])),
            unsafe(addr(samples[0])),
            outputFrames)
        delete samples
        if (pause_fade != pause_fade_target) {
            let fade_step = pause_fade_step
            let fade_frames = int(outputFrames)
            for (f in range(fade_frames)) {
                let fade = pause_fade
                for (c in range(channels)) {
                    channel_data[f * channels + c] *= fade
                }
                if (pause_fade_target < pause_fade) {
                    pause_fade = max(pause_fade - fade_step, pause_fade_target)
                } elif (pause_fade_target > pause_fade) {
                    pause_fade = min(pause_fade + fade_step, pause_fade_target)
                }
            }
            if (pause_fade <= 0.001 && pause_fade_target == 0.0) {
                paused = true
                pause_fade = 0.0
            } elif (pause_fade >= 0.999 && pause_fade_target == 1.0) {
                pause_fade = 1.0
            }
        }
        ma_volume_mixer_set_channels(unsafe(addr(volume_mixer)), uint(channels))
        ma_volume_mixer_process_pcm_frames(
            unsafe(addr(volume_mixer)),
            unsafe(addr(channel_data[0])),
            unsafe(addr(data[0])),
            outputFrames)
        mixed = true
        delete channel_data
        // update position
        playback_position += inputFrames
        // update status
        publish_status(paused ? AudioChannelState.paused : (stop ? AudioChannelState.stopping : AudioChannelState.playing))
        return true
    }
}

var g_channels : array<AudioChannel?>
var g_sid_2_channel : table<SID; AudioChannel?>
var g_mixer_total_time = 0.lf
var g_mixer_total_samples = 0ul
var g_pitch = 1.

//! Size of the sound bus table. Bus 0 has no volume or pause.
let public MAX_SOUND_BUSES = 8

struct private SoundBus {
    gain : GainFade = GainFade()    // goes to game x player
    game : float = 1.
    player : float = 1.
    paused : bool
}

var private g_buses <- [for (_ in range(MAX_SOUND_BUSES)); SoundBus()]
var private g_master = GainFade()

let private USER_VOLUME_FADE = 0.025

def private valid_bus(bus : int) : int => bus > 0 && bus < MAX_SOUND_BUSES ? bus : 0

[arch(at="../ARCHITECTURE.md#sound-buses")]
def private mix_gain(ch : AudioChannel?) : float
    => ch.ignoreGlobalVolume ? 1.0 : g_master.value * g_buses[ch.bus].gain.value

def private bus_has_sound(bus : int) : bool {
    for (ch in g_channels) {
        return true if (ch.bus == bus && !ch.stop)
    }
    return false
}

def private apply_volume(var ch : AudioChannel?) {
    ma_volume_mixer_set_volume(unsafe(addr(ch.volume_mixer)), ch.volume.value * mix_gain(ch))
}

def private apply_pause(var ch : AudioChannel?; time : float) {
    ch.pause_fade_step = 1.0 / max(1.0, time * float(MA_SAMPLE_RATE))
    if (ch.want_paused || g_buses[ch.bus].paused) {
        ch.pause_fade_target = 0.0
        // a resume that has not faded in leaves mix() no fade to end
        if (ch.pause_fade <= 0.) {
            ch.paused = true
        }
    } else {
        ch.paused = false
        ch.pause_fade_target = 1.0
    }
}

// mix() renders nothing for a channel this rejects
def private channel_mixes(ch : AudioChannel?) : bool
    => !ch.paused && g_pitch != 0. && (!g_pause || ch.ignoreGlobalPause)

def private assign_bus(var ch : AudioChannel?; bus : int) {
    ch.bus = valid_bus(bus)
    if (g_buses[ch.bus].paused) {
        ch.paused = true
        ch.pause_fade = 0.0
        ch.pause_fade_target = 0.0
    }
    apply_volume(ch)
}

[arch(at="../ARCHITECTURE.md#sound-buses")]
def private update_gains(frames : uint64) {
    advance(g_master, frames)
    for (bus in g_buses) {
        advance(bus.gain, frames)
    }
    for (ch in g_channels) {
        continue if (ch.stop)
        let mixes = channel_mixes(ch)
        if (mixes || ch.volume.step == 0.) {
            advance(ch.volume, frames)
        } else {
            ch.volume.moved = false
        }
        // update_hrtf applies the gains of a 3D channel
        continue if (ch.is3D)
        var moved = ch.volume.moved
        var ramp = moved ? ch.volume.frames : 0ul
        if (!ch.ignoreGlobalVolume) {
            assume bus = g_buses[ch.bus].gain
            moved ||= g_master.moved || bus.moved
            ramp = max(ramp, max(g_master.moved ? g_master.frames : 0ul,
                                 bus.moved ? bus.frames : 0ul))
        }
        if (moved && ramp > 0ul && mixes) {
            ma_volume_mixer_set_volume_over_time(unsafe(addr(ch.volume_mixer)),
                                                 ch.volume.value * mix_gain(ch), ramp)
        } elif (moved) {
            apply_volume(ch)
        }
    }
}

class AudioSourcePCM : AudioSource {
    samples : array<float>
    offsetFrames : int
    def AudioSourcePCM(ch, rate : int; var smp : array<float>) {
        bitrate = rate
        channels = ch
        samples <- smp
        offsetFrames = 0
    }
    def override append(var data : array<float>) : bool {
        append_temporary(data)
        delete data
        return true
    }
    def override append_temporary(data : array<float>) : bool {
        let ofs = length(samples)
        let nsmp = length(data)
        samples |> ensure_capacity(ofs + nsmp)
        samples |> resize(ofs + nsmp)
        unsafe {
            memcpy(addr(samples[ofs]), addr(data[0]), nsmp * 4)
        }
        return true
    }
    def finalize {
        delete samples
    }
    def override get_samples(nframes : int) : array<float> {
        var data : array<float>
        let psmp = offsetFrames * channels
        let nsmp = min(length(samples) - psmp, nframes * channels)
        if (nsmp > 0) {
            data |> resize(nsmp)
            unsafe {
                memcpy(addr(data[0]), addr(samples[psmp]), nsmp * 4)
            }
            offsetFrames += nsmp / channels
        }
        return <- data
    }
    def override set_position(pos : uint64) : uint64 {
        offsetFrames = clamp(int(pos), 0, length(samples) / channels)
        return uint64(offsetFrames)
    }
}

struct StreamChunk {
    samples : array<float>
}

class AudioSourcePCMStream : AudioSource {
    chunks : array<StreamChunk>
    consumed : uint64 = 0ul  // frames of actual audio consumed (excludes silence)
    queued_samples, underrun_frames, underruns : uint64
    def AudioSourcePCMStream(ch, rate : int) {
        bitrate = rate
        channels = ch
    }
    def override append(var data : array<float>) : bool {
        queued_samples += uint64(long_length(data))
        chunks |> emplace(StreamChunk(samples <- data))
        return true
    }
    def override append_temporary(data : array<float>) : bool {
        queued_samples += uint64(long_length(data))
        chunks |> emplace(StreamChunk(samples <- clone_to_move(data)))
        return true
    }
    def finalize {
        delete chunks
    }
    def override get_samples(nframes : int) : array<float> {
        var data : array<float>
        let nsmp = nframes * channels
        data |> resize(nsmp)
        var ofs = 0
        while (ofs < nsmp && !empty(chunks)) {
            let ncopy = min(length(chunks[0].samples), nsmp - ofs)
            if (ncopy != 0) {
                unsafe {
                    memcpy(unsafe(addr(data[ofs])), unsafe(addr(chunks[0].samples[0])), ncopy * 4)
                }
                chunks[0].samples |> erase(0, ncopy)
                if (chunks[0].samples |> empty) {
                    delete chunks[0].samples
                    chunks |> erase(0)
                }
                ofs += ncopy
            } else {
                break
            }
        }
        queued_samples -= uint64(ofs)
        if (ofs < nsmp) { underruns++; underrun_frames += uint64((nsmp - ofs) / channels) }
        consumed += uint64(ofs / channels)
        return <- data
    }
    def override update_status(var status : AudioChannelStatus) {
        status.stream_queued_frames = queued_samples / uint64(channels)
        status.stream_underrun_frames = underrun_frames
        status.stream_underruns = underruns
        status.stream_que_length = length(chunks)
        status.consumed_position = consumed
    }
}

class AudioSourcePCMLoop : AudioSource {
    samples : array<float>
    offset  : int
    def AudioSourcePCMLoop(ch, rate : int; var smp : array<float>) {
        bitrate = rate
        channels = ch
        samples <- smp
        offset = 0
    }
    def finalize {
        delete samples
    }
    def override get_samples(nframes : int) : array<float> {
        var data : array<float>
        let lsamples = length(samples)
        let wsmp = nframes * channels
        data |> resize(wsmp)
        var dofs = 0
        while (dofs < wsmp) {
            let lsmp = min(lsamples, offset + wsmp - dofs)
            let nsmp = lsmp - offset
            if (nsmp != 0) {
                unsafe {
                    memcpy(unsafe(addr(data[dofs])), unsafe(addr(samples[offset])), nsmp * 4)
                }
                offset += nsmp
            } else {
                offset = 0
            }
            dofs += nsmp
        }
        return <- data
    }
    def override append(var data : array<float>) : bool => false
    def override append_temporary(data : array<float>) : bool => false
    def override set_position(pos : uint64) : uint64 {
        let offsetFrames = clamp(int(pos), 0, length(samples) / channels)
        offset = offsetFrames * channels
        return uint64(offsetFrames)
    }
}

class AudioSourceDecoder : AudioSource {
    decoder : ma_decoder?
    isReady : bool = false
    def AudioSourceDecoder {
        pass
    }
    def initFromFile(filename : string; rate, nChannels : int) {
        decoder = new ma_decoder
        var config <- ma_decoder_config_init(ma_format.ma_format_f32, uint(channels), uint(rate))
        let result = ma_decoder_init_file(filename, unsafe(addr(config)), decoder)
        if (result == ma_result.MA_SUCCESS) {
            initFromDecoder(decoder, rate, nChannels)
        }
    }
    def initFromDecoder(var dec : ma_decoder?; rate, nChannels : int) {
        bitrate = rate
        channels = nChannels
        decoder = dec
        isReady = true
    }
    def finalize {
        if (isReady) {
            ma_decoder_uninit(decoder)
        }
        unsafe {
            delete decoder
        }
    }
    def override ready : bool => isReady
    def override get_samples(nframes : int) : array<float> {
        var samples : array<float>
        samples |> resize(nframes * channels)
        let rframes = int(ma_decoder_read_pcm_frames(
            decoder,
            unsafe(addr(samples[0])),
            uint64(nframes)))
        samples |> resize(rframes * channels)
        return <- samples
    }
    def override append(var data : array<float>) : bool => false
    def override append_temporary(data : array<float>) : bool => false
    def override set_position(pos : uint64) : uint64 {
        ma_decoder_seek_to_pcm_frame(decoder, pos)
        var cursor : uint64
        ma_decoder_get_cursor_in_pcm_frames(decoder, unsafe(addr(cursor)))
        return cursor
    }
}


class AudioSourceDecoderLoop : AudioSourceDecoder {
    def override get_samples(nframes : int) : array<float> {
        var samples : array<float>
        samples |> resize(nframes * channels)
        var framesRemaining = nframes

        var tries = 1000
        while (framesRemaining > 0 && tries > 0) {
            let framesRead = int(ma_decoder_read_pcm_frames(
                decoder,
                unsafe(addr(samples[(nframes - framesRemaining) * channels])),
                uint64(framesRemaining)))
            if (framesRead < framesRemaining) {
                ma_decoder_seek_to_pcm_frame(decoder, 0ul)
            }
            framesRemaining -= framesRead
            tries --
        }

        return <- samples
    }
    def override set_position(pos : uint64) : uint64 {
        let res = ma_decoder_seek_to_pcm_frame(decoder, pos)
        if (res == ma_result.MA_SUCCESS) {
            return pos
        }
        // seek failed, try to wrap into the valid range, slow code, but works
        let nframes = ma_decoder_get_length_in_pcm_frames(decoder)
        if (nframes > 0ul) {
            let newPos = pos % nframes
            let newRes = ma_decoder_seek_to_pcm_frame(decoder, newPos)
            if (newRes == ma_result.MA_SUCCESS) {
                return newPos
            }
        }
        // no luck, return current position
        var cursor : uint64
        ma_decoder_get_cursor_in_pcm_frames(decoder, unsafe(addr(cursor)))
        return cursor
    }
}


def remove_channel(srci : int) {
    g_channels[srci]->report_eos()
    let sid = g_channels[srci].sid
    if (sid != INVALID_SID) {
        g_sid_2_channel |> erase(sid)
    }
    unsafe {
        delete g_channels[srci]
    }
    g_channels |> erase(srci)
}

var g_head_position : float3
var g_head_direction : float3 = float3(0., 1., 0.)
var g_head_velocity : float3

//! HRTF routing budget — at most this many is3D channels (closest to head) run through HRTF each frame; the rest run simulated-3D (pan + attenuation).
var g_hrtf_budget : int = 32

//! Calibrated normalizer applied to simulated-3D channels so their perceived loudness matches HRTF channels at the same position. Measured once in initialize_mixer.
var g_hrtf_frontal_gain : float = 1.0

// Scratch array reused each update_hrtf frame to avoid per-frame allocation; tuple of (distance² to head, g_channels index).
var g_hrtf_scratch : array<tuple<dist2 : float; idx : int>>

def public hrtf_budget_classify(rank, budget : int; wasHrtf : bool) : bool {
    //! Decide whether a 3D channel at the given closest-to-head ``rank`` should run HRTF or simulated 3D,
    //! given the current ``budget`` and whether the channel was HRTF on the previous frame.
    //! Applies a sticky-rank margin to prevent flapping when two channels swap rank between frames,
    //! while clamping to 0 when budget is 0 so "all simulated" actually clears in-flight HRTF channels.
    let stickyTop = budget > 0 ? budget + max(2, budget / 10) : 0
    return wasHrtf ? rank < stickyTop : rank < budget
}

def update_hrtf(dt : float; nFrames : uint64) {
    // Pass 1: rank 3D channels by distance² and assign is_hrtf with a sticky-margin rule.
    // The sticky margin prevents thrashing when two channels swap rank near the budget boundary.
    g_hrtf_scratch |> clear()
    for (i in range(length(g_channels))) {
        let ch = g_channels[i]
        if (ch.is3D && !ch.stop) {
            let delta = ch.position3d - g_head_position
            g_hrtf_scratch |> push((dist2 = dot(delta, delta), idx = i))
        }
    }
    g_hrtf_scratch |> sort() <| cmp_by(_.dist2)
    let total3D = length(g_hrtf_scratch)
    let budget = g_hrtf_budget
    var hrtfCount = 0
    for (rank in range(total3D)) {
        let chIdx = g_hrtf_scratch[rank].idx
        var ch = g_channels[chIdx]
        let wasHrtf = ch.is_hrtf
        let newHrtf = hrtf_budget_classify(rank, budget, wasHrtf)
        if (newHrtf != wasHrtf) {
            // linear_pan=true for HRTF (input is stereo from HRTF, unity at center); =false for simulated (constant-power panning of mono)
            ma_volume_mixer_set_linear_pan(unsafe(addr(ch.volume_mixer)), newHrtf)
            ch.is_hrtf = newHrtf
        }
        if (newHrtf) {
            hrtfCount ++
        }
    }
    g_stats_hrtf_count = hrtfCount
    g_stats_3d_count = total3D

    // Pass 2: per-channel position/pan/volume — routing decision already made above.
    for (ch in g_channels) {
        if (ch.is3D && !ch.stop) {
            var rxy = ch.position3d.xy - g_head_position.xy
            rxy = float2(rxy.x * g_head_direction.x + rxy.y * g_head_direction.y,
                        -rxy.x * g_head_direction.y + rxy.y * g_head_direction.x)
            let nrxy = normalize(rxy)
            if (ch.is_hrtf) {
                static_if (MA_HRTF) {
                    let asimuth = atan2(nrxy.y, nrxy.x)
                    let elevation = atan2(ch.position3d.z - g_head_position.z, length(rxy))
                    let iasimuth = int(asimuth * 180. / PI)
                    let ielevation = int(elevation * 180. / PI)
                    ma_hrtf_set_direction(unsafe(addr(ch.hrtf)), iasimuth, ielevation)
                }
                // HRTF carries spatial cues; keep the volume_mixer's pan centered
                ma_volume_mixer_set_pan(unsafe(addr(ch.volume_mixer)), 0.0)
            } else {
                // simulated 3D — constant-power pan via the volume_mixer
                ma_volume_mixer_set_pan(unsafe(addr(ch.volume_mixer)), nrxy.y)
            }
            // volume attenuation — ramp over frame to avoid clicks. Simulated channels are scaled by the
            // calibrated frontal-gain normalizer so they match HRTF channels at the same position.
            let distance = length(ch.position3d - g_head_position)
            let attn = compute_attenuation(ch.attenuation, distance)
            let modeGain = ch.is_hrtf ? 1.0 : g_hrtf_frontal_gain
            let target = ch.volume.value * attn * mix_gain(ch) * modeGain
            if (ch.setup3D || !channel_mixes(ch)) {
                ma_volume_mixer_set_volume(unsafe(addr(ch.volume_mixer)), target)
                ch.setup3D = false
            } else {
                ma_volume_mixer_set_volume_over_time(unsafe(addr(ch.volume_mixer)), target, nFrames)
            }
            // doppler
            let vrel = g_head_velocity - ch.velocity3d
            let r = normalize(ch.position3d - g_head_position)
            let v = clamp(dot(vrel, r), -MAX_SPEED_OF_OBJECT, MAX_SPEED_OF_OBJECT)
            let doppler = 1. + v / SPEED_OF_SOUND
            ch.doppler = lerp(ch.doppler, doppler, 1.0 - exp(-max(LOG2 * dt, FLT_MIN) / 0.15))
        }
    }
}

struct AudioCommandAddDecoder {
    sid : SID
    decoder : uint64      //! opaque ma_decoder? (archive-safe)
    rate : int
    channels : int
    loop : bool
}

struct AudioCommandAddDecoder3D : AudioCommandAddDecoder {
    position : float3
    attenuation : Attenuation
}

struct AudioCommandAddPCM {
    sid : SID
    samples : array<float>
    rate : int
    channels : int
    loop : bool
}

struct AudioCommandAddPCM3D : AudioCommandAddPCM {
    position : float3
    attenuation : Attenuation
}

struct AudioCommandAddPCMStream {
    sid : SID
    rate : int
    channels : int
    loop : bool
}

struct AudioCommandAddPCMStream3D : AudioCommandAddPCMStream {
    position : float3
    attenuation : Attenuation
}

struct AudioCommandStatus {
    sid : SID
    status : uint64       //! opaque SeqBox? (archive-safe)
}

struct AudioCommandSoundPosition3D {
    sid : SID
    position : float3
    velocity : float3
}

struct AudioCommandHeadPosition3D {
    position : float3
    direction : float3
    velocity : float3
}

// Archive overloads for C++ ManagedStructureAnnotation types — POD, serialize raw.
def serialize(var arch : Archive; var value : ma_chorus_config) {
    arch |> serialize_raw(value)
}

def serialize(var arch : Archive; var value : I3DL2ReverbProperties) {
    arch |> serialize_raw(value)
}

variant AudioCommand {
    shutdown                : bool
    add_decoder             : AudioCommandAddDecoder
    add_decoder_3d          : AudioCommandAddDecoder3D
    add_pcm                 : AudioCommandAddPCM
    add_pcm_3d              : AudioCommandAddPCM3D
    add_pcm_stream          : AudioCommandAddPCMStream
    add_pcm_stream_3d       : AudioCommandAddPCMStream3D
    append_pcm              : tuple<sid : SID; samples : array<float>>
    append_box_pcm          : tuple<sid : SID; box : uint64>  //! opaque LockBox? (archive-safe)
    pause                   : tuple<sid : SID; paused : bool; time : float>
    volume                  : tuple<sid : SID; volume : float; time : float>
    pan                     : tuple<sid : SID; pan : float>
    pitch                   : tuple<sid : SID; pitch : float>
    global_pitch            : float
    stop                    : tuple<sid : SID; time : float>
    head_transform          : AudioCommandHeadPosition3D
    sound_position          : AudioCommandSoundPosition3D
    status                  : AudioCommandStatus
    reverb                  : tuple<sid : SID; properties : I3DL2ReverbProperties>
    chorus_cmd              : tuple<sid : SID; config : ma_chorus_config>
    set_playback_position   : tuple<sid : SID; position : uint64>
    global_pause            : bool
    global_volume           : float
    ignore_global_volume    : tuple<sid : SID; value : bool>
    hrtf_budget             : int
    system_memory_box       : uint64
    system_stats_box        : uint64       //! opaque SeqBox? (archive-safe)
    add_pcm_unpaused        : AudioCommandAddPCM
    sound_bus               : tuple<sid : SID; bus : int>
    bus_volume              : tuple<bus : int; volume : float; time : float>
    bus_player_volume       : tuple<bus : int; volume : float>
    bus_pause               : tuple<bus : int; paused : bool; time : float>
}

var g_command_stream : Stream?

[pinvoke, export]
def setup_command_processor(var s : Stream?) {
    g_command_stream = s
    g_command_stream |> add_ref
}

[arch(at="../ARCHITECTURE.md#channel-native-state-in-place")]
def private new_channel(var src : AudioSource?) : AudioChannel? {
    var channel = new AudioChannel(src)
    channel->init_in_place()
    return channel
}

def add_channel(sid : SID; var channel : AudioChannel?) {
    g_channels |> push(channel)
    if (sid != INVALID_SID) {
        channel.sid = sid
        g_sid_2_channel |> insert(sid, channel)
    }
    apply_volume(channel)
}

def add_channel_3d(sid : SID; position : float3; attenuation : Attenuation;
                   var channel : AudioChannel?) {
    channel.position3d = position
    channel.attenuation = attenuation
    channel->set3D()
    add_channel(sid, channel)
}

def public audio_system_release_context {
    //! Release the mixer context reference. Commands buffered in the stream are drained on the mixer context.
    if (g_command_stream != null) {
        unsafe(invoke_in_context(mixer_context(), "command_processor"))
    }
}

def private add_pcm_channel(var command : AudioCommandAddPCM; unpaused : bool) {
    var decoder : audio_boost::AudioSource?
    if (command.loop) {
        decoder = new AudioSourcePCMLoop(command.channels, command.rate, command.samples)
    } else {
        decoder = new AudioSourcePCM(command.channels, command.rate, command.samples)
    }
    var channel = new_channel(decoder)
    channel.ignoreGlobalPause = unpaused
    add_channel(command.sid, channel)
}

[pinvoke]
def command_processor {  // nolint:STYLE038 - one arm per AudioCommand variant
    return if (g_command_stream == null)
    g_command_stream |> gather_archive() $(var cmd : AudioCommand) {  // nolint:STYLE037 - the ladder IS the command dispatch table
        if (cmd is shutdown) {
            unsafe {
                delete g_channels
            }
            g_sid_2_channel |> clear()
            for (b in g_buses) {
                b = SoundBus()
            }
            if (g_stats_box != null) {
                g_stats_box |> seq_box_release
            }
            if (g_memory_box != null){g_memory_box |> seq_box_release}
            g_command_stream |> release
        } elif (cmd is add_decoder) {
            assume dcmd = cmd as add_decoder
            var decoder : AudioSourceDecoder?
            if (dcmd.loop) {
                decoder = new AudioSourceDecoderLoop()
            } else {
                decoder = new AudioSourceDecoder()
            }
            decoder->initFromDecoder(unsafe(reinterpret<ma_decoder?>(dcmd.decoder)), dcmd.rate,
                                     dcmd.channels)
            add_channel(dcmd.sid) <| new_channel(decoder)
        } elif (cmd is add_decoder_3d) {
            assume dcmd = cmd as add_decoder_3d
            var decoder : AudioSourceDecoder?
            if (dcmd.loop) {
                decoder = new AudioSourceDecoderLoop()
            } else {
                decoder = new AudioSourceDecoder()
            }
            decoder->initFromDecoder(unsafe(reinterpret<ma_decoder?>(dcmd.decoder)), dcmd.rate,
                                     dcmd.channels)
            add_channel_3d(dcmd.sid, dcmd.position, dcmd.attenuation) <| new_channel(decoder)
        } elif (cmd is add_pcm_stream) {
            assume pcmd = cmd as add_pcm_stream
            var decoder = new AudioSourcePCMStream(pcmd.channels, pcmd.rate)
            add_channel(pcmd.sid) <| new_channel(decoder)
        } elif (cmd is add_pcm_stream_3d) {
            assume pcmd = cmd as add_pcm_stream_3d
            var decoder = new AudioSourcePCMStream(pcmd.channels, pcmd.rate)
            add_channel_3d(pcmd.sid, pcmd.position, pcmd.attenuation) <| new_channel(decoder)
        } elif (cmd is add_pcm) {
            add_pcm_channel(cmd as add_pcm, false)
        } elif (cmd is add_pcm_unpaused) {
            add_pcm_channel(cmd as add_pcm_unpaused, true)
        } elif (cmd is add_pcm_3d) {
            assume pcmd = cmd as add_pcm_3d
            var decoder : audio_boost::AudioSource?
            if (pcmd.loop) {
                decoder = new AudioSourcePCMLoop(pcmd.channels, pcmd.rate, pcmd.samples)
            } else {
                decoder = new AudioSourcePCM(pcmd.channels, pcmd.rate, pcmd.samples)
            }
            add_channel_3d(pcmd.sid, pcmd.position, pcmd.attenuation) <| new_channel(decoder)
        } elif (cmd is append_pcm) {
            assume pcmd = cmd as append_pcm
            g_sid_2_channel |> get(pcmd.sid) $(var ch : AudioChannel?&) {
                ch.source->append(pcmd.samples)
            }
        } elif (cmd is append_box_pcm) {
            assume pcmd = cmd as append_box_pcm
            var box = unsafe(reinterpret<LockBox?>(pcmd.box))
            box |> grab() $(var samples : array<float>) {
                g_sid_2_channel |> get(pcmd.sid) $(var ch : AudioChannel?&) {
                    ch.source->append_temporary(samples)
                }
            }
        } elif (cmd is pause) {
            let pcmd = cmd as pause
            g_sid_2_channel |> get(pcmd.sid) $(var ch : AudioChannel?&) {
                ch.want_paused = pcmd.paused
                apply_pause(ch, pcmd.time)
            }
        } elif (cmd is volume) {
            let vcmd = cmd as volume
            g_sid_2_channel |> get(vcmd.sid) $(var ch : AudioChannel?&) {
                return if (ch.stop)
                fade_to(ch.volume, vcmd.volume, vcmd.time)
                // A later fade in this batch starts at the jump.
                // Spatial voices get their gain in update_hrtf.
                if (vcmd.time <= 0.) {
                    ch.volume.value = vcmd.volume
                    if (!ch.is3D) {
                        apply_volume(ch)
                    }
                }
            }
        } elif (cmd is pan) {
            let vcmd = cmd as pan
            g_sid_2_channel |> get(vcmd.sid) $(var ch : AudioChannel?&) {
                ma_volume_mixer_set_pan(unsafe(addr(ch.volume_mixer)), vcmd.pan)
            }
        } elif (cmd is pitch) {
            let pcmd = cmd as pitch
            g_sid_2_channel |> get(pcmd.sid) $(var ch : AudioChannel?&) {
                ch.pitch = pcmd.pitch
            }
        } elif (cmd is global_pitch) {
            g_pitch = cmd as global_pitch
        } elif (cmd is global_pause) {
            g_pause = cmd as global_pause // todo: envelope?
        } elif (cmd is global_volume) {
            retarget(g_master, cmd as global_volume, empty(g_channels) ? 0. : USER_VOLUME_FADE)
        } elif (cmd is ignore_global_volume) {
            let icmd = cmd as ignore_global_volume
            g_sid_2_channel |> get(icmd.sid) $(var ch : AudioChannel?&) {
                return if (ch.stop)
                ch.ignoreGlobalVolume = icmd.value
                return if (ch.is3D)
                apply_volume(ch)
            }
        } elif (cmd is hrtf_budget) {
            g_hrtf_budget = max(0, cmd as hrtf_budget)
        } elif (cmd is system_memory_box) {
            if (g_memory_box != null){g_memory_box |> seq_box_release}
            g_memory_box = unsafe(reinterpret<SeqBox?>(cmd as system_memory_box))
        } elif (cmd is system_stats_box) {
            let sbox = cmd as system_stats_box
            if (g_stats_box != null) {
                g_stats_box |> seq_box_release
            }
            // Reset the rolling window so a re-registered box starts with a clean accumulator
            // instead of inheriting partial data from the previous registration.
            g_stats_callbacks = 0ul
            g_stats_last_callback = 0l
            g_stats_max_mix_ms = 0.0lf
            g_stats_max_callback_gap_ms = 0.0lf
            g_stats_window_time_ms = 0.0lf
            g_stats_window_samples = 0ul
            g_stats_recent_util_pct = 0.0
            g_stats_box = unsafe(reinterpret<SeqBox?>(sbox))
        } elif (cmd is stop) {
            let scmd = cmd as stop
            g_sid_2_channel |> get(scmd.sid) $(var ch : AudioChannel?&) {
                if (scmd.time > 0.) {
                    let nFrames = uint64(scmd.time * float(MA_SAMPLE_RATE))
                    ma_volume_mixer_set_volume_over_time(unsafe(addr(ch.volume_mixer)), 0., nFrames)
                    ch.stop = true
                } else {
                    ma_volume_mixer_set_volume(unsafe(addr(ch.volume_mixer)), 0.)
                    ch.stop = true
                }
            }
        } elif (cmd is head_transform) {
            assume hcmd = cmd as head_transform
            g_head_position = hcmd.position
            g_head_direction = normalize(hcmd.direction)
            g_head_velocity = hcmd.velocity
        } elif (cmd is sound_position) {
            assume scmd = cmd as sound_position
            g_sid_2_channel |> get(scmd.sid) $(var ch : AudioChannel?&) {
                ch.position3d = scmd.position
                ch.velocity3d = scmd.velocity
            }
        } elif (cmd is status) {
            assume scmd = cmd as status
            var scmd_status = unsafe(reinterpret<SeqBox?>(scmd.status))
            let found = g_sid_2_channel |> get(scmd.sid) $(var ch : AudioChannel?&) {
                // Re-registering simply swaps the box: the old one is released, and a caller that
                // races another has a losing box rather than a dead process.
                if (ch.status != null) {
                    ch.status |> seq_box_release
                }
                ch.status = scmd_status
            }
            if (!found) {
                if (scmd_status != null) {
                    scmd_status |> publish(AudioChannelStatus(state = AudioChannelState.stopped))
                    scmd_status |> seq_box_release
                }
            }
        } elif (cmd is reverb) {
            assume rcmd = cmd as reverb
            g_sid_2_channel |> get(rcmd.sid) $(var ch : AudioChannel?&) {
                if (ch.reverb == null) {
                    ch.reverb = new I3DL2Reverb
                }
                ch.reverb |> set_sample_rate(float(MA_SAMPLE_RATE))
                ch.reverb |> set_properties(rcmd.properties)
            }
        } elif (cmd is chorus_cmd) {
            assume ccmd = cmd as chorus_cmd
            g_sid_2_channel |> get(ccmd.sid) $(var ch : AudioChannel?&) {
                if (ch.chorus == null) {
                    ch.chorus = new ma_chorus
                    chorus_init(ch.chorus, float(MA_SAMPLE_RATE))
                }
                chorus_set_config(ch.chorus, ccmd.config)
            }
        } elif (cmd is set_playback_position) {
            assume scmd = cmd as set_playback_position
            g_sid_2_channel |> get(scmd.sid) $(var ch : AudioChannel?&) {
                ch.playback_position = ch.source->set_position(scmd.position)
            }
        } elif (cmd is sound_bus) {
            let bcmd = cmd as sound_bus
            g_sid_2_channel |> get(bcmd.sid) $(var ch : AudioChannel?&) {
                assign_bus(ch, bcmd.bus)
            }
        } elif (cmd is bus_volume) {
            let bcmd = cmd as bus_volume
            let index = valid_bus(bcmd.bus)
            if (index != 0) {
                assume bus = g_buses[index]
                bus.game = bcmd.volume
                fade_to(bus.gain, bus.game * bus.player, bcmd.time)
            }
        } elif (cmd is bus_player_volume) {
            let bcmd = cmd as bus_player_volume
            let index = valid_bus(bcmd.bus)
            if (index != 0) {
                assume bus = g_buses[index]
                bus.player = bcmd.volume
                retarget(bus.gain, bus.game * bus.player,
                         bus_has_sound(index) ? USER_VOLUME_FADE : 0.)
            }
        } elif (cmd is bus_pause) {
            let bcmd = cmd as bus_pause
            let index = valid_bus(bcmd.bus)
            if (index != 0) {
                g_buses[index].paused = bcmd.paused
                for (ch in g_channels) {
                    if (ch.bus == index && !ch.stop) {
                        apply_pause(ch, bcmd.time)
                    }
                }
            }
        } else {
            panic("unknown audio command {cmd}")
        }
    }
}

var g_limiter : ma_limiter
var g_mix_buffer : array<float>
var g_unpaused_limiter : ma_limiter
var g_unpaused_buffer, g_unpaused_output : array<float>
var g_pause : bool = false

// AudioSystemStats publication state (audio-context-side; main side holds the LockBox handle and read-grabs it).
var g_stats_box : SeqBox? = null
var g_memory_box : SeqBox? = null
var g_stats_callbacks = 0ul
var g_stats_last_callback = 0l
var g_stats_max_mix_ms = 0.0lf
var g_stats_max_callback_gap_ms = 0.0lf
var g_stats_window_time_ms = 0.0lf      // accumulated mixer wall time over the current window
var g_stats_window_samples = 0ul        // accumulated audio frames over the current window (flush gate: realTimeMs >= 1000)
var g_stats_recent_util_pct : float = 0.0
var g_stats_3d_count : int = 0
var g_stats_hrtf_count : int = 0

[arch(at="../ARCHITECTURE.md#pause-exempt-pcm")]
def private mix_bus(var data : array<float>#; channels, rate : int; dt : float;
                    var limiter : ma_limiter; var buffer : array<float>; unpaused : bool) {
    let output_samples = length(data) / channels
    let input_samples = int(ma_limiter_get_required_input_frame_count(
        unsafe(addr(limiter)), uint64(output_samples)))
    let current_samples = length(buffer) / channels
    let missing_samples = input_samples - current_samples
    if (missing_samples < 0) {
        panic("mixer bus unpaused={unpaused}: input={input_samples}"
            + " retained={current_samples} output={output_samples}")
    }
    buffer |> resize(input_samples * channels)
    array_view(buffer, current_samples * channels, missing_samples * channels) $(mix_data) {
        let count = length(g_channels)
        for (index in range(count)) {
            let position = count - index - 1
            assume channel = g_channels[position]
            if (channel.ignoreGlobalPause == unpaused
                    && !channel->mix(mix_data, channels, rate, dt)) {
                remove_channel(position)
            }
        }
    }
    ma_limiter_process_pcm_frames(unsafe(addr(limiter)), unsafe(addr(buffer[0])),
        unsafe(addr(data[0])), uint64(output_samples))
    buffer |> erase(0, output_samples * channels)
}

[export]
def mixer(var data : array<float>#; channels, rate : int; dt : float) {
    let t0 = ref_time_ticks()
    command_processor()
    update_gains(uint64(length(data) / channels))
    update_hrtf(dt, uint64(length(data) / channels))
    if (g_pause) {
        unsafe { memset32(addr(data[0]), 0u, length(data)) }
    } else {
        mix_bus(data, channels, rate, dt, g_limiter, g_mix_buffer, false)
    }
    resize(g_unpaused_output, length(data))
    array_view(g_unpaused_output, 0, length(g_unpaused_output)) $(output) {
        mix_bus(output, channels, rate, dt, g_unpaused_limiter, g_unpaused_buffer, true)
    }
    for (sample, unpaused in data, g_unpaused_output) {
        if (unpaused != 0.0) {
            sample = clamp(sample + unpaused, -MA_LIMITER_THRESHOLD, MA_LIMITER_THRESHOLD)
        }
    }
    let dt_ms = double(get_time_usec(t0)) / 1000.lf
    g_mixer_total_time += dt_ms
    g_mixer_total_samples += uint64(length(data) / channels)
    publish_audio_stats(dt_ms, uint64(length(data) / channels))
}

// Accumulate per-callback time + samples into a 1-second rolling window. On window flush, compute
// utilization (= mixer time / real time) and update the caller's stats LockBox so main thread can read it.
def private publish_audio_stats(dt_ms : double; frames : uint64) {
    return if (g_stats_box == null && g_memory_box == null)
    if (g_stats_last_callback != 0l) { g_stats_max_callback_gap_ms = max(
        g_stats_max_callback_gap_ms, double(get_time_nsec(g_stats_last_callback)) / 1000000.lf) }
    g_stats_last_callback = ref_time_ticks(); g_stats_callbacks++
    g_stats_max_mix_ms = max(g_stats_max_mix_ms, dt_ms)
    g_stats_window_time_ms += dt_ms
    g_stats_window_samples += frames
    let realTimeMs = double(g_stats_window_samples) * 1000.lf / double(MA_SAMPLE_RATE)
    if (realTimeMs < 1000.lf) return
    let util = g_stats_window_time_ms / realTimeMs * 100.lf
    g_stats_recent_util_pct = float(util)
    g_stats_window_time_ms = 0.0lf
    g_stats_window_samples = 0ul
    let snap = g_stats_recent_util_pct
    let hrtfCount = g_stats_hrtf_count
    let total3D = g_stats_3d_count
    if (g_memory_box != null){g_memory_box |> publish(context_memory())}
    if (g_stats_box != null){g_stats_box |> publish(AudioSystemStats(callbacks = g_stats_callbacks, max_mix_ms = g_stats_max_mix_ms, max_callback_gap_ms = g_stats_max_callback_gap_ms, utilization_pct = snap, hrtf_count = hrtfCount, total_3d = total3D))}
}

[init]
def initialize_mixer {
    if (this_context().category.audio) {
        this_context().name := "audio_mixer"
        ma_limiter_init(unsafe(addr(g_limiter)),
            MA_LIMITER_THRESHOLD,
            MA_LIMITER_ATTACK_TIME,
            MA_LIMITER_RELEASE_TIME,
            float(MA_SAMPLE_RATE),
            uint(MA_CHANNELS))
        ma_limiter_init(unsafe(addr(g_unpaused_limiter)), MA_LIMITER_THRESHOLD,
            MA_LIMITER_ATTACK_TIME, MA_LIMITER_RELEASE_TIME,
            float(MA_SAMPLE_RATE), uint(MA_CHANNELS))
        static_if (MA_HRTF) {
            calibrate_hrtf_frontal_gain()
        }
    }
}

// Measure the HRTF's broadband gain at azimuth=0, elevation=0 with a 1 kHz sine probe and
// compute the loudness-matching normalizer for the simulated-3D path.
//
// Derivation (per-channel amplitude at the volume_mixer output, head-on source):
//   * HRTF path:      linear pan, identity at pan=0  -> per-channel = HRIR_gain * input
//   * Simulated path: constant-power pan, 1/sqrt(2)  -> per-channel = 0.707 * input * normalizer
//   Equality at center =>  normalizer = HRIR_gain / 0.707 = HRIR_gain * sqrt(2)
//
// HRIR_gain is the sine-input amplitude ratio (≈ |H(1 kHz)|, the magnitude of the HRIR's transfer
// function at the probe frequency). DC (a constant signal) is the worst probe because impulse-
// response filters attenuate DC strongly; sine at ~1 kHz gives a representative broadband estimate.
def private calibrate_hrtf_frontal_gain {
    let probeFrames = 2048
    let measureStart = 512    // skip the HRTF crossfade region; measure the steady-state tail
    var probe_hrtf : ma_hrtf
    ma_hrtf_init(unsafe(addr(probe_hrtf)), uint(MA_SAMPLE_RATE))
    // Per hrtf.h: first set_direction triggers a 256-sample crossfade against the zero filter;
    // the second call leaves needs_crossfade=0 so the steady-state output is a clean measurement.
    ma_hrtf_set_direction(unsafe(addr(probe_hrtf)), 0, 0)
    ma_hrtf_set_direction(unsafe(addr(probe_hrtf)), 0, 0)
    var input : array<float>
    input |> resize(probeFrames)
    let probeFreq = 1000.0
    let phaseStep = 2.0 * PI * probeFreq / float(MA_SAMPLE_RATE)
    for (i in range(probeFrames)) {
        input[i] = sin(phaseStep * float(i))
    }
    var output : array<float>
    output |> resize(probeFrames * 2)
    ma_hrtf_process_frames(unsafe(addr(probe_hrtf)),
        unsafe(addr(output[0])),
        unsafe(addr(input[0])),
        1u,
        uint(probeFrames))
    // Per-channel RMS over the steady-state tail; the frontal source is symmetric so average L+R.
    var sumSq = 0.0
    let nSamples = probeFrames - measureStart
    for (i in range(measureStart, probeFrames)) {
        let l = output[i * 2]
        let r = output[i * 2 + 1]
        sumSq += l * l + r * r
    }
    let perChannelRms = sqrt(sumSq / float(2 * nSamples))
    let inputRms = sqrt(0.5)                            // sine of amplitude 1.0
    let hrirGain = perChannelRms / inputRms             // ≈ |H(1 kHz)| of the frontal HRIR
    let normalizer = hrirGain * sqrt(2.0)               // compensates the -3 dB const-power center pan
    if (normalizer > 0.25 && normalizer < 4.0) {
        g_hrtf_frontal_gain = normalizer
    } else {
        to_log(LOG_WARNING, "HRTF calibration produced out-of-range normalizer={normalizer} (hrirGain={hrirGain}); using 1.414 fallback\n")
        g_hrtf_frontal_gain = sqrt(2.0)
    }
    ma_hrtf_uninit(unsafe(addr(probe_hrtf)))
    delete input
    delete output
    to_log(LOG_INFO, "HRTF frontal-gain calibration: perChannelRms={perChannelRms}, hrirGain={hrirGain}, normalizer={g_hrtf_frontal_gain}\n")
}
        /*
        ma_limiter_init_linear(unsafe(addr(g_limiter)),
            uint(MA_CHANNELS))
        */
        // print("limiter requires {int(g_limiter.attack_samples)} samples, {int(double(g_limiter.attack_samples)*1000.0lf/double(MA_SAMPLE_RATE))} ms\n")

[finalize]
def finalize_mixer {
    if (this_context().category.audio) {
        ma_limiter_uninit(unsafe(addr(g_limiter)))
        ma_limiter_uninit(unsafe(addr(g_unpaused_limiter)))
        delete g_unpaused_buffer; delete g_unpaused_output
        delete g_mix_buffer
        if (g_mixer_total_samples > 0ul) {
            let SPEED = g_mixer_total_time / double(g_mixer_total_samples)
            let SPEED_OF_LIGHT = 1000.lf / 48000.lf
            let UTILIZATION = int(SPEED / SPEED_OF_LIGHT * 1000.lf)
            to_log(0, "mixer {UTILIZATION/10}.{UTILIZATION%10}% utilization\n")
        }
    }
}

tuple public AudioSystemChannels {
    command : Stream ?
    next_sid : Atomic64 ?
}

def public audio_user_args(args : array<string>) : tuple<null_device : bool; volume : float> {
    //! The audio knobs every app gets from its user args: `--null-audio` (run on the null backend, no
    //! device) and `--volume V` (master volume, clamped 0..1). `volume < 0` means not given or not a number.
    var res = (null_device = false, volume = -1.0)
    for (i in range(length(args))) {
        if (args[i] == "--null-audio") {
            res.null_device = true
        } elif (args[i] == "--volume" && i + 1 < length(args)) {
            let parsed = try_to_float(args[i + 1])
            if (is_ok(parsed)) {
                res.volume = clamp(unwrap(parsed), 0.0, 1.0)
            } else {
                to_log(LOG_WARNING, "audio: --volume {args[i + 1]} is not a number, ignored\n")
            }
        }
    }
    return res
}

def public audio_system_create : AudioSystemChannels {
    //! Low-level: creates the audio system. Prefer with_audio_system. Applies `audio_user_args` to the
    //! user args (after `--` interpreted, argv[1..] as a standalone exe - `get_user_args` picks).
    let knobs = audio_user_args(get_user_args())
    if (knobs.null_device) {
        sound_set_null_device(true)
        to_log(LOG_INFO, "audio: --null-audio, using the null backend\n")
    }
    sound_initalize(@@mixer, MA_SAMPLE_RATE, MA_CHANNELS, this_context())
    var s = unsafe(stream_create())
    s |> add_ref()
    g_command_stream = s
    g_sound_sid = atomic64_create()
    unsafe(invoke_in_context(mixer_context(), "setup_command_processor", s))
    if (knobs.volume >= 0.0) {
        set_global_volume(knobs.volume)
        to_log(LOG_INFO, "audio: --volume {knobs.volume}\n")
    }
    return (command = s, next_sid = g_sound_sid)
}

[unused_argument(next_sid)]
def public audio_system_finalize(var s : Stream?&; var next_sid : Atomic64?) {
    //! Low-level: shuts down the audio system. A null stream in the caller's copy - a reload
    //! zeroed it, or init never reached audio_system_create - shuts down whatever the module
    //! holds, so nothing stays up past the real shutdown.
    if (s == null) {
        s = g_command_stream
    }
    return if (s == null)
    s |> push_archive(AudioCommand(shutdown = true))
    unsafe(invoke_in_context(mixer_context(), "command_processor"))
    sound_finalize()
    g_command_stream |> release
    s |> join
    unsafe(stream_remove(s))
    unsafe(atomic64_remove(g_sound_sid))
}

def public with_audio_system(blk : block) {
    //! Initializes the audio system, runs the block, then shuts down. All audio API calls must happen inside this block.
    var channels = audio_system_create()
    invoke(blk)
    audio_system_finalize(channels.command, channels.next_sid)
}

var private g_sound_sid : Atomic64?

def public generate_sound_sid {
    //! generate unique ID for sound
    return g_sound_sid |> inc() |> uint64()
}

def make_decoder(filename : string; rate, channels : int) : ma_decoder? {
    var decoder = new ma_decoder
    var config <- ma_decoder_config_init(ma_format.ma_format_f32, uint(channels), uint(rate))
    let result = ma_decoder_init_file(filename, unsafe(addr(config)), decoder)
    if (result != ma_result.MA_SUCCESS) return null
    return decoder
}

// Batch: each command is archive-serialized once, accumulated into array<array<uint8>>,
// then pushed atomically as one Stream batch.
var global_batch : array<array<uint8>>?

[deprecated(message="use `batch(cb)` instead")]
def public begin_batch() {
    //! Deprecated. Use ``batch() { ... }`` instead.
    if (global_batch != null) {
        panic("nested batch")
    }
    var tempBatch = new array<array<uint8>>()
    global_batch = tempBatch
}

[deprecated(message="use `batch(cb)` instead")]
def public end_batch() {
    //! Deprecated. Use ``batch() { ... }`` instead.
    if (global_batch == null) {
        panic("no batch")
    }
    g_command_stream |> push_batch(*global_batch)
    delete *global_batch
    global_batch = null
}

def public batch(cb : block) {
    //! Execute a block of audio commands as a single atomic batch.
    if (global_batch != null) {
        panic("nested batch")
    }
    var tempBatch : array<array<uint8>>

    global_batch = unsafe(addr(tempBatch))
    cb |> invoke()
    global_batch = null

    g_command_stream |> push_batch(tempBatch)
    delete tempBatch
}

def push_cmd(var cmd : AudioCommand) {
    var bytes <- mem_archive_save(cmd)
    delete cmd
    if (global_batch != null) {
        *global_batch |> emplace(bytes)
    } else {
        g_command_stream |> push(bytes)
        delete bytes
    }
}

[arch(at="../ARCHITECTURE.md#sound-buses")]
def private push_play(sid : SID; bus : int; var cmd : AudioCommand) {
    if (bus == 0) {
        push_cmd(cmd)
    } elif (global_batch != null) {
        push_cmd(cmd)
        push_cmd(AudioCommand(sound_bus = (sid = sid, bus = bus)))
    } else {
        batch() $ {
            push_cmd(cmd)
            push_cmd(AudioCommand(sound_bus = (sid = sid, bus = bus)))
        }
    }
}

def public play_sound_from_file(filename : string; rate, channels : int; sid : SID = INVALID_SID;
                                loop : bool = false; bus : int = 0) {
    //! plays sound from file. If sid is INVALID_SID, a new SID is generated.
    //! note - this function is blocking for the duration of the decoder creation
    let decoder = make_decoder(filename, rate, channels)
    if (decoder == null) return INVALID_SID
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_decoder = AudioCommandAddDecoder(sid = useSid,
                                                               decoder = intptr(decoder),
        rate = rate, channels = channels, loop = loop)))
    return useSid
}

def public play_3d_sound_from_file(filename : string; position : float3; attenuation : Attenuation;
                                   rate, channels : int; sid : SID = INVALID_SID;
                                   loop : bool = false; bus : int = 0) {
    //! plays 3D sound from file. If sid is INVALID_SID, a new SID is generated.
    //! note - this function is blocking for the duration of the decoder creation
    let decoder = make_decoder(filename, rate, channels)
    if (decoder == null) return INVALID_SID
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_decoder_3d =
        AudioCommandAddDecoder3D(sid = useSid, decoder = intptr(decoder), rate = rate,
                                 channels = channels, position = position,
            attenuation = attenuation, loop = loop)))
    return useSid
}

def public play_sound_from_pcm_stream(rate, channels : int; sid : SID = INVALID_SID;
                                      bus : int = 0) {
    //! Create a PCM streaming channel. Feed it samples with append_to_pcm. If sid is INVALID_SID, a new SID is generated.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_pcm_stream <-
        AudioCommandAddPCMStream(sid = useSid, rate = rate, channels = channels)))
    return useSid
}

def public play_3d_sound_from_pcm_stream(position : float3; attenuation : Attenuation; rate,
                                         channels : int; sid : SID = INVALID_SID; bus : int = 0) {
    //! Create a 3D PCM streaming channel. Feed it samples with append_to_pcm. If sid is INVALID_SID, a new SID is generated.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_pcm_stream_3d <-
        AudioCommandAddPCMStream3D(sid = useSid, rate = rate, channels = channels,
                                   position = position, attenuation = attenuation)))
    return useSid
}

[arch(at="../ARCHITECTURE.md#pause-exempt-pcm")]
def public play_sound_from_pcm(rate, channels : int; var samples : array<float>;
                               sid : SID = INVALID_SID; ignore_global_pause : bool = false;
                               bus : int = 0) {
    //! Plays PCM data, optionally exempt from global pause.
    //! Generates an SID when omitted.
    //! Per-sound pause, stop, pitch and volume still apply.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    var command = AudioCommandAddPCM(sid = useSid, rate = rate, channels = channels,
        samples <- samples, loop = false)
    if (ignore_global_pause) { push_play(useSid, bus, AudioCommand(add_pcm_unpaused <- command)) }
    else { push_play(useSid, bus, AudioCommand(add_pcm <- command)) }
    return useSid
}

def public play_sound_loop_from_pcm(rate, channels : int; var samples : array<float>;
                                    sid : SID = INVALID_SID; bus : int = 0) {
    //! plays looping sound from PCM data. If sid is INVALID_SID, a new SID is generated.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_pcm <- AudioCommandAddPCM(sid = useSid, rate = rate,
                                                        channels = channels, samples <- samples,
        loop = true)))
    return useSid
}

def public play_3d_sound_from_pcm(position : float3; attenuation : Attenuation; rate,
                                  channels : int; var samples : array<float>;
                                  sid : SID = INVALID_SID; bus : int = 0) {
    //! plays 3D sound from PCM data. If sid is INVALID_SID, a new SID is generated.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_pcm_3d <-
        AudioCommandAddPCM3D(sid = useSid, rate = rate, channels = channels, samples <- samples,
                             loop = false, position = position, attenuation = attenuation)))
    return useSid
}

def public play_3d_sound_loop_from_pcm(position : float3; attenuation : Attenuation; rate,
                                       channels : int; var samples : array<float>;
                                       sid : SID = INVALID_SID; bus : int = 0) {
    //! plays 3D looping sound from PCM data. If sid is INVALID_SID, a new SID is generated.
    let useSid = sid != INVALID_SID ? sid : generate_sound_sid()
    push_play(useSid, bus, AudioCommand(add_pcm_3d <-
        AudioCommandAddPCM3D(sid = useSid, rate = rate, channels = channels, samples <- samples,
                             loop = true, position = position, attenuation = attenuation)))
    return useSid
}

def public append_to_pcm(sid : SID; var samples : array<float>) {
    //! append samples to PCM stream
    push_cmd(AudioCommand(append_pcm <- (sid = sid, samples <- samples)))
    return sid
}

def public append_box_to_pcm(sid : SID; box : LockBox?; var samples : array<float>) {
    //! append samples from lock box to PCM stream. Box is grabbed and released on audio thread.
    //! samples buffer must outlive the grab — caller keeps it alive until box.isReady.
    _builtin_lockbox_fill(box, unsafe(addr(samples)))
    push_cmd(AudioCommand(append_box_pcm = (sid = sid, box = intptr(box))))
    return sid
}

def public set_pause(sid : SID; paused : bool; time : float = 0.002f) {
    //! pause or unpause sound; ``time`` is the fade duration in seconds (default ~2ms to avoid clicks)
    push_cmd(AudioCommand(pause = (sid = sid, paused = paused, time = time)))
    return sid
}

def public set_volume(sid : SID; volume : float; time : float = 0.002f) {
    //! set volume of sound
    push_cmd(AudioCommand(volume = (sid = sid, volume = volume, time = time)))
    return sid
}

def public set_pan(sid : SID; pan : float) {
    //! set pan of sound
    push_cmd(AudioCommand(pan = (sid = sid, pan = pan)))
    return sid
}

def public set_pitch(sid : SID; pitch : float) {
    //! set pitch of sound
    push_cmd(AudioCommand(pitch = (sid = sid, pitch = pitch)))
    return sid
}

def public set_global_pitch(pitch : float) {
    //! set global pitch of sounds
    push_cmd(AudioCommand(global_pitch = pitch))
}

def public set_global_pause(pause : bool) {
    //! Pauses ordinary sounds; pause-exempt PCM continues.
    push_cmd(AudioCommand(global_pause = pause))
}

def public set_global_volume(volume : float) {
    //! Set global master volume (multiplier for all currently-playing sounds).
    push_cmd(AudioCommand(global_volume = volume))
}

def public set_bus_volume(bus : int; volume : float; time : float = 0.) {
    //! Set the game's volume of a sound bus, 1 to
    //! ``MAX_SOUND_BUSES - 1``. ``time`` is the fade in seconds; 0 is a
    //! jump. It multiplies the volume ``set_bus_player_volume`` sets.
    push_cmd(AudioCommand(bus_volume = (bus = bus, volume = volume, time = time)))
}

def public set_bus_player_volume(bus : int; volume : float) {
    //! Set the player's volume of a sound bus, the one a settings menu
    //! saves. It multiplies the volume ``set_bus_volume`` sets, so
    //! neither overwrites the other.
    push_cmd(AudioCommand(bus_player_volume = (bus = bus, volume = volume)))
}

def public set_bus_pause(bus : int; paused : bool; time : float = 0.002f) {
    //! Pause or resume the sounds of a bus, those that start later
    //! included. A sound that ``set_pause`` paused stays paused when
    //! its bus resumes.
    push_cmd(AudioCommand(bus_pause = (bus = bus, paused = paused, time = time)))
}

def public set_ignore_global_volume(sid : SID; value : bool) {
    //! Make a channel ignore the global master volume and the volume of
    //! its sound bus (used by editor preview so muting the
    //! game's master volume does not silence the asset preview).
    push_cmd(AudioCommand(ignore_global_volume = (sid = sid, value = value)))
}

def public set_hrtf_budget(n : int) {
    //! Set the maximum number of 3D channels routed through HRTF each frame; the rest run simulated 3D
    //! (constant-power pan + distance attenuation, no convolution). Use 0 for all-simulated, or a large
    //! value (e.g. 999) for all-HRTF. Default is 32. The closest-to-head channels win the HRTF slots.
    push_cmd(AudioCommand(hrtf_budget = n))
}

def public set_audio_memory_box(var box : SeqBox?) {
    //! Publish ContextMemory once per second, independently of the optional stats box.
    if (box == null){push_cmd(AudioCommand(system_memory_box = 0ul)); return }
    box |> add_ref; box |> publish(ContextMemory())
    push_cmd(AudioCommand(system_memory_box = intptr(box)))
}

def public set_audio_stats_box(var box : SeqBox?) {
    //! Register a box to receive periodic AudioSystemStats updates from the audio thread.
    //! Each non-null registration starts a fresh measurement session.
    //! The audio thread publishes one snapshot per ~1-second window; read it on demand with
    //! ``box |> read() $(s : AudioSystemStats) { ... }``. Reading consumes nothing, so the same
    //! box serves any number of reads. Pass null to stop.
    if (box == null) {
        push_cmd(AudioCommand(system_stats_box = 0ul))
        return
    }
    box |> add_ref
    box |> publish(AudioSystemStats(utilization_pct = 0.0, hrtf_count = 0, total_3d = 0))
    push_cmd(AudioCommand(system_stats_box = intptr(box)))
}

def public stop(sid : SID; time : float = 0.0f) {
    //! stop sound
    push_cmd(AudioCommand(stop = (sid = sid, time = time)))
    return sid
}

def public set_head_position(pos, dir : float3; vel : float3 = float3(0.)) {
    //! set head position for 3D sound
    push_cmd(
             AudioCommand(
                          head_transform = AudioCommandHeadPosition3D(position = pos,
                                                                      direction = dir,
        velocity = vel)))
}

def public set_position(sid : SID; pos : float3; dir : float3 = float3(0.)) {
    //! set sound position for 3D sound
    push_cmd(
             AudioCommand(
                          sound_position = AudioCommandSoundPosition3D(sid = sid, position = pos,
        velocity = dir)))
    return sid
}

def public set_status_update(sid : SID; var status : SeqBox?) {
    //! Publish this sound's status into ``status`` until ``unset_status_update``.
    //! The box is seeded with ``starting`` here, on the calling thread, so it reads sensibly the
    //! instant this returns. Reading it never makes the mixer wait, and releasing it needs no
    //! ordering with the audio thread — see ``seq_box_release``.
    status |> add_ref
    status |> publish(AudioChannelStatus(state = AudioChannelState.starting))
    push_cmd(AudioCommand(status = AudioCommandStatus(sid = sid, status = intptr(status))))
    return sid
}

def public clear_status(var status : SeqBox?) {
    //! Drop the stored snapshot; the box reads back empty until the next publish.
    status |> clear
}

def public unset_status_update(sid : SID) {
    //! unset status for sound
    push_cmd(AudioCommand(status = AudioCommandStatus(sid = sid, status = 0ul)))
    return sid
}

def public set_reverb(sid : SID; reverb : I3DL2ReverbProperties) {
    //! set reverb for sound
    push_cmd(AudioCommand(reverb = (sid = sid, properties = reverb)))
    return sid
}

//! I3DL2 reverb preset names.
enum public ReverbPreset {
    Generic
    PaddedCell
    Room
    Bathroom
    LivingRoom
    StoneRoom
    Auditorium
    ConcertHall
    Cave
    Arena
    Hangar
    CarpetedHallway
    Hallway
    StoneCorridor
    Alley
    Forest
    City
    Mountains
    Quarry
    Plain
    ParkingLot
    SewerPipe
    Underwater
}

def public set_reverb_preset(sid : SID; preset : ReverbPreset) {
    //! set reverb from preset for sound
    return set_reverb(sid, get_preset(unsafe(reinterpret<I3DL2Preset>(preset))))
}

def public set_chorus(sid : SID; config : ma_chorus_config) {
    //! set chorus effect for sound
    push_cmd(AudioCommand(chorus_cmd = (sid = sid, config = config)))
    return sid
}

def public set_chorus_default(sid : SID) {
    //! set chorus effect with default settings for sound
    return set_chorus(sid, chorus_config_default())
}

def public set_playback_position(sid : SID; position : uint64) {
    //! set playback position for sound (in frames)
    push_cmd(AudioCommand(set_playback_position = (sid = sid, position = position)))
    return sid
}

def public decode_audio(data : array<uint8> | #; var channels, rate : int&) : array<float> {
    //! Decode an audio file (MP3, WAV, FLAC, Vorbis) from raw bytes to PCM float samples. Returns interleaved sample data; sets channels and rate.
    var decoder = new ma_decoder
    var config <- ma_decoder_config_init(ma_format.ma_format_f32, 0u, 0u)
    let result = ma_decoder_init_memory(unsafe(addr(data[0])), uint64(length(data)),
                                        unsafe(addr(config)), decoder)
    channels = int(decoder.outputChannels)
    rate = int(decoder.outputSampleRate)
    let nframes = ma_decoder_get_length_in_pcm_frames(decoder)
    var samples : array<float>
    samples |> resize(int(nframes) * channels)
    let rframes = ma_decoder_read_pcm_frames(
        decoder,
        unsafe(addr(samples[0])),
        nframes)
    samples |> resize(int(rframes) * channels)
    ma_decoder_uninit(decoder)
    return <- samples
}

def public get_audio_command_stream : void? => g_command_stream

[unsafe_operation]
def public set_audio_thread_command_stream(ch : void?) {
    var s = unsafe(reinterpret<Stream?>(ch))
    if (s == g_command_stream) return
    if (g_command_stream != null) {
        g_command_stream |> release
    }
    g_command_stream = s
    if (g_command_stream != null) {
        g_command_stream |> add_ref
    }
}

[unsafe_operation]
def public adopt_audio_thread_command_stream(ch : void?) {
    //! A reload's restore: the reference the old context's global held on the stream passes to
    //! this context's global, none is taken - the old context is gone without a release, so
    //! `set_audio_thread_command_stream` here would leave one reference per reload behind and
    //! the real finalize would refuse to delete the stream. Its caller is the restore of a fresh
    //! context, whose global holds nothing yet.
    g_command_stream = unsafe(reinterpret<Stream?>(ch))
}

def public get_sound_sid : void? => g_sound_sid

def public set_sound_sid(next_sid : void?) {
    var sid = unsafe(reinterpret<Atomic64?>(next_sid))
    if (sid == g_sound_sid) return
    g_sound_sid = sid
}
