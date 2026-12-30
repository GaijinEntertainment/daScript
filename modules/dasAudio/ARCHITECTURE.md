# dasAudio Architecture

**Who reads this: me.** Durable facts about why the audio system is shaped the way it is -
readable cold, no history, no PR numbers.

## Threaded WebAssembly output {#threaded-webassembly-output}

The AudioWorklet only consumes float PCM from a preallocated single-producer,
single-consumer ring and zero-fills an underrun. A regular pthread runs `mix_audio`,
including command-stream draining, decoder allocation and daslang context locking.
The worklet never waits for it.

The ring's depth is the output LATENCY and there is no way to spend it twice: the producer
renders ahead, so in steady state the ring is full, and what is buffered is exactly what a
newly triggered sound waits behind. Depth is therefore a budget, not a safety margin to be
raised when underruns appear - 20 ms of the DEVICE's own rate (`ma_device.sampleRate`, which a
browser may resolve away from the rate that was asked for; floored 512 frames, capped 4096).

Before the 512-4096 frame bounds, the requested depth rounds up to a whole
128-frame WebAudio render quantum. A batch of whole callbacks can consume a
partial-quantum remainder before the producer runs. This rounding is the sanctioned
depth-increase exception: it adds less than one 128-frame block (960 to1024 frames
at48kHz, or1.33ms), not another recovery margin. The 512-4096 frame bounds remain.
Rounding down would represent a smaller latency budget than the requested20ms.

The buffer covers producer turnaround: mixing plus scheduling after a drain notification.
`sound_playback_diagnostics` measures queued frames, callbacks, refill work, notification-to-
producer delay, callback gaps and timeout wakeups. Focus suspension can explain long gaps;
lifetime maxima alone do not identify an active underrun. Producer mix timing is monotonic.
Notification/callback timestamps use the realtime clock because AudioWorkletGlobalScope
provides `Date.now()` but not `performance.now()`; these have millisecond resolution and
backward clock corrections are clamped to zero.

A full ring parks the producer on `emscripten_futex_wait` against `g_playback_drain_seq`, and the
worklet bumps that counter and wakes it on every block it frees. The wake, not a timeout, is what
ends the wait, and this is the whole reason the depth can be small: a producer that SLEEPS is
bounded below by the host's timer quantum, which `Atomics.wait`'s timeout is quantized to - about
1 ms on macOS but the 15.6 ms one on Windows, measured in a Worker there at 16.0 ms median and
16.6 ms worst for a 1 ms request. A sleeping producer therefore needs a ring deeper than that
quantum or it empties before it can wake, every cycle, whatever the core count or load; that is
why a 512-frame ring (10.7 ms at 48 kHz) played clean on a Mac and corrupted on Windows. Waiting
on the drain instead removes the floor, so the depth answers to the mixer's own work and the
latency a game will accept. The wait keeps a timeout only as a backstop against a lost wake, and
`emscripten_futex_wake` is a notify - it never blocks, so the worklet may call it.

The ring is FILLED before the device starts - a device started against an empty one
underruns on its first callback every time, and priming costs no latency that the steady
state was not going to hold anyway. After starvation, the device leaves partial refills
untouched until the full margin is restored. It emits silence and continues notifying the
producer during this recovery. The ring never grows and the worklet never waits.
`sound_playback_underrun_frames` still counts all unavailable-PCM frames, including concealment ramps, including recovery;
`recovery_frames` is a subset, while `underruns` counts transitions into recovery. Native,
null-device and single-threaded backends expose zero buffered-output counters.

`get_playback_diagnostics` returns a serializable script value. `set_audio_memory_box`
is an optional companion to the stats box and publishes `ContextMemory` on the same
cadence; its separate SeqBox preserves the 64-byte wait-free payload limit. Strudel
publishes its own worker memory box, returning zero in main-thread mode to prevent
double accounting.

This separation is required for correctness: an Emscripten AudioWorklet is a Wasm
Worker, and the hybrid runtime can initialize it with no pthread pointer. C++ mutex
ownership then sees thread ID zero, so a mutex acquired by that worklet need not
exclude a main-thread producer. Draining `Stream` there can race with `Stream::push`.
Do not put the command queue, allocator, context locks or script execution back in
that callback even when a particular browser/toolchain appears to tolerate it.

