# Idempotent patch for the fetched miniaudio.h: make its emscripten WebAudio
# (ScriptProcessorNode) backend memory64-aware.
#
# Under -sMEMORY64=1, wasm exports take i64 (BigInt) pointers; under wasm32 they
# take i32 (Number). miniaudio's onaudioprocess / unlock JS calls the
# _ma_device_process_pcm_frames_*__webaudio and _ma_device__on_notification_unlocked
# wasm exports passing the device / intermediary-buffer pointers as plain JS
# Numbers, which throws "Cannot convert <n> to a BigInt" every audio buffer on a
# wasm64 build (fatal under load). We install a window.miniaudio.toPtr() helper
# (BigInt-wrap iff sizeof(void*)==8, a compile-time constant passed as an EM_ASM
# arg) and route those pointer args through it. Identity on wasm32.
#
# Invoked at configure time: cmake -DMINIAUDIO_H=<path> -P miniaudio_memory64.cmake
# Each string(REPLACE) only fires when the original text is present, so re-running
# (or running against an already-patched copy) is a no-op.

if(NOT EXISTS "${MINIAUDIO_H}")
    message(FATAL_ERROR "miniaudio_memory64.cmake: file not found: ${MINIAUDIO_H}")
endif()

file(READ "${MINIAUDIO_H}" _ma)

# Key the guard on the latest patch, so older configured trees still receive it.
string(FIND "${_ma}" "pInputs[0].numberOfChannels" _already)
if(_already GREATER -1)
    return()
endif()

string(FIND "${_ma}" "daslang capture-rate patch" _capture_patch)
if(_capture_patch LESS 0)

# 1) Install the toPtr helper right after the device-state setup ($5 = sizeof(void*)==8).
string(REPLACE
[==[            window.miniaudio.device_state.started = $4;]==]
[==[            window.miniaudio.device_state.started = $4;

            /* memory64: wasm exports take i64 (BigInt) pointers, wasm32 takes i32
               (Number). $5 = (sizeof(void*)==8). Wrap any pointer passed to a _ma_*
               wasm export with toPtr() so the same JS works on both ABIs. */
            window.miniaudio.toPtr = $5 ? (function(p){ return BigInt(p); }) : (function(p){ return p; });]==]
    _ma "${_ma}")

# 2) Pass sizeof(void*)==8 as the extra EM_ASM arg ($5) of the context-init block.
string(REPLACE
[==[    }, ma_device_type_playback, ma_device_type_capture, ma_device_type_duplex, ma_device_state_stopped, ma_device_state_started);]==]
[==[    }, ma_device_type_playback, ma_device_type_capture, ma_device_type_duplex, ma_device_state_stopped, ma_device_state_started, (int)(sizeof(void*) == 8));]==]
    _ma "${_ma}")

# 3) on_notification_unlocked (unlock handler).
string(REPLACE
[==[                            _ma_device__on_notification_unlocked(device.pDevice);]==]
[==[                            _ma_device__on_notification_unlocked(miniaudio.toPtr(device.pDevice));]==]
    _ma "${_ma}")

# 4) capture callback.
string(REPLACE
[==[                    _ma_device_process_pcm_frames_capture__webaudio(pDevice, bufferSize, pIntermediaryBuffer);]==]
[==[                    _ma_device_process_pcm_frames_capture__webaudio(window.miniaudio.toPtr(pDevice), bufferSize, window.miniaudio.toPtr(pIntermediaryBuffer));]==]
    _ma "${_ma}")

# 5) playback callback.
string(REPLACE
[==[                    _ma_device_process_pcm_frames_playback__webaudio(pDevice, bufferSize, pIntermediaryBuffer);]==]
[==[                    _ma_device_process_pcm_frames_playback__webaudio(window.miniaudio.toPtr(pDevice), bufferSize, window.miniaudio.toPtr(pIntermediaryBuffer));]==]
    _ma "${_ma}")

