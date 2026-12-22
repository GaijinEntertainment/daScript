# dasHV architecture

This document follows the repository's `ARCHITECTURE_COMMON.md` contract.

## WebSocket admission capacity {#websocket-admission-capacity}

Pending admission tickets and registered WebSocket channels share the channel
admission limit. A closed channel remains registered until its queued close
callback runs, so it continues to occupy admission capacity during that interval.
Close callbacks use reserved cleanup capacity instead of ordinary event admission;
the bounded channel registry limits the number of pending close callbacks.

## Open-request snapshot ownership

The native `onopen` event copies its `HttpRequest` before enqueueing it to the
script owner. A queued shared pointer owns that copy through callback dispatch;
teardown drops it with the event. This prevents the callback from observing a
released or reused parser request. All incoming request snapshots use the shared
copy helper, which clears the transport callback and cached non-owning content
pointer so body access resolves against the copied body. Admission/channel handles retain their existing
generation checks and cleanup paths. The queued request's full measured size is
charged to the same event budget used by ordinary HTTP requests.

`onWsOpenRequest` is optional. Its presence selects request-aware dispatch; absence
selects the original URL-only callback. The generated class adapter is regenerated
from `dashv_boost.das`, with the new method appended after existing methods.

## Bounded file-transfer lifecycle {#bounded-file-transfer-lifecycle}

`BoundedFilePump` consumes at most one 64 KiB chunk per step after the previous
socket write drains. `WriterFileStream` owns event-loop scheduling and file/socket
lifetime. Writer callbacks keep the transfer alive; weak writer and server
references prevent ownership cycles.

Empty files use `WriteResponse` rather than `EndHeaders` because libhv strips
`Content-Length: 0` in `EndHeaders`; the full response preserves the keepalive body
boundary. Pump steps are queued on the event loop because socket `onwrite` can be
synchronous; queuing avoids recursive pumping.

Finish restores callbacks and releases the current admission token before `End`.
`End` can synchronously start the next request, which needs its own registration.

## A writer's address belongs to the script until it lets go {#writer-address-ownership}

A `STREAM` handler gets its response writer as a raw pointer, and a script keeps that pointer past
the handler and names the writer by it. The client can leave at any moment on the loop thread. If
the writer were freed there, the next connection's writer could be allocated at the same address,
and the script's late release of the old one would end the new one, or the old reply would go out
on the new connection. So a close moves the writer from `active_writers` to `closed_writers`, which
keeps the object and its address: it reads as not connected, writes to it are dropped, and it holds
no admission capacity. The script's terminal op or `release_writer` frees it; `SERVE_FILE_STREAM` on it frees it and
answers 0, as it does when the client leaves right after the call. `closed_writer_count` is how many stand.

## Module shutdown stops libhv threads

The handle registries own every server and client adapter, and a registry is a
static, destroyed after `main` returns. libhv destroys its default logger from an
`atexit` handler too, and a loop thread still running then may log into the
destroyed logger or reach a destroyed registry.
`Module_HV`'s destructor runs inside `Module::Shutdown`, before `main` returns, so it
stops every live server and client there: `stop()` joins the loop threads, and the
adapters' own destructors find them stopped. The live adapters are collected first
and stopped outside the registry lock, because loop-thread callbacks look handles up
through that lock.

## Name resolution {#name-resolution}

Every hostname dasHV looks up resolves through the operating system resolver. libhv resolves
a client's hostname on its event loop with a resolver of its own, which asks only the first
nameservers the adapters list and knows no search domain or mDNS name.
`patch_libhv_dns.cmake` answers a query that names no nameserver of its own with `getaddrinfo`
instead, and neither libhv's clients nor dasHV name one. Because that lookup
runs on the loop, libhv's `open` returns before the name is known. `das_wsc_open` resolves the
host on the caller's thread first, so opening a WebSocket client on a name that does not
resolve fails at once with the resolver's error, and nothing is connected.

## WebSocket sends run on the channel's loop {#websocket-send-on-loop}

A das program calls `send` on a server channel or a client from its own thread, while
the channel's libhv loop runs on a loop thread, and libhv's `hio_write` reads the io's
state outside the lock that guards its write queue. `send_on_channel_loop` posts the send
to the io's loop as a custom event and waits for the result, so the write and its
backpressure verdict - a refusal past the connection's write-buffer budget - happen on the
loop thread and come back to the caller synchronously, as a direct call's did. A call
already on the loop thread runs the send inline. A loop that is not running answers -1
without posting, and a posted send the loop has not served within
`WS_SEND_ON_LOOP_DEADLINE_MS` is cancelled under the record's lock and answers -1, so a loop
stopped between the check and the post cannot hang the program and a send the caller saw
fail is never written later; a send the loop serves in the same instant wins the lock first
and its result is the answer. The record is shared between the caller and the posted event
and holds its own copy of the payload, so neither side reads memory the other has freed.

## The broken-pipe signal is off {#broken-pipe-signal}

A process that writes to a socket whose peer has gone gets `SIGPIPE`, and the default action
of that signal ends the process. libhv turns the signal off only where it creates an event
loop (`hloop_init`); its synchronous client writes with a plain `send` and creates no loop, so
a program that only makes requests keeps the default. On macOS the first write after the
peer's reset raises the signal, on Linux the second one does. `Module_HV` turns the signal off
for the process when the module is created, on every platform that has it. The write then
fails with an error, the request fails, and the das caller gets a null response, as it does
for a refused connection. A supervisor that polls the health of a child it has just ended
(`utils/watchdog`) depends on this.

## A build without OpenSSL has no TLS {#no-tls-build}

libhv built without OpenSSL falls back to the platform's own TLS: SChannel on Windows, which accepts any
certificate, and Secure Transport on macOS, which checks one only when the caller asks. The certificate and host name
checks dasHV promises live in the OpenSSL backend. Under `DAS_HV_OPENSSL_DISABLED` `patch_libhv_tls.cmake` therefore
selects libhv's empty backend on every platform. That backend creates no TLS context, so every TLS call fails before
a byte is sent. `has_tls` asks libhv which backend it was built with, so the answer is the library's and not a
second flag.

## libhv is linked in one group with OpenSSL

`libhv.a` is a file the build names by path, so CMake knows nothing it depends on, and it writes
a shared library once on a link line, where it first needs one. A static executable that also
links dasCrypto gets `libssl.so` ahead of `libhv.a`; a linker that keeps only the shared
libraries already needed when it reads them (`--as-needed`, the default of Debian's and Ubuntu's
gcc) drops `libssl.so` there, and the `SSL_*` calls of `libhv.a` stay unresolved. `SETUP_HV`
(`CMakeLists.txt`) therefore links `libhv.a` and the OpenSSL libraries as one `LINK_GROUP`, which
CMake keeps together and in that order. The MSVC and Apple linkers read every library before
they resolve, so those builds link `libhv` by itself.