Start the ring/producer before starting the device. On teardown, stop/join the
producer, stop the device, then free the ring and mixer context. Native, null-device
and single-threaded WASM backends retain the direct callback path.

## The audio callback must never wait on a game thread

`data_callback` (`src/dasAudio.cpp`) runs on miniaudio's realtime thread and has a buffer
deadline. Any primitive it touches must be wait-free on the writer side, because a game thread
that owns a lock and then gets descheduled turns into an audio dropout.

That splits the sharing primitives by role:

| role | primitive | why |
|---|---|---|
| status snapshots (per sound, system stats, playback time) | `SeqBox` | POD published every mix, read on demand; a reader can never make the mixer wait, and there is nothing to own |
| PCM buffer handoff (`append_box_to_pcm`) | `LockBox` | passes an `array<float>` by pointer and needs a *consumed* state, so the producer knows when the buffer is reusable - neither is something a snapshot box offers |
| thread-exit handshakes (`done_status`) | `JobStatus` | a genuine blocking wait is the point |

A snapshot must not be given a `LockBox`: every `LockBox` operation holds its mutex for the whole
duration of the das block it invokes, so a polling reader and the mixer contend directly.

## A teardown wait that expires leaks on purpose

Every wait in teardown is bounded (`PCM_GRAB_TIMEOUT_MS`, `WORKER_EXIT_TIMEOUT_MS` and their midi
twins). On expiry the handle is **leaked, not freed**: a queued grab may still reach the box and a
wedged worker still references its stream and status, so freeing after a timeout trades a hang for
a use-after-free. A leak is recoverable, the jobque leak dump names it, and the log line says which
wait gave up. Do not "fix" a timeout path by freeing there.

`SeqBox` is the exception and is released on both paths: its holders drop references in any order
and the last one deletes, so it needs no agreement with the audio thread.

## audio_live owns the audio system across a reload

Under `daslang-live` the host runs the program's `shutdown()` on every reload and `init()`
after it, while `audio/audio_live.das` carries the audio thread's command stream and channels
across the reload by adopting the old context's reference - the stream itself keeps mixing.
`audio_live_system()` creates the system on the first `init()` and adopts it on every later one;
`audio_live_finalize()` finalizes only at the real shutdown. A live program that calls
`audio_system_create`, `audio_system_finalize` or `set_audio_thread_command_stream` itself
breaks that in one of two ways: a finalize on reload frees the stream the restore is about to
push through, and a `set_` on reload takes a reference per reload that the real finalize can
never drop. `REVIEW.das` reports those calls in any program that requires `live/audio_live`;
a program whose reload design tears audio down drops the require instead.

A strudel stream channel never ends by itself, so `strudel_shutdown()` stops it - but only
through a command stream. A context fresh from a reload has none, and the old context has
already stopped the channel, so there shutdown forgets the channel's sid without a stop.

## The waits cascade {#strudel-worker-backpressure}

`strudel_init(setup, command)` spawns a stepped worker. Setup initializes tracks and
returns; each subsequent step handles commands and produces at most one PCM chunk.
The native worker loop collects only between completed steps, with persistent state
in the worker context's globals. Shutdown ends in the PCM wait; `done_status` is
notified only after cleanup returns. So an ungrabbed buffer wedges the worker, and a wedged worker wedges
`strudel_shutdown` on the main thread. This is why the worker-exit budget must exceed the PCM one.

PCM stream status includes exact queued frames, consumed frames, and cumulative
zero-fill frames/read requests. Initial empty reads count too; compare snapshots
around the event under investigation rather than treating any nonzero total as a
new fault. AudioSystemStats also reports mixer callback count and peak mix/gap
times for the current stats-box registration. Replacing a stats box starts a fresh
measurement session. Gaps include intentional device suspension during that registration.

strudel_get_diagnostics exposes consumer counts alongside generated frames and
refill timing. Threaded playback publishes a separate 64-byte SeqBox snapshot;
readers never inspect worker-owned arrays. Main-thread playback reads the ordinary
stream status. The counters observe buffering without changing queue policy.

The worker handles commands before checking PCM readiness or buffered frames.
At four chunks of buffered output it returns without rendering another chunk,
so a paused consumer bounds production while shutdown and track commands remain
responsive.