# 6) AudioWorklet non-blocking init. miniaudio's worklet ma_device_init busy-waits
# `while (initResult==MA_BUSY) emscripten_sleep(1);` for the async worklet to spin
# up — the ONE thing that forces -sASYNCIFY, which is incompatible with our
# -fwasm-exceptions build (binaryen's asyncify pass crashes on the memory64+EH
# module). Replace the wait + BUSY error-check with a descriptor pre-fill from the
# requested config so ma_device_init returns immediately; the worklet connects
# asynchronously (the device callback isn't invoked until it does) and the
# processor-created callback re-fills these descriptors with identical values.
# Only compiled when MA_USE_AUDIO_WORKLETS (the threaded web build); inert
# otherwise. Verified end-to-end: a 440Hz worklet tone plays in Chrome on
# memory64+pthread+wasm-EH with no asyncify.
#
# The descriptors' sample rate is the context's own (the capture-rate patch): the
# generic ma_device_init reads the native rate back from the descriptor and sets up
# resampling between it and the requested one, and a capture context is created at
# the browser's rate (48 kHz in Chrome), not the requested one - left at the
# requested value, a 24 kHz capture arrives as 48 kHz frames counted as 24 kHz,
# an octave down and twice as long. A playback context is created at the
# requested rate, so its descriptor reads back the same value as before.
string(REPLACE
[==[        while (pDevice->webaudio.initResult == MA_BUSY) { emscripten_sleep(1); }    /* We must wait for initialization to complete. We're just spinning here. The emscripten_sleep() call is why we need to build with `-sASYNCIFY`. */

        /* Initialization is now complete. Descriptors were updated when the worklet was initialized. */
        if (pDevice->webaudio.initResult != MA_SUCCESS) {
            ma_free(pStackBuffer, &pDevice->pContext->allocationCallbacks);
            emscripten_destroy_audio_context(pDevice->webaudio.audioContext);
            return pDevice->webaudio.initResult;
        }]==]
[==[        /* daslang non-blocking patch (see miniaudio_memory64.cmake): drop the
           emscripten_sleep busy-wait that forces -sASYNCIFY. Pre-fill descriptors
           from config; the worklet connects asynchronously. The rate is the
           context's own (daslang capture-rate patch): a capture context is created
           at the browser's rate, and the device layer resamples to the requested one. */
        {
            ma_uint32 awRate = (ma_uint32)EM_ASM_INT({ return emscriptenGetAudioObject($0).sampleRate; }, pDevice->webaudio.audioContext);
            ma_uint32 awCh = (pDescriptorPlayback != NULL && pDescriptorPlayback->channels > 0) ? pDescriptorPlayback->channels : MA_DEFAULT_CHANNELS;
            if (pDescriptorPlayback != NULL) {
                pDescriptorPlayback->format             = ma_format_f32;
                pDescriptorPlayback->channels           = awCh;
                if (awRate != 0) { pDescriptorPlayback->sampleRate = awRate; }
                ma_channel_map_init_standard(ma_standard_channel_map_webaudio, pDescriptorPlayback->channelMap, ma_countof(pDescriptorPlayback->channelMap), pDescriptorPlayback->channels);
                pDescriptorPlayback->periodSizeInFrames = 128;
                pDescriptorPlayback->periodCount        = 1;
            }
            if (pDescriptorCapture != NULL) {
                ma_uint32 awCapCh = (pDescriptorCapture->channels > 0) ? pDescriptorCapture->channels : MA_DEFAULT_CHANNELS;
                pDescriptorCapture->format              = ma_format_f32;
                pDescriptorCapture->channels            = awCapCh;
                if (awRate != 0) { pDescriptorCapture->sampleRate = awRate; }
                ma_channel_map_init_standard(ma_standard_channel_map_webaudio, pDescriptorCapture->channelMap, ma_countof(pDescriptorCapture->channelMap), pDescriptorCapture->channels);
                pDescriptorCapture->periodSizeInFrames  = 128;
                pDescriptorCapture->periodCount         = 1;
            }
            /* The descriptors are LOCALS of the generic ma_device_init and die when
               it returns (right after this non-blocking init). The generic init has
               already read back our pre-filled values above, so NULL the worklet
               callback's copies (it null-guards them) to stop it writing through the
               now-dangling pointers when it fires asynchronously. */
            pInitParameters->pDescriptorPlayback = NULL;
            pInitParameters->pDescriptorCapture  = NULL;
        }]==]
    _ma "${_ma}")

