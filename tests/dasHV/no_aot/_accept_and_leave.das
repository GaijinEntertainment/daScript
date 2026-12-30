options gen2
options no_aot

//! a server process that leaves the moment a connection arrives,
//! before the client's first byte: it polls with no sleep and exits
//! inside onConnect. Argument: the port.

require daslib/fio
require daslib/network
require daslib/strings_convert   // try_to_int

class private LeaveOnConnect : Server {
    def LeaveOnConnect() {
        super()
        make_server_adapter()
    }
    def override onConnect() {
        unsafe(fio::exit(0))
    }
    def override onDisconnect() {
        pass
    }
    def override onData(buf : uint8?; size : int) {
        pass
    }
    def override onError(msg : string; code : int) {
        pass
    }
    def override onLog(msg : string) {
        pass
    }
}

[export]
def main() {
    let args <- get_command_line_arguments()
    let parsed = try_to_int(empty(args) ? "" : args[length(args) - 1])
    if (!is_ok(parsed) || unwrap(parsed) <= 0) {
        print("the last argument is the port to listen on\n")
        unsafe(fio::exit(2))
    }
    let port = unwrap(parsed)
    var server = new LeaveOnConnect()
    if (!server->init(port)) {
        print("cannot listen on {port}\n")
        unsafe(fio::exit(2))
    }
    print("listening\n")
    let started = ref_time_ticks()
    while (get_time_usec(started) < 120000000) {
        server->tick()
    }
    unsafe(fio::exit(3))
}
