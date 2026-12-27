options gen2
options indenting = 4
options no_aot

module testing_support shared

require daslib/rtti
require daslib/ast
require strings
require math
require daslib/fio

var private g_test_temp_dir : string

//! A directory only this context writes to - created on the first
//! call, removed with everything in it when the context ends. A
//! thread or job context gets its own.
def public test_temp_dir() : string {
    if (empty(g_test_temp_dir)) {
        let made = create_temp_directory_result("dastest_")
        if (!(made is value)) {
            panic("test_temp_dir: {unsafe(made.error)}")
        }
        g_test_temp_dir = unsafe(made.value)
    }
    return g_test_temp_dir
}

[finalize]
def private remove_test_temp_dir {
    rmdir_rec(g_test_temp_dir)
}

//! The panic a block raises, as text ("" when it returns): a refusal
//! cell reads the message it holds.
def public panic_text(blk : block<() : void>) : string {
    var why = ""
    try {
        invoke(blk)
    } recover {
        why = this_context().last_exception |> rtrim
    }
    return why
}

//! The relative-tolerance float compare of a fastmath (GPU,
//! flattened) result against its oracle.
def public fapprox(x, y : float) : bool => abs(x - y) <= 1e-4 * max(1.0, max(abs(x), abs(y)))

//! Whether `file_path` compiles, and the text the compile leaves:
//! its errors and its log lines. It runs under a thread-locked
//! context, and none of the file's code runs.
def public compile_issues(file_path : string) : tuple<ok : bool; issues : string> {
    var inscope access <- make_file_access("")
    return compile_issues(file_path, access)
}

//! `compile_issues` reading its files through `access`, which can
//! carry sources set with `set_file_source`.
def public compile_issues(file_path : string;
                          var access : smart_ptr<FileAccess>) : tuple<ok : bool; issues : string> {
    var compiled = false
    var text = ""
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok, _program, issues) {
                compiled = ok
                text := issues
            }
        }
    }
    return (ok = compiled, issues = text)
}

//! Whether `file_path` compiles and simulates, and the text of the
//! step that fails. Its init code runs, and no other function of it.
def public simulate_issues(file_path : string) : tuple<ok : bool; issues : string> {
    var simulated = false
    var text = ""
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            compile_file(file_path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                if (!ok) {
                    text := issues
                    return
                }
                simulate(program) $(sok; _context; serrors) {
                    simulated = sok
                    text := serrors
                }
            }
        }
    }
    return (ok = simulated, issues = text)
}

//! a Debug host runs a child several times slower, so its deadline
//! triples there, never past five minutes
def public child_deadline(seconds : float) : float =>
    shared_module_extension() == "_debug.shared_module" ? min(seconds * 3.0, 300.0) : seconds

//! Run `blk` with each ``(name, value)`` of `pairs` set in the
//! process environment, in order, then put the environment back
//! exactly: the pairs are undone in reverse, so a name listed twice
//! ends as it began, a variable that was absent is removed again, and
//! one that was present gets its earlier value.
def public with_env_variables(pairs : array<tuple<name : string; value : string>>;
                              blk : block<() : void>) {
    var before : array<tuple<name : string; present : bool; value : string>>
    before |> reserve(length(pairs))
    for (p in pairs) {
        let present = has_env_variable(p.name)
        before |> push((name = p.name, present = present, value = get_env_variable(p.name)))
        set_env_variable(p.name, p.value)
    }
    invoke(blk)
    while (!empty(before)) {
        let was = before |> back()
        if (was.present) {
            set_env_variable(was.name, was.value)
        } else {
            unset_env_variable(was.name)
        }
        before |> pop()
    }
}
