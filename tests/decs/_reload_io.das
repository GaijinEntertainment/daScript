options gen2
options no_aot

module _reload_io public

require daslib/decs

def write_state(var data : uint8?; var size : int?) {
    let state <- save_state()
    *size = length(state)
    unsafe {
        memcpy(data, addr(state[0]), length(state))
    }
}

def read_state(data : uint8?; size : int?) : array<string> {
    var state : array<uint8>
    state |> resize(*size)
    unsafe {
        memcpy(addr(state[0]), data, *size)
    }
    return <- load_state(state)
}
