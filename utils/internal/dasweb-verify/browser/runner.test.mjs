// node --test  (run from this directory)
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import {
    Artifacts, collectFailedRequests, collectPageErrors, retryRowOnDroppedRequest, verifyAttempt,
} from './runner.mjs';

const run = promisify(execFile);
const RUNNER = fileURLToPath(new URL('./runner.mjs', import.meta.url));

// A stubbed page: goto() replays a scripted sequence and records what it was
// asked for. No playwright, no browser, no network — the driving loop's own
// recovery is what is under test, not anything Chromium does.
function stubbed(outcomes) {
    const artifacts = new Artifacts(null, { navRetryMs: 0 });
    const calls = [];
    artifacts.page = {
        async goto(url) {
            calls.push(url);
            const next = outcomes.shift();
            if (next instanceof Error) throw next;
            return next;
        },
    };
    return { artifacts, calls };
}

// Every retry here prints the production line, and a nightly log is grepped for
// exactly that string to count how often the edge dropped a connection, and the
// job log carries stderr too - so a case that lets the line escape is counted as
// a production drop. Drive every retry through this, and assert on what it caught.
async function captureStderr(fn) {
    const written = [];
    const real = process.stderr.write.bind(process.stderr);
    process.stderr.write = (chunk) => { written.push(String(chunk)); return true; };
    try {
        await fn();
    } finally {
        process.stderr.write = real;
    }
    return written;
}

const ARTIFACT_URL = 'https://run.daslang.io/api/build/artifact/a/b/sample.html';
const drop = () => new Error(`page.goto: net::ERR_CONNECTION_CLOSED at ${ARTIFACT_URL}`);
const refused = () => new Error(`page.goto: net::ERR_CONNECTION_REFUSED at ${ARTIFACT_URL}`);

test('a dropped navigation is retried, and the retry asks for the same url', async () => {
    const { artifacts, calls } = stubbed([drop(), {}]);
    await captureStderr(() => artifacts.load(ARTIFACT_URL));
    assert.deepEqual(calls, [ARTIFACT_URL, ARTIFACT_URL]);
});

test('the retry is spent once — a second drop fails the row', async () => {
    const { artifacts, calls } = stubbed([drop(), drop(), {}]);
    await captureStderr(() =>
        assert.rejects(artifacts.load(ARTIFACT_URL), /ERR_CONNECTION_CLOSED/));
    assert.equal(calls.length, 2);
});

test('a navigation failure that is not a transport drop is never retried', async () => {
    const { artifacts, calls } = stubbed([refused(), {}]);
    await assert.rejects(artifacts.load(ARTIFACT_URL), /ERR_CONNECTION_REFUSED/);
    assert.equal(calls.length, 1);
});

test('a clean navigation costs exactly one attempt', async () => {
    const { artifacts, calls } = stubbed([{}]);
    await artifacts.load(ARTIFACT_URL);
    assert.equal(calls.length, 1);
});

// The verdict merges artifacts.pageErrors (verifyWasm), so an error raised by
// the attempt that never landed would fail a row the retry rescued.
test('page errors from the dropped attempt do not survive into the retry', async () => {
    const artifacts = new Artifacts(null, { navRetryMs: 0 });
    let attempt = 0;
    artifacts.page = {
        async goto() {
            attempt++;
            artifacts.pageErrors.push(`error from attempt ${attempt}`);
            if (attempt === 1) throw drop();
            return {};
        },
    };
    await captureStderr(() => artifacts.load(ARTIFACT_URL));
    assert.deepEqual(artifacts.pageErrors, ['error from attempt 2']);
});

// The line is the only measurement of how often the edge drops a connection, so
// losing it, or losing the net error inside it, must fail something.
test('the retry names the sample and the net error on stderr', async () => {
    const { artifacts } = stubbed([drop(), {}]);
    const written = await captureStderr(() =>
        artifacts.load(ARTIFACT_URL, 'OpenGL: cube swarm (instancing)'));
    assert.equal(written.length, 1);
    assert.match(written[0], /OpenGL: cube swarm \(instancing\).*artifact navigation dropped.*ERR_CONNECTION_CLOSED/);
});

test('the retry waits before asking again', async () => {
    const artifacts = new Artifacts(null, { navRetryMs: 120 });
    let attempt = 0;
    artifacts.page = { async goto() { attempt++; if (attempt === 1) throw drop(); return {}; } };
    const t0 = Date.now();
    await captureStderr(() => artifacts.load(ARTIFACT_URL));
    assert.ok(Date.now() - t0 >= 100, `retried after ${Date.now() - t0}ms, expected a wait`);
});

function listenedPage() {
    const listeners = {};
    const page = { on(event, fn) { listeners[event] = fn; } };
    const emit = (type, text) => listeners.console({ type: () => type, text: () => text });
    const throwInPage = (message) => listeners.pageerror(new Error(message));
    return { page, emit, throwInPage };
}

