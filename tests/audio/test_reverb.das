options gen2
options indenting = 4

require dastest/testing_boost
require audio
require math

let REVERB_RATE = 48000

def private reverb_response(props : I3DL2ReverbProperties; amplitude : float;
                            frames : int) : array<float> {
    var inp, outp : array<float>
    inp |> resize(frames * 2)
    outp |> resize(frames * 2)
    inp[0] = amplitude
    inp[1] = amplitude
    var rev = new I3DL2Reverb
    rev |> set_sample_rate(float(REVERB_RATE))
    rev |> set_properties(props)
    unsafe {
        rev |> process_stereo(addr(inp[0]), addr(outp[0]), frames)
        delete rev
    }
    return <- outp
}

def private peak_of(resp : array<float>) : float {
    var peak = 0.0
    for (s in resp) {
        peak = max(peak, abs(s))
    }
    return peak
}

struct private ReverbLimitRow {
    field : string
    outside : float
    limit : float
}

def private with_field(base : I3DL2ReverbProperties; field : string;
                       value : float) : I3DL2ReverbProperties {
    var props = base
    if (field == "lRoom") {
        props.lRoom = int(value)
    } elif (field == "lRoomHF") {
        props.lRoomHF = int(value)
    } elif (field == "flDecayTime") {
        props.flDecayTime = value
    } elif (field == "flDecayHFRatio") {
        props.flDecayHFRatio = value
    } elif (field == "lReflections") {
        props.lReflections = int(value)
    } elif (field == "flReflectionsDelay") {
        props.flReflectionsDelay = value
    } elif (field == "lReverb") {
        props.lReverb = int(value)
    } elif (field == "flReverbDelay") {
        props.flReverbDelay = value
    } elif (field == "flDiffusion") {
        props.flDiffusion = value
    } elif (field == "flDensity") {
        props.flDensity = value
    } else {
        panic("no reverb property is named {field}")
    }
    return props
}

[test(description = "A reverb property out of range sounds like its nearest limit, NaN like 0")]
def test_reverb_properties_take_their_limits(t : T?) {
    let nan = sqrt(-1.0)
    t |> success(is_nan(nan))
    let rows = [
        ReverbLimitRow(field = "lRoom", outside = 5000.0, limit = 0.0),
        ReverbLimitRow(field = "lRoom", outside = -90000.0, limit = -10000.0),
        ReverbLimitRow(field = "lRoomHF", outside = 5000.0, limit = 0.0),
        ReverbLimitRow(field = "lRoomHF", outside = -90000.0, limit = -10000.0),
        ReverbLimitRow(field = "flDecayTime", outside = 100.0, limit = 20.0),
        ReverbLimitRow(field = "flDecayTime", outside = -5.0, limit = 0.1),
        ReverbLimitRow(field = "flDecayTime", outside = nan, limit = 0.1),
        ReverbLimitRow(field = "flDecayHFRatio", outside = 9.0, limit = 2.0),
        ReverbLimitRow(field = "flDecayHFRatio", outside = -1.0, limit = 0.1),
        ReverbLimitRow(field = "flDecayHFRatio", outside = nan, limit = 0.1),
        ReverbLimitRow(field = "lReflections", outside = 9000.0, limit = 1000.0),
        ReverbLimitRow(field = "lReflections", outside = -90000.0, limit = -10000.0),
        ReverbLimitRow(field = "flReflectionsDelay", outside = 1.0, limit = 0.3),
        ReverbLimitRow(field = "flReflectionsDelay", outside = -1.0, limit = 0.0),
        ReverbLimitRow(field = "flReflectionsDelay", outside = nan, limit = 0.0),
        ReverbLimitRow(field = "lReverb", outside = 9000.0, limit = 2000.0),
        ReverbLimitRow(field = "lReverb", outside = -90000.0, limit = -10000.0),
        ReverbLimitRow(field = "flReverbDelay", outside = 0.5, limit = 0.1),
        ReverbLimitRow(field = "flReverbDelay", outside = -1.0, limit = 0.0),
        ReverbLimitRow(field = "flReverbDelay", outside = nan, limit = 0.0),
        ReverbLimitRow(field = "flDiffusion", outside = 500.0, limit = 100.0),
        ReverbLimitRow(field = "flDiffusion", outside = -50.0, limit = 0.0),
        ReverbLimitRow(field = "flDiffusion", outside = nan, limit = 0.0),
        ReverbLimitRow(field = "flDensity", outside = -5.0, limit = 0.0),
        ReverbLimitRow(field = "flDensity", outside = nan, limit = 0.0)
    ]
    var base = get_preset(I3DL2Preset.Generic)
    base.lRoom = -5000
    base.lReflections = -5000
    base.lReverb = -5000
    let frames = REVERB_RATE / 2
    for (row in rows) {
        var inscope want = reverb_response(with_field(base, row.field, row.limit), 1.0, frames)
        var inscope got = reverb_response(with_field(base, row.field, row.outside), 1.0, frames)
        let near = peak_of(want) * 1e-4
        var apart = 0
        for (g, w in got, want) {
            if (is_nan(g) || abs(g - w) > near) {
                apart ++
            }
        }
        t |> equal(apart, 0, "{row.field} = {row.outside} against {row.limit}: samples apart")
    }
}

