// Run daslang inside the WASM build, the repo mounted at /repo and a host folder at /scratch.
// Usage: node daslang_wasm.js <repo-root> <output-dir> <scratch-dir> <daslang arguments...>
const path = require('path');

function runDaslang({ repoRoot, outputDir, scratchDir, args }) {
    // Emscripten implements exit() by throwing ExitStatus, which propagates as an
    // unhandled promise rejection. Intercept it to forward the exit code correctly.
    process.on('unhandledRejection', (reason) => {
        if (reason && reason.name === 'ExitStatus') {
            process.exit(reason.status);
        }
        console.error('WASM error:', reason);
        process.exit(1);
    });

    const Module = require(path.resolve(outputDir) + '/daslang_static.js');
    Module.onRuntimeInitialized = function() {
        Module.FS.mkdir('/repo');
        Module.FS.mount(Module.FS.filesystems.NODEFS, { root: path.resolve(repoRoot) }, '/repo');
        if (scratchDir) {
            Module.FS.mkdir('/scratch');
            Module.FS.mount(Module.FS.filesystems.NODEFS, { root: path.resolve(scratchDir) }, '/scratch');
        }
        Module.callMain(args);
    };
}

module.exports = { runDaslang };

if (require.main === module) {
    if (process.argv.length < 6) {
        console.error('usage: node daslang_wasm.js <repo-root> <output-dir> <scratch-dir> <daslang arguments...>');
        process.exit(1);
    }
    runDaslang({
        repoRoot: process.argv[2],
        outputDir: process.argv[3],
        scratchDir: process.argv[4],
        args: process.argv.slice(5)
    });
}
