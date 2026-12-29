options gen2
module _json_generic_helper shared public

require daslib/json_boost

def number_or(value : auto(T); text : string) : int {
    var err : string
    let js = read_json(text, err)
    return js is _longint ? int(js as _longint) : int(value)
}