test('collectPageErrors keeps uncaught exceptions and console errors, not the watchdog', () => {
    const { page, emit, throwInPage } = listenedPage();
    const pageErrors = [];
    collectPageErrors(page, {}, pageErrors);
    throwInPage('RuntimeError: unreachable');
    emit('error', 'still waiting on run dependencies:');
    emit('error', 'dependency: wasm-instantiate');
    emit('error', '(end of list)');
    emit('warning', 'Uncaught RangeError: offset is out of bounds');
    emit('error', 'Uncaught RangeError: offset is out of bounds');
    assert.deepEqual(pageErrors, ['RuntimeError: unreachable', 'Uncaught RangeError: offset is out of bounds']);
});

test('collectPageErrors echoes every console message under --console', async () => {
    const { page, emit } = listenedPage();
    collectPageErrors(page, { console: true }, []);
    const written = await captureStderr(async () => {
        emit('log', 'hello');
        emit('error', 'still waiting on run dependencies:');
    });
    assert.deepEqual(written, ['  [log] hello\n', '  [error] still waiting on run dependencies:\n']);
});

test('an artifact page collects its page errors from the moment it opens', async () => {
    const { page, emit } = listenedPage();
    const context = { async addInitScript() {}, async newPage() { return page; } };
    const artifacts = new Artifacts({ async newContext() { return context; } }, {});
    await artifacts.open();
    emit('error', 'dependency: wasm-instantiate');
    emit('error', 'Uncaught RangeError: offset is out of bounds');
    assert.deepEqual(artifacts.pageErrors, ['Uncaught RangeError: offset is out of bounds']);
});

function requestPage() {
    const listeners = {};
    const page = { on(event, fn) { listeners[event] = fn; } };
    const fail = (url, errorText) => listeners.requestfailed({
        url: () => url,
        failure: () => (errorText === null ? null : { errorText }),
    });
    return { page, fail };
}

const GATE_URL = 'https://daslang.io/files/wasm-gate.js';

test('collectFailedRequests records the url and the net error of each failed request', () => {
    const { page, fail } = requestPage();
    const failed = [];
    collectFailedRequests(page, failed);
    fail(GATE_URL, 'net::ERR_CONNECTION_CLOSED');
    fail('https://daslang.io/x', null);
    assert.deepEqual(failed, [
        { url: GATE_URL, error: 'net::ERR_CONNECTION_CLOSED' },
        { url: 'https://daslang.io/x', error: '' },
    ]);
});

test('an artifact page collects its failed requests, and a new load forgets the old ones', async () => {
    const { page, fail } = requestPage();
    page.goto = async () => ({});
    const context = { async addInitScript() {}, async newPage() { return page; } };
    const artifacts = new Artifacts({ async newContext() { return context; } }, {});
    await artifacts.open();
    fail(GATE_URL, 'net::ERR_CONNECTION_RESET');
    assert.equal(artifacts.failedRequests.length, 1);
    await artifacts.load(ARTIFACT_URL);
    assert.deepEqual(artifacts.failedRequests, []);
});

function scriptedAttempts(outcomes) {
    let calls = 0;
    const attempt = async () => outcomes[calls++];
    return { attempt, calls: () => calls };
}

const DROPPED = [{ url: GATE_URL, error: 'net::ERR_CONNECTION_CLOSED' }];
const REFUSED = [{ url: GATE_URL, error: 'net::ERR_CONNECTION_REFUSED' }];
const failRow = (detail, failedRequests) => ({ status: 'FAIL', detail, failedRequests });
const passRow = { status: 'PASS', detail: '', failedRequests: [] };

test('a retryable row with a dropped request runs once more, and the second verdict stands', async () => {
    const { attempt, calls } = scriptedAttempts([
        { result: failRow('first', DROPPED), retryable: true },
        { result: passRow, retryable: false },
    ]);
    let result;
    await captureStderr(async () => { result = await retryRowOnDroppedRequest('Tree (benchmark)', attempt); });
    assert.equal(calls(), 2);
    assert.equal(result, passRow);
});

test('the row retry is spent once: a second dropped FAIL is the verdict', async () => {
    const second = failRow('second', DROPPED);
    const { attempt, calls } = scriptedAttempts([
        { result: failRow('first', DROPPED), retryable: true },
        { result: second, retryable: true },
        { result: passRow, retryable: false },
    ]);
    let result;
    await captureStderr(async () => { result = await retryRowOnDroppedRequest('Tree (benchmark)', attempt); });
    assert.equal(calls(), 2);
    assert.equal(result, second);
});

test('a retryable row whose failed request is not a drop is never run again', async () => {
    const first = failRow('first', REFUSED);
    const { attempt, calls } = scriptedAttempts([
        { result: first, retryable: true },
        { result: passRow, retryable: false },
    ]);
    const written = await captureStderr(async () => {
        assert.equal(await retryRowOnDroppedRequest('Tree (benchmark)', attempt), first);
    });
    assert.equal(calls(), 1);
    assert.deepEqual(written, []);
});

test('a retryable row with no failed request is never run again', async () => {
    const first = failRow('first', []);
    const { attempt, calls } = scriptedAttempts([
        { result: first, retryable: true },
        { result: passRow, retryable: false },
    ]);
    assert.equal(await retryRowOnDroppedRequest('Tree (benchmark)', attempt), first);
    assert.equal(calls(), 1);
});

