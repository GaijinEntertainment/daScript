// Run the little wasm boy (examples/fatman/wasmboy.das) inside the WASM build by
// mounting the host repo via NODEFS — the require-smoke for the imgui family
// statically linked into daslang_static (see .github/workflows/wasmboy.yml).
// Usage: node wasmboy_node.js <repo-root> <output-dir>
//   repo-root  — path to daslang repo root (contains examples/, daslib/)
//   output-dir — path containing daslang_static.js + daslang_static.wasm
const { runDaslang } = require('./daslang_wasm.js');

if (process.argv.length < 4) {
    console.error('usage: node wasmboy_node.js <repo-root> <output-dir>');
    process.exit(1);
}

// daslib + the imgui-family .das halves are embedded by --embed-file at build
// time; only the smoke script itself comes from the host repo mount.
runDaslang({
    repoRoot: process.argv[2],
    outputDir: process.argv[3],
    args: ['/repo/examples/fatman/wasmboy.das']
});
