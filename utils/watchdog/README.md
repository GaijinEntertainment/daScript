# watchdog

One supervisor for any daslang program that needs to stay up. It restarts the child with
bounded backoff, captures crashes into bundles, reports startup progress, and polls health.
It supervises `utils/dasllama-server` - the released fat exe in its bundle, or `daslang -jit
main.das` in a JIT deployment - and the dictation bot in the das-telegram package (a baked exe).

It ships as a static executable, `bin/watchdog` (`bin/Release/watchdog.exe` in an MSVC tree): a
`-ctx` standalone context on the full runtime with `libDaScript`, dasHV, dasStdDlg and dasStbImage
linked as static archives. It compiles nothing at run time, loads no shared module, and holds no lock on any file
a deploy replaces, so a deploy can overwrite the runtime while the watchdog runs. The same code
runs under the interpreter for development: `daslang utils/watchdog/main.das -- --cwd <dir>`.

## Running it

In a deployed bundle, beside the program, with no arguments:

```
./watchdog
```

That works because the watchdog resolves what to supervise in this order, first match winning:

1. **A command-line flag** - `--program`, `--script`, `--name`, and the rest (`--help` lists them).
2. **`watchdog.json`** beside the executable - every key is a flag name with underscores, and
   sets the *default* for that flag, so a flag still overrides it. An unknown key is a hard error:
   silently ignoring a typo would supervise the program with the wrong wiring and nothing would
   say so. A `server_args` array is the default for what follows `--`.
3. **Layout discovery** - `main.das` means `daslang -jit main.das`, with the daslang found beside
   it (`daslang(.exe)`, `bin/Release/daslang(.exe)`, `bin/daslang(.exe)`, `build/daslang`) or beside the watchdog itself, which is how `bin/watchdog`
   in a source tree finds `bin/daslang`; exactly one program in the directory means that
   program - a `*.exe` file (a flat daspkg bundle keeps the suffix on Linux too), or on a Unix
   layout an executable file with no extension, which is how the macOS `.app` names its exe;
   the watchdog's own executable is never a candidate. Among several programs, `discover_program`
   names the one to supervise - a bundle that ships companion executables beside its server (the
   dasllama bundle's CLI and bench) says which is the server, in its `.exe` and extensionless
   layouts alike. A `main.das` with no daslang in reach is refused, never traded for a program.
   Anything ambiguous is an error, never a guess.

Everything after `--` goes to the child verbatim. From the source tree the watchdog does not sit
beside what it supervises, so pass `--cwd`:

```
bin/watchdog --cwd utils/dasllama-server
```

## Exit codes it acts on

| code | meaning |
|---|---|
| 0 | intentional shutdown - the watchdog stops too |
| 3 | tune bootstrap wrote the sidecar (the child printed "restart to apply the winners"); relaunch immediately (script mode only) |
| 4 | config restart requested by a control page; relaunch immediately |
| other | crash - report, notify, bundle, restart with bounded exponential backoff |

Exit 3 *without* the marker is a tuner abort (the noise gate found the box too loud to trust);
it restarts with backoff, because an immediate relaunch on a loud box just aborts again. A code
comes back from the child's `main` or from a das `exit(N)`.

## Stopping it

Ctrl-C, SIGTERM or the tray's `Shutdown` item asks the child to stop: through `--stop-file` (the path is handed to the child
in the `--stop-env` variable, `CADMUS_STOP_FILE` by default, and the file is created on the
request), through a POST to `--shutdown-url`, or with `--no-shutdown` by terminating it. The
stop is a ladder with an end: after `--stop-timeout` seconds the child is terminated, ten
seconds later killed, and ten seconds after that left behind (`child_unkillable`, exit 1).
Supervision otherwise ends with 0.

Two watchdogs would mean two children fighting over one port, so the pid file (`--pid-file`,
`logs/<name>-watchdog.pid` by default) both records and protects: a second start refuses while
the recorded pid is alive.

## Startup stages