test('a row that is not retryable is never run again, whatever its requests did', async () => {
    const first = failRow('wedge', DROPPED);
    const { attempt, calls } = scriptedAttempts([
        { result: first, retryable: false },
        { result: passRow, retryable: false },
    ]);
    const written = await captureStderr(async () => {
        assert.equal(await retryRowOnDroppedRequest('Tree (benchmark)', attempt), first);
    });
    assert.equal(calls(), 1);
    assert.deepEqual(written, []);
});

test('the row retry names the sample, the url and the net error on stderr', async () => {
    const { attempt } = scriptedAttempts([
        { result: failRow('first', DROPPED), retryable: true },
        { result: passRow, retryable: false },
    ]);
    const written = await captureStderr(() => retryRowOnDroppedRequest('Tree (benchmark)', attempt));
    assert.equal(written.length, 1);
    assert.match(written[0],
        /Tree \(benchmark\): request dropped, retrying the row: .*files\/wasm-gate\.js net::ERR_CONNECTION_CLOSED/);
});

const STALE = [{ url: 'https://daslang.io/from-the-row-before', error: 'net::ERR_CONNECTION_RESET' }];
const BOTH_TABS = [...DROPPED, ...REFUSED];

// Both tabs start with a request left over from the row before, and each loses
// one request when the sample is selected.
function tabsLosingRequests(over = {}) {
    const artifacts = { failedRequests: [...STALE], pageErrors: [], page: null, async blank() {}, async restart() {} };
    const pg = {
        failedRequests: [...STALE],
        pageErrors: [],
        page: null,
        restarts: 0,
        async selectMode() {},
        async selectSample() {
            this.failedRequests.push(...DROPPED);
            artifacts.failedRequests.push(...REFUSED);
        },
        async clearAndRun() {},
        async readOutput() { return []; },
        async readRunFrameProbe() { return null; },
        async reset() {},
        async restart() { this.restarts++; },
        ...over,
    };
    return { pg, artifacts };
}
const CONSOLE_ROW = {
    name: 'Tree (benchmark)',
    mode: 'interpreter',
    spec: { kind: 'console', action: 'run', stdout: '^ok', budget_ms: 2000, min_observe_ms: 0 },
    sample: {},
};
const attemptOn = ({ pg, artifacts }) => verifyAttempt(pg, artifacts, CONSOLE_ROW, 0, {}, Date.now());

test('a FAIL verdict carries the failed requests of both tabs and is retryable', async () => {
    const tabs = tabsLosingRequests({
        async readOutput() { return [{ text: 'runtime aborted: no gate', color: '' }]; },
    });
    const { result, retryable } = await attemptOn(tabs);
    assert.deepEqual(result.failedRequests, BOTH_TABS);
    assert.equal(retryable, true);
});

test('a PASS verdict carries no failed request and is not retryable', async () => {
    const tabs = tabsLosingRequests({ async readOutput() { return [{ text: 'ok', color: '' }]; } });
    const { result, retryable } = await attemptOn(tabs);
    assert.deepEqual(result.failedRequests, []);
    assert.equal(retryable, false);
});

test('a row that threw carries its failed requests and is not retryable', async () => {
    const tabs = tabsLosingRequests({ async clearAndRun() { throw new Error('frame-ready timed out'); } });
    const { result, retryable } = await attemptOn(tabs);
    assert.equal(result.status, 'FAIL');
    assert.equal(result.detail, 'frame-ready timed out');
    assert.deepEqual(result.failedRequests, BOTH_TABS);
    assert.equal(retryable, false);
    assert.equal(tabs.pg.restarts, 0);
});

test('a wedge carries its failed requests, rebuilds the tab and is not retryable', async () => {
    const wedge = Object.assign(new Error('page stopped answering evaluate'), { wedge: true });
    const tabs = tabsLosingRequests({ async readOutput() { throw wedge; } });
    const { result, retryable } = await attemptOn(tabs);
    assert.equal(result.status, 'FAIL');
    assert.equal(result.detail, 'wedge');
    assert.deepEqual(result.failedRequests, BOTH_TABS);
    assert.equal(retryable, false);
    assert.equal(tabs.pg.restarts, 1);
});

test('a row that threw before it lost a request carries none from the row before', async () => {
    const tabs = tabsLosingRequests({ async selectMode() { throw new Error('no engine radio'); } });
    const { result } = await attemptOn(tabs);
    assert.deepEqual(result.failedRequests, []);
});

// main() is behind an entry-point check so `node --test` can import this module.
// If that check ever reads false when the nightly spawns the file, the verify
// step exits 0 having verified nothing — green by construction, forever.
// `--help` returns before any fetch or browser launch, so this costs no network.
test('invoked directly, runner.mjs still reaches main()', async () => {
    const { stdout } = await run(process.execPath, [RUNNER, '--help']);
    assert.match(stdout, /^dasweb-verify browser leg/);
});