[test(description = "set_sample_rate rejects a rate the reverb's delay lines cannot be sized for")]
def test_reverb_rejects_bad_sample_rate(t : T?) {
    var rev = new I3DL2Reverb
    for (rate in [0.0, -48000.0, 50.0, sqrt(-1.0), 1.0e9]) {
        var rejected = false
        try {
            rev |> set_sample_rate(rate)
        } recover {
            rejected = true
        }
        t |> success(rejected, "a rate of {rate} Hz was accepted")
    }
    unsafe {
        delete rev
    }
}

//! Seconds to decay 60 dB, read off the -5 to -35 dB span.
def private decay_time(resp : array<float>) : float {
    let frames = length(resp) / 2
    var tail : array<double>
    tail |> resize(frames)
    var acc = 0.0lf
    for (k in range(frames)) {
        let i = frames - 1 - k
        let l = double(resp[i * 2])
        let r = double(resp[i * 2 + 1])
        acc += l * l + r * r
        tail[i] = acc
    }
    var at5 = -1
    var at35 = -1
    for (i in range(frames)) {
        let db = 10.0lf * log10(max(tail[i], 1e-300lf) / tail[0])
        if (at5 < 0 && db <= -5.0lf) {
            at5 = i
        }
        if (db <= -35.0lf) {
            at35 = i
            break
        }
    }
    return -1.0 if (at5 < 0 || at35 <= at5)
    return float(at35 - at5) * 2.0 / float(REVERB_RATE)
}

[test(description = "A full-Density preset decays in the time it asks for, not in half of it")]
def test_reverb_decay_time(t : T?) {
    for (preset in [I3DL2Preset.Generic, I3DL2Preset.Room]) {
        let props = get_preset(preset)
        let asked = props.flDecayTime
        let got = decay_time(reverb_response(props, 1.0, REVERB_RATE * 3))
        let inTime = got > asked * 0.8 && got < asked * 1.1
        t |> success(inTime, "{preset}: decays in {got} s, asked {asked} s")
    }
}

[test(description = "An impulse first returns after the reflections delay, scaled with the input")]
def test_reverb_first_reflection(t : T?) {
    var props = get_preset(I3DL2Preset.Generic)
    props.flReflectionsDelay = 0.02
    let frames = REVERB_RATE / 10
    var inscope full = reverb_response(props, 1.0, frames)
    var inscope half = reverb_response(props, 0.5, frames)
    var first = -1
    for (i in range(frames)) {
        if (full[i * 2] != 0.0 || full[i * 2 + 1] != 0.0) {
            first = i
            break
        }
    }
    let due = int(props.flReflectionsDelay * float(REVERB_RATE))
    t |> success(abs(first - due) <= 1, "first sound at frame {first}, due at {due}")
    let near = peak_of(full) * 1e-5
    var apart = 0
    for (f, h in full, half) {
        if (is_nan(f) || abs(h * 2.0 - f) > near) {
            apart ++
        }
    }
    t |> equal(apart, 0, "samples where half the input did not give half the output")
}