A cold JIT start takes minutes (DLL cache miss, codegen, per-box tuning, model load), which
would otherwise look like a hang punctuated by health-check spam. The watchdog tracks ranked,
monotonic stages from the child's own log lines - `jit_cached`, `jit_codegen`, `jit_linked`,
`exchange_lookup`, `tuning`, `tune_restart`, `model_load`, `asr_init`, `ready` - and logs a
`stage` event on each forward move, with how long the previous stage took. Ranked and monotonic
matters: a tune runs many codegen/link cycles, and a naive matcher flaps between stages once
per kernel variant; `tune_restart` is the one legitimate rewind, since the process restarts to
apply the winners. Health is logged only on transition plus a heartbeat every five minutes, so a
long quiet run stays quiet.

A health poll is answered by the child's own event loop, so a process whose loop has stopped - a
panic that left its workers parked, a deadlock - fails the poll while its pid stays alive, which
a supervisor that restarts only on exit never sees. A child that served once and then fails every
poll for `--unhealthy-timeout` seconds (120 by default; 0 never) is terminated, killed ten seconds
later if it ignores that, and its exit is handled as a crash: report, bundle, restart with
backoff. The timeout is armed only after the first healthy poll, so a cold start of any length is
never cut short, and the window is never shorter than one poll interval, so a single failed poll
never decides on its own - the next poll sees a recovery first.

`daslib/tune` emits structured progress as `@tune <kind> k=v ...` lines; the watchdog logs a
`tune` event at the kernel boundaries (`plan`, `end`, `abort`) and drops the hundreds of steps
between them.

## The log

`logs/<name>-watchdog.log` (`--log`), one JSON object per line, `{"ts", "event", ...}`, rotated
at 20 MB with five backups, and echoed to stdout, except under `--stdio`, where stdout is the
client's. `health_heartbeat` and `watchdog_stopped`
carry `heap_bytes` and `string_heap_bytes`, the supervisor's own live heaps: the host collects
them between ticks and once more before the supervisor's stop record reads them (the host installs
that collect; the in-process tests run the supervisor without it), so the stop record carries the
live set, and a number that only grows across heartbeats is a leak. `child_started`
carries `pid` from the supervisor and `command` from the front, whose pipe reports no pid;
`child_exited` carries `code`, with `uptime_seconds` from the supervisor and `answered` from
the front, whether the child answered a request before it died; `child_noise` and
`client_noise` carry the `line` that was not a JSON message; `unhealthy_timeout` carries the
`pid` and `after_s`, the seconds the child failed its polls. From the `--lsp` front,
`watchdog_started` carries `cwd`, `compiler` and `subtools`, and `watchdog_stopped` the
`reason`; `received` carries the request's `method` and `id`, `handle_error` the `method`;
`published` and `overlay_error` carry the `uri`, `overlay_error` and `parse_error` the
`error`; `nav` carries the `op` and `ok`. The events: `watchdog_started`,
`child_started`, `spawn_failed`, `child` (one per line the child wrote), `stage`, `tune`,
`health`, `health_heartbeat`, `unhealthy_timeout`, `recovered`, `child_exited`, `intentional_shutdown`,
`tune_bootstrap_complete`, `tune_incomplete`, `config_restart_relaunch`, `crash`,
`crash_bundle`, `stop_file_requested`, `shutdown_requested`, `shutdown_request_failed`,
`terminate_requested`, `kill_requested`, `child_unkillable`, `watchdog_already_running`,
`wer_ready` / `wer_not_ready` / `wer_installed` / `wer_install_failed`, `tray_started`,
`tray_unavailable`, `tray_icon_unavailable`, `tray_open_requested`, `tray_open_failed`,
`tray_shutdown_requested`, `child_noise`, `client_noise`, `watchdog_stopped`; from the `--lsp`
front, `received`, `parse_error`, `handle_error`, `published`, `overlay_error`, `nav`.
In-tree readers: `smoke_test.cmake`, `tests/watchdog/test_watchdog.das` and
`tests/watchdog/test_stdio_front.das`.

## Crash capture

