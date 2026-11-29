// The daslang runtime (daslang_static.wasm, ~40MB) is compiled ONCE per page:
// the parent compiles it and every run frame instantiates that shared module.
// Before this, each Run click built a fresh frame that fetched and compiled
// the whole runtime again, and a session of runs accumulated compiled-code
// memory in the browser process until WebAssembly compilation itself failed
// ("wasm streaming compile failed: InternalError: out of memory" — a state
// reloads don't clear, because the quota is per-process, not per-page).
//
// The observable is fetches of the runtime after the page is ready: a run must
// not trigger another daslang_static.wasm fetch. Counted twice — page-level
// request events, and each run frame's own Resource Timing — because a frame
// that fetches it went back to compiling for itself, and belt-and-braces here
// is what keeps the spec honest if either channel's visibility changes.

const { test, expect } = require('@playwright/test');

// Pin the editor to a known tiny program before the counted runs: the default
// sample (data.json[0]) is whatever the playground features that month — a GL
// demo prints no output lines at all.
const PROBE_SRC = 'options gen2\n[export]\ndef main {\n    print("PROBE-OK\\n")\n}\n';

// Gate on the runner's own readiness, not the Run button: the button is
// re-gated on state *changes*, so mid-run it can briefly hold a stale enabled
// state while isReady() is false.
async function waitForRunReady(page) {
    await page.waitForFunction(
        () => window.PlaygroundRunner && window.PlaygroundRunner.isReady(),
        null, { timeout: 60_000 });
}

async function runAndWaitForOutput(page) {
    const before = await page.evaluate(() => document.querySelectorAll('#output .output_line').length);
    await page.click('#run');
    await page.waitForFunction(
        (n) => document.querySelectorAll('#output .output_line').length > n,
        before, { timeout: 60_000 });
}

test('a session of runs compiles the runtime once, not once per run @wasm', async ({ page }) => {
    test.slow();   // two full runs with respawned spares; parallel-suite load stretches each
    await page.goto('/playground/');
    await page.locator('.CodeMirror').waitFor({ state: 'visible' });
    await page.waitForFunction(() => window.pgSamplesReady === true, null, { timeout: 30_000 });
    await waitForRunReady(page);
    await page.evaluate((src) => { window.code.getDoc().setValue(src); }, PROBE_SRC);

    // The page is up and a frame is standing by — from here on, no run may
    // cost another fetch (= another compile) of the runtime.
    let lateWasmFetches = 0;
    page.on('request', (r) => {
        if (r.url().includes('daslang_static.wasm')) lateWasmFetches++;
    });

    await runAndWaitForOutput(page);
    await waitForRunReady(page);          // the respawned spare is what would re-fetch
    await runAndWaitForOutput(page);
    await waitForRunReady(page);

    // Both runs actually executed: the probe prints once per run. (A weaker
    // any-output check would accept a status line.)
    const lines = await page.evaluate(() =>
        [...document.querySelectorAll('#output .output_line_text')].map((e) => e.textContent).join('\n'));
    expect((lines.match(/PROBE-OK/g) || []).length).toBe(2);
    expect(lines).not.toContain('runtime aborted');

    expect(lateWasmFetches).toBe(0);

    // Ask each live run frame directly too, and prove the loop saw frames —
    // zero inspected frames would make this arm vacuously green.
    let inspected = 0;
    for (const f of page.frames()) {
        if (!f.url().includes('run-frame')) continue;
        inspected++;
        const frameWasmFetches = await f.evaluate(() =>
            performance.getEntriesByType('resource')
                .filter((e) => e.name.includes('daslang_static.wasm')).length);
        expect(frameWasmFetches).toBe(0);
    }
    expect(inspected).toBeGreaterThan(0);
});

// The runtime is a pair: the glue script's inline-JS table is keyed by
// addresses inside the wasm it was linked with. The page compiled its wasm at
// load, so a frame that took the script from the server ran whatever build the
// server held at that moment - after a deploy, a newer script on the page's
// older module, and the first inline-JS call (audio) died with
// "ASM_CONSTS[code] is not a function". Here the server starts answering with
// another build's script once the page is up, as a deploy does to an open page.
test('a run after the server\'s script changed still runs the pair the page loaded @wasm', async ({ page }) => {
    test.slow();   // two full runs with respawned spares
    await page.goto('/playground/');
    await page.locator('.CodeMirror').waitFor({ state: 'visible' });
    await page.waitForFunction(() => window.pgSamplesReady === true, null, { timeout: 30_000 });
    await waitForRunReady(page);
    await page.evaluate((src) => { window.code.getDoc().setValue(src); }, PROBE_SRC);

    let lateScriptFetches = 0;
    await page.route('**/daslang_static.js*', (route) => {
        lateScriptFetches++;
        return route.fulfill({ contentType: 'text/javascript', body: 'throw new Error("another build");' });
    });

    await runAndWaitForOutput(page);
    await waitForRunReady(page);          // the respawned spare is the frame that would fetch it
    await runAndWaitForOutput(page);
    await waitForRunReady(page);

    const lines = await page.evaluate(() =>
        [...document.querySelectorAll('#output .output_line_text')].map((e) => e.textContent).join('\n'));
    expect((lines.match(/PROBE-OK/g) || []).length).toBe(2);
    expect(lines).not.toContain('runtime aborted');
    expect(lateScriptFetches).toBe(0);
});

