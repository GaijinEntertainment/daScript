options gen2
options debugger
//! AOT code takes no steps and keeps no interpreter frames: both
//! tests would fail
options no_aot

require dastest/testing_boost public
require daslib/debugger
require daslib/ast
require daslib/rtti
require jit
require math
require daslib/strings_boost

//! the program takes steps and keeps its frames as the interpreter
//! does: interpreted, or under the x86-64 JIT of dasAsm; the LLVM JIT
//! keeps no frames and takes no steps
def private steps_like_the_interpreter() : bool =>
    !jit_enabled() || jit_driver() == "just_in_time_x64_asm"

var g_steps : array<int>

class StepAgent : DapiDebugAgent {
    def override onSingleStep(var ctx : Context; at : LineInfo) : void {
        g_steps |> push(int(at.line))
    }
}

var g_agent_ready : bool = false

def setup_step_agent(_ctx : Context) {
    install_new_debug_agent(new StepAgent(), "debugger_steps")
}

def ensure_step_agent() {
    if (!g_agent_ready) {
        fork_debug_agent_context(@@setup_step_agent)
        g_agent_ready = true
    }
}

[export, pinvoke]
def take_steps(var result : array<int>?) {
    *result <- g_steps
}

//! a block made in another function runs in that function's frame
[never_inline]
def run_block(blk : block<(v : int) : void>; v : int) {
    let twice = v * 2
    invoke(blk, twice)
}

[never_inline]
def stepped(n : int) : int {
    set_single_step(this_context(), true)
    var s = 0
    for (i in range(n)) {
        s += i
    }
    var w = 0
    while (w < 2) {
        w++
    }
    if (s > 100) {
        s = 0
    } else {
        s += w
    }
    var total = 0
    let add = $(v : int) {
        total += v
    }
    invoke(add, s)
    run_block(add, 1)
    {
        total += 10
    } finally {
        total += 100
    }
    set_single_step(this_context(), false)
    return total
}

[test(description = "under the debugger every statement, loop iteration, taken branch and block statement is a step, on the lines the interpreter steps on")]
def test_steps(t : T?) {
    if (!steps_like_the_interpreter()) {
        t |> skip("the LLVM JIT takes no steps")
        return
    }
    if (jit_enabled()) {
        t |> success(is_jit_function(@@stepped), "stepped runs native code")
        t |> success(!has_jit_fastpath(@@stepped), "a call from C++ goes through its node")
    }
    ensure_step_agent()
    t |> equal(stepped(3), 117)
    var steps : array<int>
    unsafe {
        invoke_in_context(get_debug_agent_context("debugger_steps"), "take_steps", addr(steps))
    }
    t |> success(!empty(steps), "the agent saw steps")
    let from_first <- [for (s in steps); s - steps[0]]
    t |> equal(join(from_first, " "), "0 1 2 2 2 4 5 6 6 8 11 13 14 17 15 18 -7 -6 15 19 20 22 24")
}

struct Pair {
    a : int
    b : int
}

class FrameWalker : DapiStackWalker {
    rows : array<string>
    def override canWalkArguments : bool => true
    def override canWalkVariables : bool => true
    def override canWalkOutOfScopeVariables : bool => false
    def override onBeforeCall(pp : Prologue; sp : void?) : void {}
    def override onCallAOT(pp : Prologue; fileName : string#) : void {}
    def override onCallJIT(pp : Prologue; fileName : string#) : void {}
    def override onCallAt(pp : Prologue; info : FuncInfo; at : LineInfo) : void {
        rows |> push("call {info.name}")
    }
    def override onCall(pp : Prologue; info : FuncInfo) : void {
        rows |> push("call {info.name}")
    }
    def override onAfterPrologue(pp : Prologue; sp : void?) : void {}
    def override onArgument(info : FuncInfo; index : int; vinfo : VarInfo; arg : float4) : void {
        if (vinfo.basicType == Type.tInt) {
            let value = sprint_data(arg, type_info(vinfo), print_flags.singleLine)
            rows |> push("arg {vinfo.name}={value}")
        }
    }
    def override onBeforeVariables : void {}
    def override onVariable(inf : FuncInfo; vinfo : LocalVariableInfo; arg : void?;
                            inScope : bool) : void {
        if (inScope && (vinfo.basicType == Type.tInt || vinfo.basicType == Type.tStructure)) {
            let value = sprint_data(arg, type_info(vinfo), print_flags.singleLine)
            rows |> push("var {vinfo.name}={value}")
        }
    }
    def override onAfterCall(pp : Prologue) : bool => true
    def override onCorruptStack(pp : Prologue) : void {
        rows |> push("corrupt")
    }
}

[never_inline]
def walk_from_here(k : int; var walker : FrameWalker?) : int {
    make_stack_walker(walker) $(adapter) {
        adapter |> walk_stack(this_context(), LineInfo())
    }
    return k + 1
}

[never_inline]
def walked(n : int; var walker : FrameWalker?) : int {
    var s = 0
    for (i in range(n)) {
        s += i
    }
    let p = Pair(a = s, b = n)
    let made = @(k : int) : Pair {
        return Pair(a = k, b = k + 1)
    }
    let q = invoke(made, s)
    return walk_from_here(s + p.b + q.b - q.a - 1, walker)
}

[never_inline]
def two_positions() : int2 {
    let a = frame_position()
    let b = frame_position()
    return int2(a, b)
}

[test(description = "under the debugger a stack walk sees walk_from_here and walked with their int arguments, the locals of walked in scope at the call and not its loop variable, and no frame reads as corrupt; a builtin that takes the place of its call gets the call's frame position")]
def test_stack_walk(t : T?) {
    if (!steps_like_the_interpreter()) {
        t |> skip("the LLVM JIT keeps no interpreter frames")
        return
    }
    if (jit_enabled()) {
        t |> success(is_jit_function(@@walked), "walked runs native code")
    }
    var walker = new FrameWalker()
    t |> equal(walked(3, walker), 7)
    let at = find_index(walker.rows, "call walk_from_here")
    t |> success(at >= 0, "the walk sees walk_from_here: {walker.rows}")
    if (at >= 0) {
        let seen <- [for (i in range(at, min(at + 6, length(walker.rows)))); walker.rows[i]]
        t |> equal(join(seen, "; "),
                   "call walk_from_here; arg k=6; call walked; arg n=3; var s=3; var p=( 3, 3)")
    }
    t |> success(!has_value(walker.rows, "corrupt"), "no frame reads as corrupt")
    let positions = two_positions()
    t |> success(positions.x > 0 && positions.y > positions.x,
                 "frame_position gets each call's own position: {positions}")
    unsafe {
        delete walker
    }
}