Crash bundles collect the log, any WER minidump, the program's symbols, the tune sidecar and
the JIT artifacts the child named into `logs/crashes/<name>-<stamp>-pid<pid>/`, pruned to the
newest `--crash-bundles`. The log, the pid file, the dumps, the crash bundles and libhv's daily
log (`logs/libhv.<date>.log`) resolve against `--state-dir` (the `state_dir` key; a leading `~`
is the home directory), which defaults to `--cwd` - a supervisor installed read-only points it at
a per-user directory, as dasllama's `watchdog.json` does with `~/.dasllama`. WER local dumps need a one-time elevated `--install-local-dumps`
(Windows); `--require-dumps` refuses to start without a policy, for a deployment where losing
the dump is not acceptable. See `examples/crash/README.md` for which failure families are
visible to which tier.

## The tray icon

`--tray` (the `tray` key in `watchdog.json`) puts a status icon in the notification area: a
disc, plain while the child serves, wearing an amber triangle while it starts or tunes and a red
square when it is unhealthy, crashed or waiting to restart. `--tray-icon <file>` (the
`tray_icon` key; a path relative to `--cwd`) replaces the disc with the program's own mark, a
PNG or an ICO whose frames are PNG-compressed - square, up to 256 px; from an ICO the largest
such frame is shown - and the badge is drawn over it the same way. PNG is the one codec the
static binary decodes; a file it cannot use (not a regular file, over 4 MB, a BMP-framed ICO,
not square) is logged as `tray_icon_unavailable` with the reason, and the disc shows.
The tooltip and the menu's first row
carry one status line - `starting up - loading the model`, `tuning this box - 3/12 kernels
(gemv)`, `serving - healthy 2h05m`, `unhealthy (ready)`, `crashed (exit 9) - collecting the
report`, `restarting in 4s (exit 9)`. `Open <name>`, also a left click, opens the page named by
`--tray-url`, or the health URL's origin when health is polled and no page is named; it is
enabled while the health check is green, or while the child runs when health is not polled and
the page was named. With `--no-health` and no `--tray-url` there is no page and no row.
`Shutdown` enters the same stop ladder as Ctrl-C. Where no desktop, session bus or backend can
show an icon, the log says `tray_unavailable` and supervision runs without one: the icon is
never fatal. On Linux it is a StatusNotifierItem over the session bus, so a systemd service
with no `DBUS_SESSION_BUS_ADDRESS` gets none. The icon is pumped from the supervision tick, so
on Windows and macOS supervision pauses - no health poll, no log drain, no restart - for as
long as the menu is held open; Linux draws the menu in the panel and is unaffected.

## Notifications

A crash, a recovery and a refused start raise a desktop notification: through the tray icon
while it is up, otherwise a PowerShell balloon on Windows, Notification Center through
`osascript` on macOS, `notify-send` on Linux, nothing where none exists. Never fatal.

## Shipping it

A package manifest names the tool once for every platform:

```das
release_include_tool("watchdog")         // bin/watchdog or bin/Release/watchdog.exe -> bundle root
release_include("watchdog.json")
release_include("tray.ico")              // when watchdog.json names it as the tray_icon
```

A build without the executable fails the release rather than shipping a bundle quietly short
a supervisor. In the bundle the watchdog discovers the baked exe beside it (the one program in
the directory that is not the watchdog, or the one `discover_program` names), so the same
`watchdog.json` serves a `daspkg release` bundle and a `daslang -jit main.das` deployment.

## Serving a stdio client

`--stdio` turns the watchdog into the client's pipe: a newline-delimited JSON-RPC client (Claude
Code, for the daslang MCP server) spawns the watchdog, and the watchdog spawns the program as the
server. It answers `initialize` and `ping` itself, so the client connects before any child
exists; the first `tools/*` request spawns the child, in `--cwd`, with the client's `initialize`
replayed; requests are forwarded one at a time; a child that died before a request was delivered is
respawned and the request re-sent once, while one that dies while answering gets an error reply
and no re-send, since a tool call could otherwise run twice. Anything on the child's stdout that
is not a JSON line is logged as `child_noise` and carried in that error text. Stdout is the
protocol, so the log goes to its file only, and both stdio streams are switched to binary mode
(`fbinary`) like the LSP front's; no pid file, no health poll, no tray.

