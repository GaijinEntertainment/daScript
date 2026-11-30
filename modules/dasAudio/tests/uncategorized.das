options gen2
require dastest/testing_boost public
require audio
require math

def private impulse_rt60(preset : I3DL2Preset; rate : int) : float {
    let props = get_preset(preset)
    let n = int(float(rate) * props.flDecayTime * 2.0)
    var input : array<float>
    input |> resize(n)
    input[0] = 1.0
    var output : array<float>
    output |> resize(n)
    var reverb = new I3DL2Reverb
    reverb |> set_sample_rate(float(rate))
    reverb |> set_properties(props)
    unsafe {
        reverb |> process_mono(addr(input[0]), addr(output[0]), n)
        delete reverb
    }
    var tail : array<double>
    tail |> resize(n + 1)
    for (i in range(n)) {
        let k = n - 1 - i
        tail[k] = tail[k + 1] + double(output[k] * output[k])
    }
    var t5 = -1
    var t25 = -1
    for (i in range(n)) {
        let db = 10.0lf * log10(tail[i] / tail[0])
        if (t5 < 0 && db <= -5.0lf) {
            t5 = i
        }
        if (t25 < 0 && db <= -25.0lf) {
            t25 = i
            break
        }
    }
    return 3.0 * float(t25 - t5) / float(rate)
}

[test(description = "An impulse through a full-density I3DL2 preset decays at about the asked decay time: no late allpass tap is longer than its delay line, so none wraps and shortens the tail to half.", timeout = 120)]
def test_reverb_preset_decays_at_asked_time(t : T?) {
    let presets = fixed_array(I3DL2Preset.Generic, I3DL2Preset.Room, I3DL2Preset.StoneRoom,
                              I3DL2Preset.ConcertHall, I3DL2Preset.Hallway, I3DL2Preset.Alley)
    for (rate in fixed_array(44100, 48000)) {
        for (preset in presets) {
            let asked = get_preset(preset).flDecayTime
            let ratio = impulse_rt60(preset, rate) / asked
            t |> success(ratio > 0.75 && ratio < 1.1,
                         "{preset} at {rate} Hz decays in {ratio} of {asked} s")
        }
    }
}