// The build id only names the cache entry: the server answers each request
// from whichever release is current. Here the id changes while the pair loads,
// as when a deploy lands between the two requests - the page must drop that
// pair, fetch again under the new id, and run.
test('a build id that changes while the pair loads makes the page fetch the pair again @wasm', async ({ page }) => {
    test.slow();   // the runtime is fetched and compiled twice
    let idRequests = 0;
    await page.route('**/playground/build-id.txt', (route) => {
        idRequests++;
        const id = idRequests === 1 ? 'aaaaaaaaaaaaaaaa' : 'bbbbbbbbbbbbbbbb';
        return route.fulfill({ contentType: 'text/plain', body: id + '\n' });
    });
    const asked = runtimeRequests(page);
    await page.goto('/playground/');
    await page.locator('.CodeMirror').waitFor({ state: 'visible' });
    await page.waitForFunction(() => window.pgSamplesReady === true, null, { timeout: 30_000 });
    await waitForRunReady(page);
    await page.evaluate((src) => { window.code.getDoc().setValue(src); }, PROBE_SRC);
    await runAndWaitForOutput(page);

    const lines = await page.evaluate(() =>
        [...document.querySelectorAll('#output .output_line_text')].map((e) => e.textContent).join('\n'));
    expect(lines).toContain('PROBE-OK');
    for (const half of ['daslang_static.js', 'daslang_static.wasm']) {
        expect(asked.some((u) => u.endsWith(half + '?b=aaaaaaaaaaaaaaaa'))).toBe(true);
        expect(asked.some((u) => u.endsWith(half + '?b=bbbbbbbbbbbbbbbb'))).toBe(true);
    }
});

// Both files are asked for under the deploy's build id, so a browser cache
// cannot pair one deploy's script with another's wasm. Neither test needs the
// runtime: the requests are made whether or not the server holds the files.
function runtimeRequests(page) {
    const asked = [];
    page.on('request', (r) => {
        if (/daslang_static\.(js|wasm)/.test(r.url())) asked.push(r.url());
    });
    return asked;
}

async function waitForBothRequests(asked) {
    await expect.poll(() => asked.some((u) => u.includes('daslang_static.wasm'))).toBe(true);
    await expect.poll(() => asked.some((u) => u.includes('daslang_static.js'))).toBe(true);
}

test('the page asks for both runtime files under the build id the server carries', async ({ page }) => {
    await page.route('**/playground/build-id.txt', (route) =>
        route.fulfill({ contentType: 'text/plain', body: '0123456789abcdef\n' }));
    const asked = runtimeRequests(page);
    await page.goto('/playground/');
    await waitForBothRequests(asked);
    for (const url of asked) expect(url).toMatch(/daslang_static\.(js|wasm)\?b=0123456789abcdef$/);
});

test('a server with no build id is asked for the files by name', async ({ page }) => {
    await page.route('**/playground/build-id.txt', (route) =>
        route.fulfill({ status: 404, contentType: 'text/html', body: '<h1>File not found</h1>' }));
    const asked = runtimeRequests(page);
    await page.goto('/playground/');
    await waitForBothRequests(asked);
    for (const url of asked) expect(url).toMatch(/daslang_static\.(js|wasm)$/);
});

// No stub on purpose: a server that does not carry build-id.txt (the per-PR
// lane's, the local rig's) answers a real 404, and a 404 body the page leaves
// unread stays an open request - the page then never reaches network idle,
// which hangs every spec that waits for it. A stubbed answer arrives whole and
// cannot show that.
test('the playground page reaches network idle', async ({ page }) => {
    await page.goto('/playground/', { waitUntil: 'networkidle', timeout: 20_000 });
});

test('a build id that is not a hex id is ignored, and the files are asked for by name', async ({ page }) => {
    // a server that answers any missing path with its index page
    await page.route('**/playground/build-id.txt', (route) =>
        route.fulfill({ contentType: 'text/html', body: '<!doctype html><title>daslang</title>' }));
    const asked = runtimeRequests(page);
    await page.goto('/playground/');
    await waitForBothRequests(asked);
    for (const url of asked) expect(url).toMatch(/daslang_static\.(js|wasm)$/);
});

// Version skew: an old cached parent never answers need-wasm-module, and the
// frame must fall back to compiling for itself (the pre-shared-module path)
// after the ack timeout. Loading run-frame.html as its own top document IS
// such a parent: its need-wasm-module post goes to itself and nothing answers.
// The /playground/ visit first is what registers the COI service worker, so
// the direct navigation is served cross-origin-isolated like production.
test('a frame whose parent never answers compiles for itself @wasm', async ({ page }) => {
    test.slow();   // a full self-compile after the ack timeout; CI load stretches it
    await page.goto('/playground/');
    await page.waitForFunction(() => window.pgSamplesReady === true, null, { timeout: 30_000 });

    await page.goto('/playground/run-frame.html');
    // The frame posts "ready" from onRuntimeInitialized; as its own top
    // document that post arrives on itself. (Module.callMain exists from
    // script-eval time, long before the runtime is up — don't wait on it.)
    await page.evaluate(() => {
        window.__frameReady = false;
        window.addEventListener('message', (e) => {
            if (e.data && e.data.type === 'ready') window.__frameReady = true;
        });
    });
    await page.waitForFunction(() => window.__frameReady === true, null, { timeout: 60_000 });
    const selfFetches = await page.evaluate(() =>
        performance.getEntriesByType('resource')
            .filter((e) => e.name.includes('daslang_static.wasm')).length);
    expect(selfFetches).toBe(1);
});