```
bin/watchdog --stdio --name daslang-mcp --cwd <tree> --program <tree>/bin/daslang -- -ignore-manifest -tool mcp
```

`tests/watchdog/test_stdio_front.das` drives it through both hosts.

## Serving a tool {#serving-a-tool}

`-tool <name>` before the `--` is the short spelling of a front over an SDK tool, and the one a
client's configuration names - from an installed SDK, `daslang-watchdog -tool mcp` needs no path.
`mcp` and `dap` are the `--stdio` front named `daslang-<name>` over a daslang: the exe host takes
the one beside the watchdog (or one level up, as `bin/watchdog` finds `bin/Release/daslang`), the
interpreter host the daslang running it. Neither looks in the client's directory, which may
belong to another tree. The DAP bridge runs `daslang -tool dap` with the project as `--repo-root`
and that daslang as `--executable`. The MCP server runs `daslang -ignore-manifest -tool mcp`,
except on Windows: there the child is the vcvars launcher `utils/mcp/daslang-mcp-msvc.cmd`, so the
server's `cpp_compile_check` finds `cl.exe`, and the launcher runs the daslang of its own tree
(`bin/Release`, then `bin`) - the same binary in an SDK install and in a source tree, while the
front still refuses to start when no daslang sits beside the watchdog. `lsp` is the `--lsp`
front. The watchdog options before `-tool` stay the watchdog's, the arguments after the name go
to the tool, and `--cwd` (either spelling, `--cwd <dir>` or `--cwd=<dir>`) defaults to the
directory the client started the watchdog in - the project root. `utils/mcp/setup.das` writes
`bin/watchdog --cwd <tree> -tool mcp` (and `-tool dap`) into a tree's `.mcp.json`;
`utils/watchdog/tests/test_tool_front.das` covers the expansion.

## Serving an LSP client

`--lsp` makes the watchdog the daslang language server: an LSP client (Claude Code through the
`utils/lsp/plugin` manifest under `--plugin-dir`, or any stdio editor) spawns `bin/watchdog --lsp`,
and every request runs one short daslang process - `utils/lsp/subtools/validate.das` or
`nav.das` - with the client's unsaved buffer along as an `--overlay` file. The front owns the
framing, the `initialize` handshake, the `{uri -> text}` document shadow, a 100 ms validate
debounce and the shaping of subtool output into LSP results; nothing stays resident, and the
exe compiles nothing, so a build can replace `bin/daslang` under a running session. One loop
polls stdin with the time to the next due validate as its timeout; a validate is a child the
loop polls between frames, and an edit of the file kills the one in flight, so a stale buffer's
diagnostics never publish and an edit never waits on a compile. `--compiler <path>`,
`--cwd <dir>` and `--log <file>` before the `--` override the discovered daslang, the
workspace and the log (default: `$DASLANG_LSP_LOG`, else `daslang_lsp.log` in the temp
directory). Stdout is the protocol, and both stdio streams are switched to binary mode
(`fbinary`): a Windows text-mode stdout writes the `\r\n` of a frame header as `\r\r\n`, no
client reader matches that as the terminator, and the `initialize` reply it never accepts leaves
every later request waiting forever. No pid file, no health poll, no tray. Configuration and the navigation notes: `utils/lsp/README.md`;
`tests/lsp/uncategorized.das` drives it through both hosts.

## Layout

- `watchdog.das` - the library: configuration, discovery, the log, stages, crash capture, the
  tray, and `Supervisor`, a state machine the host ticks (`tick()` / `request_stop()` / `run()`).
- `stdio_front.das` - `StdioFront`, the `--stdio` mode: one child lifetime per tick.
- `lsp_front.das` - `LspFront`, the `--lsp` mode: one client frame per tick, the validates in flight polled between.
- `main.das` - the entry for both hosts: `start` / `tick` / `request_stop` / `result` for the
  executable, `main` for the interpreter; it collects the heaps between ticks.
- `main.cpp` - the executable's `main`: argv, the pid, the signals, the loop.
- `smoke_test.cmake` - the `watchdog_smoke` ctest: the binary supervising a daslang child through
  a crash and a clean exit. The library's own tests are `tests/watchdog/`.
