// Tutorial HV-08: HTTPS / WSS server with TLS
//
// This tutorial covers:
//   - Starting a TLS server with init_wss(port, httpsPort)
//   - Serving the same routes over HTTP and HTTPS
//   - Why the client refuses the certificate that ships with dasHV
//   - Making a certificate of your own, and a request that trusts it
//
// Prerequisites: Tutorial HV-03 (HTTP server basics)
//
// init_wss starts the server on BOTH a plain HTTP port and a TLS port. The
// certificate/key default to modules/dasHV/cert (server.crt / server.key),
// which ship with dasHV. Pass init_wss a directory to use your own.
//
// Run: daslang.exe tutorials/dasHV/08_https_wss.das
//
// To see an HTTPS request succeed, make a certificate for this
// machine (the openssl command is one line):
//   mkdir my_cert
//   openssl req -x509 -newkey rsa:2048 -nodes -days 365
//     -subj "/CN=localhost"
//     -addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
//     -keyout my_cert/server.key -out my_cert/server.crt
// and name its directory:
//   daslang.exe tutorials/dasHV/08_https_wss.das -- my_cert

options gen2
options persistent_heap
options gc

require dashv/dashv_boost public
require daslib/jobque_boost
require live/live_gc
require live_host
require daslib/json_boost
require daslib/fio
require daslib/clargs

let SERVER_PORT = 18091         // plain HTTP
let SERVER_HTTPS_PORT = 18443   // TLS

// ──────────────────────────────────────────────────────────────────────────
// A minimal TLS server — same route API as a plain HvWebServer
// ──────────────────────────────────────────────────────────────────────────

class TutorialTlsServer : HvWebServer {
    def override onInit {
        GET("/secure") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            return resp |> TEXT_PLAIN("secure hello over TLS")
        }
        GET("/api/info") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            let payload = (name = "tutorial", routes = 2)
            return resp |> JSON(write_json(JV(payload)))
        }
    }
}

// The certificate directory from the command line, "" for the default
def certificate_dir() : string {
    let args <- get_user_args()
    return empty(args) ? "" : args[0]
}

// ──────────────────────────────────────────────────────────────────────────
// Server lifecycle helper — identical to HV-03's, but init_wss for TLS
// ──────────────────────────────────────────────────────────────────────────

def with_wss_server(port, https_port : int; blk : block<(http_url, https_url : string) : void>) {
    with_job_status(1) $(started) {
        with_job_status(1) $(finished) {
            with_atomic32() $(stop_flag) {
                new_thread() @() {
                    var server = new TutorialTlsServer()
                    server->init_wss(port, https_port, certificate_dir())
                    server->start()
                    started |> notify_and_release
                    while (stop_flag |> get == 0) {
                        server->tick()
                        maybe_collect_gc()  // the thread owns this context's heap; collect between ticks
                        sleep(10u)
                    }
                    server->stop()
                    server->cleanup()
                    unsafe {
                        delete server
                    }
                    finished |> notify_and_release
                }
                started |> join
                invoke(blk, "http://127.0.0.1:{port}", "https://127.0.0.1:{https_port}")
                stop_flag |> set(1)
                finished |> join
            }
        }
    }
}

// ───────────────────────────────────────────────────────────────────
// Section 1: the same routes on the plain HTTP port
// ───────────────────────────────────────────────────────────────────

def section_plain_http(http_url : string) {
    print("=== Section 1: the plain HTTP port ===\n")
    GET("{http_url}/api/info") $(resp) {
        assert(resp != null && resp.status_code == http_status.OK)
        print("GET {http_url}/api/info -> {resp.status_code}: {resp.body}\n")
    }
}

// ───────────────────────────────────────────────────────────────────
// Section 2: HTTPS with the certificate that ships with dasHV
// ───────────────────────────────────────────────────────────────────
//
// The client checks who signed the certificate and which host it
// names. The bundled one is self-signed and names no host, so the
// handshake fails and the response is null. Always check for null
// before reading a response.

def section_refused(https_url : string) {
    print("\n=== Section 2: HTTPS, a certificate nobody trusts ===\n")
    GET("{https_url}/secure") $(resp) {
        assert(resp == null, "the client must refuse an untrusted certificate")
        print("GET {https_url}/secure -> no response, the certificate is not trusted\n")
    }
    print("To see it succeed, make your own certificate: the steps are at the top of this file.\n")
}

// ───────────────────────────────────────────────────────────────────
// Section 3: HTTPS with a certificate of your own
// ───────────────────────────────────────────────────────────────────
//
// request_checked takes the file of certificates to trust for this
// one call. It returns 0 when the server proved its name and the
// response arrived.

def section_trusted(https_url : string) {
    print("\n=== Section 3: HTTPS, a certificate we trust ===\n")
    with_http_request() $(var request) {
        request.url := "{https_url}/secure"
        request.timeout = 5
        let ca_file = path_join(certificate_dir(), "server.crt")
        let error = request_checked(request, ca_file, 4096) $(resp) {
            print("GET {https_url}/secure -> {resp.status_code}: {resp.body}\n")
        }
        assert(error == 0, "the request failed: is the certificate made for 127.0.0.1?")
    }
}

[export]
def main() {
    print("HV-08: HTTPS / WSS server with TLS\n\n")
    if (!has_tls()) {
        print("This dasHV was built without TLS (DAS_HV_OPENSSL_DISABLED).\n")
        return
    }
    with_wss_server(SERVER_PORT, SERVER_HTTPS_PORT) $(http_url, https_url) {
        section_plain_http(http_url)
        if (empty(certificate_dir())) {
            section_refused(https_url)
        } else {
            section_trusted(https_url)
        }
    }
    print("\nDone.\n")
}