# 6b) The capture-rate patch on a tree the previous version of this script already
# patched (its block 6 text is present, without the rate): the same result as block 6.
# On a fresh tree block 6 has already written the rate lines, so none of these match.
string(REPLACE
[==[           from config; the worklet connects asynchronously. */
        {
            ma_uint32 awCh = (pDescriptorPlayback != NULL && pDescriptorPlayback->channels > 0) ? pDescriptorPlayback->channels : MA_DEFAULT_CHANNELS;]==]
[==[           from config; the worklet connects asynchronously. The rate is the
           context's own (daslang capture-rate patch): a capture context is created
           at the browser's rate, and the device layer resamples to the requested one. */
        {
            ma_uint32 awRate = (ma_uint32)EM_ASM_INT({ return emscriptenGetAudioObject($0).sampleRate; }, pDevice->webaudio.audioContext);
            ma_uint32 awCh = (pDescriptorPlayback != NULL && pDescriptorPlayback->channels > 0) ? pDescriptorPlayback->channels : MA_DEFAULT_CHANNELS;]==]
    _ma "${_ma}")
string(REPLACE
[==[                pDescriptorPlayback->channels           = awCh;
                ma_channel_map_init_standard(]==]
[==[                pDescriptorPlayback->channels           = awCh;
                if (awRate != 0) { pDescriptorPlayback->sampleRate = awRate; }
                ma_channel_map_init_standard(]==]
    _ma "${_ma}")
string(REPLACE
[==[                pDescriptorCapture->channels            = awCapCh;
                ma_channel_map_init_standard(]==]
[==[                pDescriptorCapture->channels            = awCapCh;
                if (awRate != 0) { pDescriptorCapture->sampleRate = awRate; }
                ma_channel_map_init_standard(]==]
    _ma "${_ma}")

endif() # capture-rate patch and its prerequisites

# 7) AudioWorklet dangling-config fix. The processor-created callback runs long
# after ma_device_init returns (non-blocking, block 6), so pConfig — a local of
# the generic ma_device_init — is dead. Read the device type from the long-lived
# pDevice instead, or the `if (deviceType == playback) connect(destination)` is
# skipped (garbage type) and the worklet node is created but never connected ->
# silent. string(REPLACE) hits all four reads in the callback.
string(REPLACE
[==[pParameters->pConfig->deviceType]==]
[==[pParameters->pDevice->type]==]
    _ma "${_ma}")

# 8) Async descriptor ownership. Non-blocking initialization returns before the
# processor callback runs. That callback reads channels as well as updating the
# descriptors, so nulling the expired pointers is not sufficient. Keep snapshots
# in the already heap-owned initialization record instead.
string(REPLACE
[==[    ma_device_descriptor* pDescriptorCapture;
} ma_audio_worklet_thread_initialized_data;]==]
[==[    ma_device_descriptor* pDescriptorCapture;
    ma_device_descriptor ownedPlayback;
    ma_device_descriptor ownedCapture;
} ma_audio_worklet_thread_initialized_data;]==]
    _ma "${_ma}")
string(REPLACE
[==[            /* The descriptors are LOCALS of the generic ma_device_init and die when
               it returns (right after this non-blocking init). The generic init has
               already read back our pre-filled values above, so NULL the worklet
               callback's copies (it null-guards them) to stop it writing through the
               now-dangling pointers when it fires asynchronously. */
            pInitParameters->pDescriptorPlayback = NULL;
            pInitParameters->pDescriptorCapture  = NULL;]==]
[==[            /* daslang async descriptor ownership: keep the pre-filled values
               alive for channel selection and descriptor updates in the callback. */
            if (pDescriptorPlayback != NULL) {
                pInitParameters->ownedPlayback = *pDescriptorPlayback;
                pInitParameters->pDescriptorPlayback = &pInitParameters->ownedPlayback;
            }
            if (pDescriptorCapture != NULL) {
                pInitParameters->ownedCapture = *pDescriptorCapture;
                pInitParameters->pDescriptorCapture = &pInitParameters->ownedCapture;
            }]==]
    _ma "${_ma}")
string(FIND "${_ma}" "pInitParameters->pDescriptorPlayback = &pInitParameters->ownedPlayback" _owned)
if(_owned LESS 0)
    message(FATAL_ERROR "miniaudio async descriptor patch anchor not found")
endif()

# 9) Capture input channels. The worklet callback interleaves internalChannels
# channels out of pInputs[0].data whatever the input holds. An input nothing is
# connected to - every block before getUserMedia resolves - has no channels, and
# its data pointer is then the output area on the worklet stack: never-written
# memory on the first block. One NaN from it stays in the device resampler's
# filter state, so every later captured sample is NaN. A channel the input does
# not carry reads as silence.
string(REPLACE
[==[                pDevice->webaudio.pIntermediaryBuffer[iFrame*pDevice->capture.internalChannels + iChannel] = pInputs[0].data[frameCount*iChannel + iFrame];]==]
[==[                pDevice->webaudio.pIntermediaryBuffer[iFrame*pDevice->capture.internalChannels + iChannel] = (iChannel < (ma_uint32)pInputs[0].numberOfChannels) ? pInputs[0].data[frameCount*iChannel + iFrame] : 0.0f;]==]
    _ma "${_ma}")
string(FIND "${_ma}" "pInputs[0].numberOfChannels" _channels)
if(_channels LESS 0)
    message(FATAL_ERROR "miniaudio capture input channels patch anchor not found")
endif()

file(WRITE "${MINIAUDIO_H}" "${_ma}")

string(FIND "${_ma}" "window.miniaudio.toPtr" _has)
if(_has GREATER -1)
    message(STATUS "miniaudio_memory64.cmake: memory64 WebAudio pointer patch present in ${MINIAUDIO_H}")
else()
    message(WARNING "miniaudio_memory64.cmake: patch anchors not found — miniaudio version may have changed (expected 0.11.25)")
endif()