Global pause stops ordinary channel status publication. Pause-exempt PCM continues
to mix and publish its own status. Buffered frames are the larger of
reported queued frames and cumulative generated frames minus acknowledged consumed
frames, clamped at zero. This includes appended output awaiting acknowledgement,
so stale status cannot allow unbounded production.

## The biquad ticks carry `[never_fast_math]` {#biquad-never-fast-math}

`formant_biquad_tick` (`strudel/strudel_synth.das`) and `sf2_biquad_tick`
(`strudel/strudel_sf2_voice.das`) feed every output back into the saved state `z1` and `z2`
through `b1`, and at a low cutoff or a narrow band `|b1|` is close to 2, so an error in that
state roughly doubles every sample. Under `options fast_math` the optimizer may keep `z1` in two
registers that round apart: the formant filter reaches NaN inside 130 samples on an AVX-512
target, while an AVX2 target stays exact, so a clean run on one machine proves nothing. The
annotation keeps the tick's arithmetic exact on every LLVM tier, inlined or not
(`modules/dasLLVM/ARCHITECTURE_FAST_MATH.md`, repo root).

### Threaded playback migration

Setup callbacks no longer call the blocking `strudel_play` function. Remove that
call and pass its optional command handler as the second argument to `strudel_init`.
The setup frame has returned before playback or collection begins, so setup locals
cannot remain unrooted across a compiled collection boundary.

## WebAudio asynchronous startup

The non-blocking miniaudio initialization patch copies the completed playback and
capture descriptors into its heap-owned callback record. Channel selection and
callback descriptor writes use those copies, never initialization-stack pointers.
Clearing the pointers is insufficient because channel selection dereferences them.
The callback uses the long-lived device type rather than the caller's config.

The capture callback reads only the channels its input carries; a channel the input
lacks is silence. Nothing is connected to the worklet's input until `getUserMedia`
resolves, so the input then has no channels and its data pointer is the output area on
the worklet stack - memory nothing has written on the first block. A NaN read from
there stays in the capture resampler's filter state and makes every later sample NaN.

`tests/test_web_audio_startup.cjs` builds the fetched, patched miniaudio header and
checks delayed mono/stereo/four-channel playback plus fake-input capture and duplex.
Run with `MINIAUDIO_H` naming the fetched header, `EMCC` naming Emscripten's compiler,
and Playwright available to Node. `BROWSER_EXECUTABLE` optionally selects a browser.
The test uses a temporary directory and removes it afterward. It verifies patch
idempotence, requested node channels and actual audio callbacks. It fills every
miniaudio allocation with 0xFF and delays `getUserMedia`, and checks that no capture
callback receives a non-finite sample.

## Per-channel pause fades {#channel-pause-fades}

A pause fade clamps at its target and remains there until a new pause command.
The ramp scales only that channel's converted PCM before it is accumulated into
the shared mix. Scaling the shared output would also fade channels mixed earlier
in the callback. Source progress freezes after the current render block has been consumed; it
does not promise sample-accurate resumption within that block. Zero-duration fades
still take one sample to reach the target.

A stopped channel ends on its next mix pass whether or not it is paused, and it ignores later
volume and ignore-global-volume commands, so nothing can lift its fade-out. A 3D channel also
ignores their gain write: `update_hrtf` owns its level, and the command's undamped write would
ramp the callback in from full volume.

## A channel's native state is built at its heap address {#channel-native-state-in-place}

An initialized `ma_resampler` points into itself: its backend pointer and backend user data
are addresses inside the struct. A class constructor builds the object in a local and the
`new` expression copies it to the heap, so a resampler initialized inside the constructor
keeps pointing at the dead local - the callback then reads and frees through a stale stack
address. The `AudioChannel` constructor therefore only binds the source, and `new_channel`
runs `init_in_place` on the heap object, which never moves afterwards.

## Reverb taps sit inside their delay lines {#reverb-taps-inside-lines}

`I3DL2Reverb::DelayLine` reads and writes its buffer with no bounds check, so every tap lands
inside the line it reads.

`SetReverbProperties` and `SetParameter` pass every value they are given through `Clamp`, which
holds it in `[0, 1]` - the parameter's I3DL2 range - and turns NaN into 0, so no property a
script passes moves a tap outside its line.

`set_sample_rate` rejects a rate outside 1000 Hz to 1 MHz, NaN included. Under 100 Hz the 10 ms
lines hold no frame, and far above the range a line's frame count no longer fits 32 bits.

