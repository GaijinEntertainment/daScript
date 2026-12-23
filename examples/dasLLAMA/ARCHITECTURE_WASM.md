# examples/dasLLAMA architecture - the wasm64 build

Companion of `ARCHITECTURE.md` (its `wasm/` charter routes here). Contract:
`ARCHITECTURE_COMMON.md` (repo root).

## The wasm64 build's configuration probe {#dlim-config-probe}

`wasm/dlim_config/main.das` prints `dlim_config_json(dlim_config_current())` and nothing else.
Its `.das_package` disables the GPU tiers exactly as the browser examples' do, so the
configuration it prints is the one their programs run with.

## The host daslang's type layout {#aot-host-layout}

The wasm64 `dasllama_aot` is C++ that a native `daslang` generates, and that `daslang` writes the
sizes of its own C++ types into it. A host whose standard library lays those types out
differently from emscripten's libc++ - a libstdc++ build, for one - produces C++ that compiles and
links, then breaks while a model loads. `wasm/host_layout.das` runs on the host and writes one
`static_assert` each for `JobStatus`, `Channel`, `LockBox` and `Context`. em++ compiles that file
before any engine module is generated, so a host that does not fit stops the build with a message
naming `web/build_wasm_host.sh` (repo root). The script runs on every build and leaves an
unchanged file alone, so a rebuilt or replaced host is checked again. The wasm64 build's generated
files carry their own `dasllama_aot_wasm64` prefix: they land in the source tree beside the native
build's, and a native `daslang` with another layout never writes over them.
