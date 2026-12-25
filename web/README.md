# daslang - WebAssembly

Daslang supports WASM interpreter and direct compilation to WASM via LLVM JIT.

Builds daslang (compiler + runtime) as WASM via Emscripten.
Outputs land in `output/`: `daslang.wasm`, `daslang_static.wasm`, `das-fmt.wasm`, plus JS loaders.

## Prerequisites

- **CMake >= 3.24**, **Ninja**, **Python 3**
- **Emscripten** - `emcc` / `em++` / `emcmake` on `PATH`. Install via your package manager (easiest) or pin a specific version via `emsdk` (CI does this).

## Install Emscripten

**Ubuntu / Debian**
```bash
sudo apt install emscripten
```

**macOS (Homebrew)**
```bash
brew install emscripten
```

**Windows (Chocolatey)**
```powershell
choco install emscripten
```

After install, `emcc --version` should work in any new shell.

## Configure and build

From `web/`, with emsdk activated:

**Release** (recommended, smaller `.wasm`):
```bash
emcmake cmake -S . -B cmake_temp -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build cmake_temp
```

**Debug** (larger, with DWARF symbols):
```bash
emcmake cmake -S . -B cmake_temp -G Ninja -DCMAKE_BUILD_TYPE=Debug && cmake --build cmake_temp
```

## Running locally

WASM files require a local HTTP server (browsers block `file://` for WASM).

```bash
python3 -m http.server 8080 -d output/
```

Open http://localhost:8080 - the in-browser daslang IDE loads.

Or serve with any static server (Node `serve`, nginx, etc.).

## Outputs

| File | Description |
|---|---|
| `output/daslang_static.js` + `.wasm` | interpreter (no dynamic modules) |
| `output/das-fmt.js` + `.wasm` | Source formatter |
| `output/index.html` | Web IDE entry point |
| `output64/samples/examples/<name>.wasm` | Samples compiled to WebAssembly (optional, see below) |

## Samples compiled to WebAssembly (optional)

`all_wasm` cross-compiles the compute samples of `examples/ui/samples/examples/` to wasm64
through dasLLVM. The playground does not load these files: its `wasm` engine sends the code in
the editor to the build service.

From the repo root:

```bash
# 1. The cross-compile host, before emsdk is activated. It overwrites the tree's bin/daslang,
#    so give it a worktree of its own:
sh web/build_wasm_host.sh

# 2. With emsdk activated, the wasm64 runtime, then the samples:
bin/daslang utils/daspkg/main.das -- build --wasm
cmake --build web/build64 --target all_wasm
```

Outputs land in `web/output64/samples/examples/`. CI does not build these; its `wasm_cross` job
(see `.github/workflows/wasm_build.yml`) builds the site's games and storyteller through
`daspkg release wasm`.

## Troubleshooting

**`emcc: not found`** - package-manager install: open a new shell or re-run your shell init. emsdk install: `source ./emsdk/emsdk_env.sh` in the current shell.

**CMake can't find Emscripten** - use `emcmake cmake ...` (not bare `cmake`), or verify `EMSDK`/`EMSCRIPTEN` env vars are set: `echo $EMSDK $EMSCRIPTEN`.

**`emcc: unrecognized option '-sWASM_LEGACY_EXCEPTIONS=0'` or similar** - distro emscripten is too old. Switch to emsdk install (Option B) and pin a current version.

**Build fails with SIGSEGV / stack overflow** - use Release build or increase stack size; Debug stack is much larger.

**Browser shows blank page** - must serve via HTTP, not `file://`.

## Worker spin-clock regression

Activate the Emscripten SDK environment, then run `node web/test/jobque_spin_clock.cjs`
from the repository root with Node available. `EMXX` can select another `em++` executable. It compiles a small fixture
with the lowered 64-bit memory ABI and full assertions/safe-heap checks, verifies the
clock uses a direct floating-point import, and tests fractional-millisecond deadlines
at a large time origin, zero windows, expiration and renewal. Output is temporary
and removed on completion; no browser, audio model or installed runtime is required.

## Threaded file-metadata startup regression

With Emscripten activated and a matching LLVM host plus threaded wasm64 runtime
built, run `node web/test/fileinfo_constructor.cjs bin/daslang web/output64/lib`.
The test first requires native interpreted exception recovery, then compiles and
links an optimized fixture and requires successful startup
and exception recovery under Node. Its long source filename makes FileInfo
initialization allocate, checking that user constructors run after Emscripten
initializes the main thread. Compiler outputs and caches use a unique temporary
directory and are removed afterward.
