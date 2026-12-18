options gen2
options no_aot
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require dastest/testing_boost public
require daslib/debugger
require daslib/jobque_boost
require daslib/fio
require daslib/rtti
require daslib/ast

var callback_entered : Atomic32?
var callback_release : Atomic32?
var callback_active : Atomic32?
var callback_overlap : Atomic32?

class CallbackThreadlockAgent : DapiDebugAgent {
    def override onTick() {
        callback_active |> set(1)
        callback_entered |> set(1)
        while ((callback_release |> get) == 0) {
            sleep(10u)
        }
        callback_active |> set(0)
    }
}

[export, pinvoke]
def configure_callback(var entered, release, active, overlap : Atomic32?) {
    callback_entered = entered
    callback_release = release
    callback_active = active
    callback_overlap = overlap
}

[export, pinvoke]
def probe_callback_overlap() {
    if ((callback_active |> get) != 0) {
        callback_overlap |> set(1)
    }
}

def setup_callback_agent(_ctx : Context) {
    install_new_debug_agent(new CallbackThreadlockAgent(), "callback_threadlock_test")
}

[test(description = "a debug-agent callback and a pinvoke into the same context are serialized by one context lock")]
def test_callback_and_pinvoke_are_serialized(t : T?) {
    t |> run("debug-agent callback and pinvoke share the context lock") @(t : T?) {
        fork_debug_agent_context(@@setup_callback_agent)
        var entered = atomic32_create()
        var release = atomic32_create()
        var active = atomic32_create()
        var overlap = atomic32_create()
        var tick_done = atomic32_create()
        let agent_context = unsafe(addr(get_debug_agent_context("callback_threadlock_test")))
        unsafe(invoke_in_context(
            *agent_context,
            "configure_callback",
            entered,
            release,
            active,
            overlap))
        with_job_que() {
            new_thread() @() {
                tick_debug_agent("callback_threadlock_test")
                tick_done |> set(1)
            }
            while ((entered |> get) == 0) {
                sleep(10u)
            }
            let refused = !unsafe(try_invoke_in_context(*agent_context, "probe_callback_overlap"))
            t |> success(refused, "a pinvoke is refused while the callback holds the context lock")
            t |> equal(overlap |> get, 0)
            release |> set(1)
            while ((tick_done |> get) == 0) {
                sleep(10u)
            }
            let ran = unsafe(try_invoke_in_context(*agent_context, "probe_callback_overlap"))
            t |> success(ran, "a pinvoke runs once the callback returned")
        }
        t |> equal(overlap |> get, 0)
        delete_debug_agent_context("callback_threadlock_test")
        unsafe {
            atomic32_remove(entered)
            atomic32_remove(release)
            atomic32_remove(active)
            atomic32_remove(overlap)
            atomic32_remove(tick_done)
        }
    }
}

[test(description = "an agent a context installs into itself goes away with that context")]
def test_agent_goes_with_its_context(t : T?) {
    var inscope access <- make_file_access("")
    let src = ("options gen2\nrequire daslib/debugger\n"
        + "class OriginAgent : DapiDebugAgent \{ tag : int = 1; \}\n[init]\n"
        + "def install_agent() \{\n"
        + "    install_new_debug_agent(new OriginAgent(), \"agent_origin_self\")\n\}\n")
    set_file_source(access, "agent_origin.das", src)
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.ignore_shared_modules = true
            compile_file("agent_origin.das", access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "the fixture compiles: {issues}")
                return if (!ok)
                simulate(program) $(sok; _ctx; serrors) {
                    t |> success(sok, "the fixture simulates: {serrors}")
                    let installed = has_debug_agent_context("agent_origin_self")
                    t |> success(installed, "the agent is installed while its context lives")
                }
            }
        }
    }
    let gone = !has_debug_agent_context("agent_origin_self")
    t |> success(gone, "the agent is gone once its context is released")
}
