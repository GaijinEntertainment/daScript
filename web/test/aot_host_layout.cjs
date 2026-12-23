// node web/test/aot_host_layout.cjs <host-daslang>
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
assert.ok(process.argv[2], "Pass the host daslang");
const root = path.resolve(__dirname, "../.."), host = path.resolve(process.argv[2]);
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), "aot-host-layout-"));
const source = path.join(temporary, "layout.cpp");
const script = path.join(temporary, "host_layout.das");
fs.copyFileSync(path.join(root, "examples/dasLLAMA/wasm/host_layout.das"), script);
function run(...args) {
  const result = spawnSync(host, [script, ...args], {encoding: "utf8", timeout: 60000});
  assert.ifError(result.error);
  return result;
}
function generate() {
  const result = run("--", source);
  assert.equal(result.status, 0, `${result.stdout}${result.stderr}`);
}
function compile(file) {
  return spawnSync(process.env.EMXX || "em++", ["-std=c++17", "-fsyntax-only", "-sMEMORY64=1", "-pthread", "-msimd128",
    "-fwasm-exceptions", "-DDAS_ENABLE_EXCEPTIONS", "-D_EMSCRIPTEN_VER", "-I", path.join(root, "include"), "-I", path.join(root, "3rdparty/fmt/include"), file],
    {encoding: "utf8", timeout: 60000});
}
try {
  generate();
  const text = fs.readFileSync(source, "utf8"), written = fs.statSync(source).mtimeMs;
  generate();
  assert.equal(fs.statSync(source).mtimeMs, written, "an unchanged file keeps its time");
  fs.writeFileSync(source, "another host's sizes");
  generate();
  assert.equal(fs.readFileSync(source, "utf8"), text, "another host's file is replaced");
  assert.equal(run("--", path.join(temporary, "missing", "layout.cpp")).status, 1, "a failed write is reported");
  const program = fs.readFileSync(script, "utf8");
  assert.equal(run().status, 1, "no output path is refused");
  assert.equal(fs.readFileSync(script, "utf8"), program, "no output path leaves the script alone");
  const fits = compile(source);
  assert.equal(fits.status, 0, fits.stderr);
  for (const type of ["JobStatus", "Channel", "LockBox", "Context"]) {
    const wrong = path.join(temporary, `${type}.cpp`), head = `sizeof(das::${type}) == `;
    assert.ok(text.includes(head), `${type} is checked`);
    fs.writeFileSync(wrong, text.replace(head, `${head}8 + `));
    const refused = compile(wrong);
    assert.notEqual(refused.status, 0, `a wrong ${type} size must not compile`);
    assert.ok(refused.stderr.includes("web/build_wasm_host.sh"), refused.stderr);
  }
  console.log("PASS a host with another type layout is refused");
} finally {
  fs.rmSync(temporary, {recursive: true, force: true});
}