Both find NaN with `fisnan`, never with a comparison: a `-ffast-math` build assumes no value is
NaN, and the comparisons in `Clamp` then let NaN through.

`Get(offset)` wraps with one compare and takes an offset in `[0, length)`. `SetDelayTaps` keeps
the early taps there: it limits the reflections delay to 0.3 s and the reverb delay to 0.1 s,
the I3DL2 ranges the 407 ms and 400 ms early lines are sized for.

The two early allpass lines are 4 ms long for taps of 3.25 and 3.53 ms.

A late allpass tap is 67 or 75 ms x density x 0.93^p. At full Density it runs up to 0.9 ms past
the whole-millisecond length of its line, so `PositionChanged` pads each late line with one
more millisecond. A tap longer than its line wraps to a few frames, and the tail then decays
in about half the asked time.

## Sound buses {#sound-buses}

A sound bus groups sounds - music, effects - under one volume and one pause. It is a gain, not
a mix buffer: the ordinary and the exempt limiter each carry sounds of any bus. Bus 0 has no
gain or pause of its own, and an index outside the table means bus 0.

The gain of a sound is four numbers multiplied: its own volume, its bus's game volume, its
bus's player volume and the master volume. Each keeps its own value, so a game that ducks the
music and a player who moves a settings slider never overwrite each other. The sound, the bus
and the master each run their own fade; `update_gains` advances the fades once a callback,
after the commands, and gives each channel's miniaudio mixer one linear ramp to the product.
`update_hrtf` applies the same product to a 3D sound, over its distance.
A sound that ignores the global volume ignores its bus's volume too, never its bus's pause.

The player and master volumes ramp over 25 ms, and a new value that arrives during a fade
keeps the longer of the two times, so a dragged slider does not click. With no sound to click
the value lands at once: a volume set before the first sound holds from its first sample.

The `set_volume` fade of a channel that is not mixed waits for the resume; bus and master
fades go on, as other sounds may be playing through them. A channel that is not mixed - paused,
in the global pause, or at global pitch 0 - takes a bus or master change at once: a ramp left in
its mixer would wait too, and replay on resume. A 3D channel does the same in `update_hrtf`,
which runs in the global pause too.

A fade whose step over a callback is below the float precision of its value lands on the target
at once, or it would never arrive.

A channel is silent while its own pause or its bus's is set, and each is lifted alone. A
sound that starts on a paused bus starts paused, with no fade to hear. A pause that lands
before a resume has faded in pauses the channel at once: there is no fade for `mix` to end.

The `gain` in a channel's status is -1 until its first mix.

The bus of a new sound travels as its own `sound_bus` command, in one batch with the command
that creates it. The creation commands' archive layout then stays as it is, and the mixer
never renders the sound on bus 0 first.

## A volume ramp counts frames {#volume-ramp}

`ma_volume_mixer` holds the frames left in a ramp, `rampFrames`, 0 when none runs, and computes
the volume as the target minus the frames left times the step. A running sum of steps stalls
short of the target when the step is below half an ULP of the volume, and nothing corrects it
later. From the frames left, the volume moves however small the step is, and the last frame
lands exactly on the target. All channels of a frame get the same volume.

## Pause-exempt PCM {#pause-exempt-pcm}

`play_sound_from_pcm` can opt a new two-dimensional PCM sound out of global pause.
The flag travels atomically with its creation command; it cannot move an already
buffered sound between buses. Ordinary and exempt channels use separate limiter
look-ahead buffers. Pausing freezes the ordinary buffer and sources while the exempt
bus continues. This prevents ordinary buffered samples from leaking into exempt
output and prevents an exempt sound from replaying when ordinary audio resumes.
Both buses retain per-sound pause/stop/pitch and master-volume behavior. When an exempt sample contributes nonzero output, the sum is clamped to the
configured limiter threshold. Zero exempt samples preserve ordinary output exactly,
including the ordinary limiter's existing transient behavior. Device or browser-context
suspension still stops all output; this flag does not unlock an audio device.

Audio command archives carry numeric variant tags. New command arms are appended
so existing commands retain their meaning in an audio context preserved across a
script reload. New commands still require a restarted audio system after an SDK
audio module upgrade; the live stream does not negotiate new decoder capabilities.
