options gen2
options no_aot

//! a client process that sends one large POST through the synchronous
//! HTTP client and reports that the call returned. Argument: port.

require dashv/dashv_boost
require strings
require daslib/fio
require daslib/strings_convert   // try_to_int

[export]
def main() {
    let args <- get_command_line_arguments()
    let parsed = try_to_int(empty(args) ? "" : args[length(args) - 1])
    if (!is_ok(parsed) || unwrap(parsed) <= 0) {
        print("the last argument is the port to post to\n")
        unsafe(fio::exit(2))
    }
    let body = repeat("0123456789abcdef", 4 * 1024 * 1024)
    var status = -1
    with_http_request() $(var req) {
        req.method = http_method.POST
        req.url := "http://127.0.0.1:{unwrap(parsed)}/upload"
        req.body := body
        req.timeout = 30
        req.connect_timeout = 5
        request(req) $(resp) {
            status = resp != null ? int(resp.status_code) : 0
        }
    }
    print("REQUEST_RETURNED {status}\n")
}
