// Run dastest inside the WASM build by mounting the host repo via NODEFS.
// Usage: node dastest_wasm.js <repo-root> <output-dir>
//   repo-root  — path to daslang repo root (contains dastest/, tests/, daslib/)
//   output-dir — path containing daslang_static.js + daslang.wasm
const { runDaslang } = require('./daslang_wasm.js');

if (process.argv.length < 4) {
    console.error('usage: node dastest_wasm.js <repo-root> <output-dir>');
    process.exit(1);
}

// daslib is already embedded at /daslib by --embed-file at build time.
// div_by_zero and try_recover use fatal C++ exceptions that escape the WASM
// callMain boundary before daslang's setjmp-based TryCatch can intercept them.
runDaslang({
    repoRoot: process.argv[2],
    outputDir: process.argv[3],
    args: [
        '/repo/dastest/dastest.das', '--',
        '--color', '--timeout=0',
        // Excluded a bunch of tests with try/catch
        '--exclude', 'div_by_zero',
        '--exclude', 'try_recover',
        '--exclude', 'func_addr',
        '--exclude', 'move_and_return_move',
        '--exclude', 'resize_locked',
        '--exclude', 'strict_smart_ptr',
        '--exclude', 'string_ops',
        '--exclude', 'table_operations',
        '--exclude', 'variant',
        '--exclude', 'vec_index',
        '--test', '/repo/tests/language'
    ]
});
