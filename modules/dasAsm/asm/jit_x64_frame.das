options gen2
options no_aliasing = false
options indenting = 4

module jit_x64_frame shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_map public
require asm/jit_x64_unwind public
require asm/jit_x64_externs public
require daslib/jit_type_info public
require daslib/ast_boost
require daslib/math_boost
require daslib/rtti
require jit
require math

//! where a value lives between the node that makes it and the node
//! that consumes it
enum LocKind {
    none
    reg
    mem
    imm
    flags
    //! in memory behind a pointer: the pointer is in `reg`, or stored at
    //! `mem` when `reg` is none
    ind
    //! something kept in the blob at the label `then_id`: the address of
    //! a source place or of a string's
    place
            //! bytes, or with `fp` set the 16 bytes of a vector constant
}

struct Loc {
    kind : LocKind = LocKind.none
    reg : Reg = Reg.none
    mem : Mem = Mem()
    imm : int64 = 0l
    cond : Cond = Cond.e
    //! width of the value in memory; a general register holds it at 32
    //! bits or more
    bits : int = 0
    //! a float or a double: its register is an xmm one, and as `imm` it
    //! is the bit pattern
    fp : bool = false
    //! 2 for a float2, whose 8 bytes move the way a double does; 0 for a
    //! scalar
    lanes : int = 0
    //! flags of a float `==` or `!=`, where parity says the operands did
    //! not compare
    unordered : bool = false
    //! a label to bind once the branch on this condition is emitted:
    //! where `||` goes when true
    then_id : int = -1
    slot : int = -1     //! the frame slot this value owns, freed when the value is consumed
    //! the register is a variable's home: no consumer takes it for its
    //! own. With `stores` the use writes the variable; without, it is a
    //! read that has not happened yet
    homed : bool = false
    stores : bool = false
    offset : int = 0    //! of `ind`: how far past the pointer the value sits
}

struct IfLabels {
    otherwise : Label = Label()
    done : Label = Label()
    has_else : bool = false
    //! where both arms of a ternary leave the result: a pinned pool
    //! register,
    reg : Reg = Reg.none
    slot : int = -1         //! or a frame slot when the pool had none
    wide_at : Mem = Mem()   //! or, for a wide vector that rides, bytes of the frame
}

//! where a condition that feeds a branch sends each outcome; without
//! `has_true` a true one falls through
struct Targets {
    on_false : Label = Label()
    on_true : Label = Label()
    has_true : bool = false
}

//! one `&&` or `||`: only one side may run, so it is a fork inside an
//! expression
struct Logic {
    is_or : bool = false
    value : bool = false        //! not under a branch: the answer becomes 0 or 1 in a register
    //! an `||` nobody gave a true target makes its own, bound by the
    //! consumer's branch
    made_true : bool = false
    targets : Targets = Targets()
    right : Label = Label()     //! where the right side of an `||` starts
    on_true : Label = Label()
}

struct Loop {
    top : Label = Label()
    test : Label = Label()
    next : Label = Label()      //! where `continue` goes
    done : Label = Label()      //! where `break` goes
    //! a `for` runs over `count` sources, kept from `first` in the
    //! frame's `loop_sources`
    first : int
    count : int
    //! some source is an iterator or a string: every source is then
    //! stepped and tested
    ordered : bool
    //! the one source is a range whose variable the body never reads:
    //! its register holds the rounds left, and the bottom of the loop
    //! takes one off and goes round until none is left
    counts_down : bool
                                //! in its turn, since stepping one has effects the next must not
                                //! run ahead of
}

enum SourceKind {
    //! a range, or the elements of an array: a counter in the loop
    //! variable against a limit
    counter
    sequence    //! an iterator: the runtime's first and next write the loop variable
    text        //! the characters of a string, up to its zero
}

//! one source of a `for`: its loop variable counts from the source's
//! start to its end
struct LoopSource {
    kind : SourceKind = SourceKind.counter
    //! the slot holding an iterator's address, or the address of a
    //! string's next character
    held : int = -1
    counter : Mem = Mem()
    //! what the counter starts at, kept aside until every source of the
    //! loop was evaluated
    start : Loc = Loc()
    limit : Loc = Loc()
    step : int = 1
    //! 64 for a 64-bit range, and when the counter is the address of an
    //! array element
    bits : int = 32
    //! an unsigned range or an address: the test at the bottom compares
    //! as unsigned
    is_unsigned : bool = false
    unlock : int = -1           //! the slot holding the address of a dynamic array this loop locked
    unlock_failed : Label = Label() //! where its unlock goes when the array does not fit
    //! the register the counter lives in, when the plan gave the loop
    //! variable one; `counter` is its memory otherwise
    reg : Reg = Reg.none
    call_free : bool = false    //! that register is one a call changes
    only_counts : bool = false  //! the body never reads the loop variable
    at : Label = Label()        //! the loop's source place, for the lock and unlock calls
}

//! what a function sets aside while one of its block bodies compiles
//! an inner block with a finally section, while it is open. Every way
//! out of the block runs the section: the way out stores which it is
//! in `selector` and jumps to `entry`, and the code after the section
//! goes on from there
struct FinalBlock {
    entry : Label = Label()
    //! a slot: 0 the block ran to its end, 1 a return, 2 a break, 3 a
    //! continue, 4 and up a goto
    selector : int = -1
    loop_depth : int        //! how many loops were open when the block was: those are around it
    //! which ways out some code took, so only those are told apart after
    //! the section
    returns : bool
    breaks : bool
    continues : bool
    //! the labels, by index, a goto through the section goes on to: way
    //! out 4 + the index
    gotos : uint64
}

//! the labels a block declares, while the block is open: `count` of
//! them from `first` in the visitor's two lists, with how many loops
//! and inner finally sections were open around the block
struct LabelScope {
    body : uint64
    first : int
    count : int
    loop_depth : int
    final_depth : int
}

//! a variable that lives in a register, and the body that gave it
//! the register
struct Home {
    reg : Reg = Reg.none
    body : uint64
    call_free : bool    //! a pool register, which a call changes
    //! the variable of a `for` over a range that the body never reads
    only_counts : bool
    //! the read of the variable a call takes as an argument, after which
    //! nothing reads it: its register is the call's to change. 0 for a
    //! variable that lives to the end of its last statement
    ends_at : uint64
}

//! a value on its way to a register of a call: where it is now, and
//! whether the register gets the value or its address
struct Staged {
    l : Loc = Loc()
    by_address : bool
    dest : Reg = Reg.none
}

struct Activation {
    saves : array<Reg>
    call_free_live : int
    block_result : int = -1
    spliced : array<Label>
    spliced_finals : array<int>
    label_scopes : array<LabelScope>
    owner : uint64[32]
    slots : array<bool>
    loop_stack : array<uint64>
    final_stack : array<FinalBlock>
    result_parked : Mem = Mem()
    max_args : int
    frame_at : int
    epilogue : Label = Label()
    statement : uint64
    handled : uint64
    this_block : uint64
    checks_from : int
}

//! a block literal: the label of its body's code, the label after it,
//! and its block in the frame
struct BlockInfo {
    //! where the function's frame keeps the address of this block's
    //! arguments while it runs
    args_home : Mem = Mem()
    before : int = -1           //! the body's slot holding what was there before
    //! names the data a block annotation left for the block, 0 when there
    //! is none
    data_id : uint64
    body : Label = Label()
    over : Label = Label()
    home : Mem = Mem()
    made : ExprMakeBlock const?     //! the block literal, none for an arm of a try
}

//! how a `return`, a `break` or a `continue` inside an arm of a try
//! leaves it. The arm is a block the runtime calls, with no loop or
//! function of its own to leave: it writes which of the three into
//! `flag` - 1, 2, 3 - and ends, and the code after the try takes the
//! exit from where the loop and the function are. A returned value
//! waits in `value`
struct ArmExit {
    flag : Mem = Mem()
    value : Mem = Mem()
    has_return : bool
    has_break : bool
    has_continue : bool
}

//! a source place kept in the blob, for a runtime call that reports
//! where it was made
struct Place {
    target : Label = Label()
    at : int        //! offset of the LineInfo bytes in `places`
}

//! a branch out of the code to a stub at its end: a failed check
//! raises `text` at the source place `at`, a keep-alive count comes
//! back
struct Check {
    target : Label = Label()
    text : string
    at : int        //! offset of the place's LineInfo bytes in `places`
    //! 1 or 2 for a lock or an unlock that did not fit the array in rcx:
    //! the runtime's own is called for its panic, in place of `text`
    lock : int
    //! set only for a keep-alive count: where the code goes on after
    //! the hook
    back : Label = Label()
}

//! a way out of the function laid after its code: the value to return
//! and the label a branch takes to it
struct ReturnStub {
    target : Label = Label()
    value : Loc = Loc()
}

//! a das function that compiled code calls: its name, and the hash
//! the context knows it by
struct Callee {
    name : string
    mnh : uint64
    by_value : bool     //! its result is built at an address the caller passes
    wide : bool         //! its result is a wide vector, written through that address
    //! its native entry, and how each parameter reaches it
    shape : NativeShape = NativeShape()
    params : array<NativeParam>
}

//! a string constant with a zero byte inside it: its bytes are kept
//! as they are, each such constant its own
struct TextBytes {
    target : Label = Label()
    bytes : array<uint8>
}

//! a 16-byte constant kept in the blob, for a vector too wide to be
//! an immediate
struct WideConst {
    target : Label = Label()
    lanes : uint[4]
}

//! bytes of the blob's data area, laid at install after the code's
//! pages: an address the code reads, a description of a type, a
//! source place. Code reaches them by their labels, so no address
//! sits in the code itself
struct DataRecord {
    target : Label = Label()
    bytes : array<uint8>
    //! where in `bytes` an 8-byte word holds the address of a label of
    //! the blob, and the label
    label_addresses : array<tuple<at : int; target : Label>>
    map_name : string
    //! for a slot, what the address it holds stands for
    slot_id : ExternId
    //! for a source place, the file its `LineInfo` names
    place_file : string
}

//! where a global variable lives: its offset in the context's block
//! of globals, or in the block of shared ones
struct GlobalSlot {
    offset : int = -1
    is_shared : bool = false
}

//! every function of one program in one blob, a label per function
struct JitProgram {
    a : Asm
    entries : table<uint64; Label>
    //! by function, its native entry: the one that takes its parameters
    //! in registers. `entries` then holds the wrapper beside it, which
    //! the interpreter calls
    natives : table<uint64; Label>
    //! the native entry of each function a call or a compile asked
    //! about, laid out once
    shapes : table<uint64; NativeShape>
    shape_params : table<uint64; array<NativeParam>>
    texts : table<string; Label>
    called : table<uint64; Callee>      //! every das function some compiled function calls
    wide : array<WideConst>
    text_bytes : array<TextBytes>
    records : array<DataRecord>
    //! by address, the record holding an address the code reads
    address_slots : table<uint64; Label>
    //! the runtime's descriptions of types the program asked for, and by
    //! the index of a record of them, the blob's copy of it
    type_graph : TypeInfoGraph
    rtti_copies : table<int; Label>
    //! the code holds an address of this process, so it is not saved
    holds_process_address : bool
    //! where install laid each slot and each source place, and the
    //! frame table: what a saved blob fills in on load
    laid_slots : array<tuple<at : int; id : ExternId>>
    laid_places : array<tuple<at : int; file : string>>
    unwind_at : int
    unwind_records : int
    //! the labels bound when the program is installed: entries, texts,
    //! constants, the records of the data area
    late : table<int>
    //! the context the program is compiled for; jit_globals sets it
    ctx : Context?
    //! the program being compiled, when the JIT runs as its simulate step
    program : Program?
    //! how deep calls of functions without a frame may nest, 0 when
    //! nothing counts them
    fast_cap : uint
    framed_cap : uint                   //! the same for calls of functions with a frame
    //! how many bytes of machine stack native code may use below the
    //! entry C++ came in at, 0 when nothing checks
    stack_size : uint
    compiled : array<Function?>
    //! a float3 in memory loads as 16 unaligned bytes instead of 8 + 4:
    //! it reads 4 bytes past the value.
    //! the SIMD level whose order of additions the lane sums follow
    //! outside `options strict_math`: the runtime's own, so that they
    //! give its bits; a test sets another
    vecmath_sse : int = DAS_VECMATH_SSE
    //! the runtime rounds a product and a sum once, as one FMA
    //! instruction, in `mad` and in the `v_madd` steps of sin, cos, tan
    //! and tanh; code that gives their bits fuses the same ones
    vecmath_fma : bool = math_is_fused()
    //! the runtime's sin and cos, where it does not fuse, take
    //! q * pi/2 off in three steps, not two
    vecmath_sincos_split : bool = DAS_VECMATH_SINCOS_SPLIT
    vec3_ldu : bool = false
                                        //! The default of every function; hint(vec3_ldu) on a
                                        //! function sets its own
    //! every global of the context by the hash of its mangled name;
    //! jit_globals fills it
    globals : table<uint64; GlobalSlot>
    global_of : table<uint64; GlobalSlot>   //! the globals already looked up, by variable
    //! the C convention the code is compiled for: Windows', else System V
    win64 : bool = host_is_win64()
    //! the CPU features the code may use; with `avx` every vector
    //! instruction takes the VEX encoding. A test sets another
    features : CpuFeatures = host_features()
    plan_usec : int     //! how long planning the functions took
    replanned : int     //! functions planned a second time
    address_reads : int     //! reads of a variable that holds an address from its register
    forked_returns : int    //! returns of a `?:` whose first arm leaves by the one branch
    by_lanes : int      //! vectors built, picked or shifted a lane at a time
    //! under Windows, every frame laid down and every stretch of code by
    //! its frame
    unwind_frames : array<UnwindFrame>
    unwind_ranges : array<UnwindRange>
    dump : bool = false                 //! keep a row in `map` for everything laid down in the blob
    //! the head of a loop and a label a goto jumps to start at a multiple
    //! of this many bytes; 1 leaves them where they fall
    align : int = DEFAULT_ALIGN
    //! every function starts at a multiple of this many bytes; 1 leaves
    //! it right after the one before
    function_align : int = DEFAULT_FUNCTION_ALIGN
    map : array<MapRow>
    //! with `dump`, the name of every runtime address the code loads
    externs : table<uint64; string>
    //! by function, the slot of a bound extern whose library loads at
    //! its first call: the runtime fills it then
    extern_slots : table<uint64; Label>
    //! the program runs under the debugger or the profiler: each function
    //! keeps its locals in the frame the interpreter's call pushed on the
    //! context stack, every das call and block invoke goes the
    //! interpreter's way, and each statement calls the step routine
    debug_frames : bool = false
    //! by called function, the code that hands a call to the interpreter
    //! with the call's place
    debug_thunks : table<uint64; Label>
    //! the step routine, and its twin that steps on every statement of a
    //! loop body, laid at install
    step_entry : Label = Label()
    step_force_entry : Label = Label()
    //! the `keep_alive` policy: native code counts its rounds
    keep_alive : bool = false
    //! the routine that calls the host's hook, laid at install
    keep_alive_entry : Label = Label()
}

//! the step routine, made on first use: `force` for a statement of a
//! loop body
def step_routine(var prog : JitProgram; force : bool) : Label {
    if (prog.step_entry.id < 0) {
        prog.step_entry = late_label(prog)
        prog.step_force_entry = late_label(prog)
    }
    return force ? prog.step_force_entry : prog.step_entry
}

def private keep_alive_routine(var prog : JitProgram) : Label {
    if (prog.keep_alive_entry.id < 0) {
        prog.keep_alive_entry = late_label(prog)
    }
    return prog.keep_alive_entry
}

//! the code that hands a call of `fun` to the interpreter, under the
//! debugger
def debug_thunk_of(var prog : JitProgram; fun : uint64) : Label =>
    late_of(prog, prog.debug_thunks, fun)

def align(var r : DataRecord; to : int) {
    r.bytes |> resize(round_up(length(r.bytes), to))
}

[arch(at = "../ARCHITECTURE.md#runtime-records")]
def put(var r : DataRecord; v : auto(TT)) {
    let size = typeinfo sizeof(v)
    align(r, size)
    let at = length(r.bytes)
    r.bytes |> resize(at + size)
    unsafe {
        *addr<TT -const?>(r.bytes[at]) = v
    }
}

//! the address of the label `l`, or null for a label never made
def put_address(var r : DataRecord; l : Label) {
    align(r, 8)
    if (l.id >= 0) {
        r.label_addresses |> push((at = length(r.bytes), target = l))
    }
    put(r, 0ul)
}

def addresses_record(var prog : JitProgram; labels : array<Label>; map_name : string) : Label {
    let l = late_label(prog)
    var r = DataRecord(target = l, map_name = map_name)
    for (x in labels) {
        r |> put_address(x)
    }
    prog.records |> emplace(r)
    return l
}

//! the 8-byte record of `value`, the address `id` stands for, made
//! once per `k` of `tab`
def private word_of(var prog : JitProgram; var tab : table<auto(KT); Label>; k : KT; id : ExternId;
                    value : uint64) : Label {
    return late_of(prog, tab, k) $(l) {
        var r = DataRecord(target = l, map_name = extern_name(id), slot_id = id)
        r |> put(value)
        prog.records |> emplace(r)
    }
}

//! the slot of the late-bound extern `func`: null until its first
//! call fills it
def extern_slot(var prog : JitProgram; func : Function const?) : Label =>
    word_of(prog, prog.extern_slots, intptr(func),
            late_extern(func), 0ul)

//! the 8-byte slot of the address `id` stands for; one record an
//! address
[arch(at = "../ARCHITECTURE.md#data-area")]
def runtime_slot(var prog : JitProgram; id : ExternId) : Mem {
    let address = extern_address(prog.ctx, id)
    if (address == null) {
        panic("jit_x64: {extern_name(id)} has no address in this process")
    }
    if (prog.dump) {
        prog.externs |> insert(intptr(address), extern_name(id))
    }
    return mem(word_of(prog, prog.address_slots, intptr(address), id, intptr(address)))
}

//! the register the integer argument `i` of a C call travels in, or
//! none when it goes on the stack
def c_reg(prog : JitProgram; i : int; bits : int = 64) : Reg {
    if (prog.win64) {
        return i < length(WIN64_ARGS) ? gp(bits, WIN64_ARGS[i]) : Reg.none
    }
    return i < length(SYSV_ARGS) ? gp(bits, SYSV_ARGS[i]) : Reg.none
}

//! where the argument `i` of a C call goes when it travels on the
//! stack
def c_stack(prog : JitProgram; i : int) : Mem =>
    (prog.win64 ? mem(Reg.rsp, WIN64_SHADOW + 8 * (i - length(WIN64_ARGS)))
        : mem(Reg.rsp, 8 * (i - length(SYSV_ARGS))))

//! where the arguments of a das call start, from rsp: above what a C
//! callee may write and the stack arguments the frame keeps room for
def out_base(prog : JitProgram) : int => prog.win64 ? WIN64_SHADOW + 8 * WIN64_STACK_ARGS : 0

//! a label that is bound when the program is installed, not by the
//! function that first names it
def late_label(var prog : JitProgram) : Label {
    let l = new_label(prog.a)
    prog.late |> insert(l.id)
    return l
}

//! a row of the map for what the next byte of the blob starts
def note(var prog : JitProgram; kind : MapKind; name : string; at : string = "") {
    return if (!prog.dump)
    prog.map |> push(MapRow(offset = length(prog.a.code), kind = kind, name = name, at = at))
}

//! a copy or a zeroing of this many bytes or more is a loop instead
//! of one instruction pair a 16 bytes
let LOOP_BYTES = 256

//! general registers a value may live in: caller-saved, so a call
//! spills them and the prologue saves none
let POOL = fixed_array(8, 9, 10, 6, 7)

//! xmm registers a float may live in; xmm0 and xmm1 are scratch, and
//! every one of them is caller-saved
let XPOOL = range(2, 16)

//! where a pointer is loaded for the one instruction that reaches
//! through it; never holds a value
let ADDR = Reg.r11

//! the header of a dynamic array: the data pointer, then the 64-bit
//! size
let ARRAY_DATA = 0
let ARRAY_SIZE = 8
//! and its lock: the mark an array carries while it is locked, how
//! many times it is, and the flags that exempt one from locking
let ARRAY_MARK = 24
let ARRAY_LOCK = 28
let ARRAY_FLAGS = 32

let ARGS = Reg.rbx
//! the context, in all compiled code: an entry C++ calls saves the
//! register and loads it, a native entry finds the context there
let CTX = Reg.r12
//! the base of the slots: under the locals in a function, the top of
//! its own frame in a block body
let SLOTS = Reg.r13
//! the arguments of the block whose body is running
let BLOCK_ARGS = Reg.r14
//! under the debugger, the frame the interpreter pushed on the
//! context stack: the locals are at its offsets
let FRAME = Reg.r15
//! the registers a variable may live in for its whole scope. The
//! first KEPT_HOMES every callee keeps, so a call leaves them alone,
//! and a body saves the ones its variables use. A block body has its
//! arguments in r14, the arguments of its function in rbx and its own
//! slots off r13, so it has r15 alone; a function has rbx when its
//! own arguments are in its frame, which is when it has a native
//! entry. The rest are pool registers: only a variable with no call
//! in its scope takes one, and the pool goes without it for that body
let HOMES = fixed_array(14, 3, 13, 15, 6, 7)
let KEPT_HOMES = 4

//! where the head of a loop and a goto's label are put unless the
//! program or the loop says otherwise. Sixteen bytes is what the
//! measurements picked: the interpreter loop of the Lua port runs 4
//! to 10% faster than unaligned, and at 64 the padding costs it all
//! back
let DEFAULT_ALIGN = 16

//! where a function starts unless the program says otherwise. Left
//! where it falls, how fast a small function runs depends on the
//! length of the code before it
let DEFAULT_FUNCTION_ALIGN = 16

//! a range loop whose variable the body never reads counts its rounds
//! down to zero in one register; false keeps the counter that steps
//! up to the limit
let COUNT_DOWN_LOOPS = true

//! why a function is planned again without the pool registers of
//! HOMES: the emitter met a call the plan had not counted
let CALL_NOT_PLANNED = "a call where the plan saw none"

//! true for a type whose values live in an xmm register: a float, a
//! double, and a vector of two to four 32-bit lanes
def lives_in_xmm(t : TypeDeclPtr) : bool {
    let b = t.baseType
    return (b == Type.tFloat || b == Type.tDouble
        || (getVectorElementCount(b) != 0 && !is_range(t)))
}

//! true for one of the four range types
def is_range(t : TypeDeclPtr) : bool {
    let b = t.baseType
    return b == Type.tRange || b == Type.tURange || b == Type.tRange64 || b == Type.tURange64
}

//! true for a whole number of 32 or 64 bits, under any name a value
//! of one has in a register
def is_whole(t : TypeDeclPtr) : bool {
    let b = value_base(t)
    return b == Type.tInt || b == Type.tUInt || b == Type.tInt64 || b == Type.tUInt64
}

//! a range a builtin makes from whole numbers gives a loop its ends
//! directly: no range value is built
def range_ends_direct(source : Expression const?) : bool {
    return false if (!(source is ExprCall) || !is_range(source._type))
    let c = source as ExprCall
    return false if (c.func == null || !c.func.flags.builtIn)
    for (arg in c.arguments) {
        return false if (scalar_bits(arg._type) == 0 || is_fp(arg._type))
    }
    return true
}

//! true for a number of bytes code can be aligned to: a power of two
//! up to 4096, the rule the LLVM JIT holds a loop's hint to
def is_alignment(n : int) : bool => n >= 1 && n <= 4096 && (n & (n - 1)) == 0

//! the number an integer constant of `bits` bits stands for
def constant_value(imm : int64; bits : int; sx : bool) : int64 {
    return imm if (bits == 64)
    return (sx ? int64(int(imm)) : int64(uint(imm))) if (bits == 32)
    let cut = 64 - bits
    return sx ? (imm << int64(cut)) >> int64(cut) : imm
}

//! true for a variable that can live in a register: a whole number of
//! 32 or 64 bits, a pointer, or a value of an xmm register, that
//! every use reads or stores in place
def wants_home(arg : Variable const?; passed : bool = false) : bool {
    let t = arg._type
    return false if (arg.flags.aliasCMRES || arg.flags.init_via_move)
    //! the address a variable holds is never itself taken, so nothing
    //! keeps it in memory
    return true if (holds_address(arg, passed))
    let pointer = t.baseType == Type.tPointer && !t.flags.smartPtr
    return ((is_whole(t) || pointer || lives_in_xmm(t)) && scalar_bits(t) >= 32
        && !arg.access_flags.access_addr)
}

//! true for a variable that holds the address of its value: a
//! reference, or with `passed` a parameter of a type that travels by
//! its address
def holds_address(arg : Variable const?; passed : bool) : bool =>
    arg._type.flags.ref || (passed && arg._type.isRefType)

//! how wide the register of such a variable is, and of any other
def home_bits(arg : Variable const?; passed : bool) : int =>
    holds_address(arg, passed) ? 64 : scalar_bits(arg._type)

//! the xmm registers a variable may live in, from xmm15 down: how
//! many there are, and the bit of one in a body's mask of pool
//! registers. No xmm register outlives a call of compiled code, so
//! only a variable with no call in its scope takes one. Under Windows
//! they are the caller's to keep: a function saves the ones its
//! variables live in and gives them back, and a block body, whose
//! frame has no room laid out for that, takes none
let XMM_HOMES = 8

def xmm_home_bit(index : int) : int => 1 << (8 + index)
//! the registers the first integer arguments of a C call travel in,
//! under System V and under Windows
let SYSV_ARGS = fixed_array(7, 6, 2, 1, 8, 9)
let WIN64_ARGS = fixed_array(1, 2, 8, 9)
//! under Windows a caller leaves 32 bytes at the bottom of its frame
//! for the callee, and the arguments past the fourth follow them
let WIN64_SHADOW = 32
//! the stack arguments of a C call the frame keeps room for, below
//! the arguments of a das call; a call with more lays the rest over
//! them
let WIN64_STACK_ARGS = 8
//! the registers the parameters of a native entry travel in. Compiled
//! code alone calls one, so they are the same under every host
let NATIVE_ARGS = fixed_array(7, 6, 2, 1, 8, 9)

//! the runtime's block with the node storage it places after it, then
//! the two words this JIT adds: the frame pointer and the arguments
//! pointer of the function that made the block
let JITBLOCK_BYTES = 208
let BLOCK_FUNCTION_ARGUMENTS = 32

//! `owner` marks below this are not values: a register just
//! allocated, one pinned as a ternary's result, or one a variable
//! lives in for the body being compiled
let TAKEN = 1ul
let PINNED = 2ul
let HOME = 3ul
let FIRST_VALUE = 16ul

def key(e : Expression const?) : uint64 => intptr(e)

//! notes in `into` the calls of daslang functions that the returned
//! value `e` is: the call itself, or an arm of a `?:` that is one.
//! Nothing of the function runs after such a call, so it changes no
//! register a variable still needs
def note_tail_calls(e : Expression const?; var into : table<uint64>) {
    if (e is ExprCall) {
        let call = e as ExprCall
        if (call.func != null && !call.func.flags.builtIn) {
            into |> insert(intptr(e))
        }
    } elif (e is ExprOp3) {
        note_tail_calls((e as ExprOp3).left, into)
        note_tail_calls((e as ExprOp3).right, into)
    }
}

//! the variable an argument of a call names, null for any other
//! expression: the variable itself, or its value read
def named_variable(arg : Expression const?) : ExprVar const? {
    return arg as ExprVar if (arg is ExprVar)
    if (arg is ExprRef2Value) {
        let inner = (arg as ExprRef2Value).subexpr
        return inner as ExprVar if (inner is ExprVar)
    }
    return null
}

//! true for a parameter a native entry has a way to take: one nothing
//! reads, a wide vector, a value passed by its address, or a value of
//! 128 bits or fewer other than a vector of three small lanes
def has_native_way(fun : Function const?; arg : Variable const?) : bool {
    let t = arg._type
    return true if (is_unread(fun, arg) || isWideValue(t))
    let bits = scalar_bits(t)
    return (!(is_small3(t) && !t.flags.ref)
        && (by_address(t) || (bits != 0 && bits <= 128)))
}

//! true for a function that has a native entry outside the debugger:
//! every parameter has a way in
def takes_native_entry(fun : Function const?) : bool {
    for (arg in fun.arguments) {
        return false if (!has_native_way(fun, arg))
    }
    return true
}

//! the base type a value has in a register or a slot. A type the
//! runtime binds by value crosses every call as the number or the
//! vector it wraps, and is that number or that vector here too
def value_base(given : TypeDeclPtr) : Type {
    //! a distinct type is its underlying type under another name
    let t = peel_distinct(given)
    return t.baseType if (t.baseType != Type.tHandle || t.isRefType)
    let wraps = get_underlying_value_type(t)
    return wraps != null ? wraps.baseType : t.baseType
}

//! the bits of a half float or of a vector of small lanes - 16-bit
//! floats, 16-bit and 8-bit integers - that this JIT moves as one
//! value: 2, 4 and 8 bytes as an integer of that size, 16 bytes as a
//! vector register. 0 for any other type, and for the vectors of
//! three small lanes, which are 3 and 6 bytes
def small_bits(b : Type) : int => int((KINDS[int(b)] >> 8u) & 0xffu)

def private small_bits_of(b : Type) : int {
    return 16 if (b == Type.tFloat16 || b == Type.tByte2 || b == Type.tUByte2)
    return 32 if (b == Type.tHalf2 || b == Type.tShort2 || b == Type.tUShort2 || b == Type.tByte4
                  || b == Type.tUByte4)
    return 64 if (b == Type.tHalf4 || b == Type.tShort4 || b == Type.tUShort4 || b == Type.tByte8
                  || b == Type.tUByte8)
    return 128 if (b == Type.tHalf8 || b == Type.tShort8 || b == Type.tUShort8 || b == Type.tByte16
                   || b == Type.tUByte16)
    return 0
}

//! a half float or a vector of small lanes. Its bits only move here:
//! every operation on one is the runtime's, and it crosses the
//! runtime's functions in a vector register whatever its size
def is_small(t : TypeDeclPtr) : bool =>
    !t.isArray && (kind(t) & (KIND_SMALL3 | 0xff00u)) != 0u

//! a vector of three small lanes: 3 bytes of 8-bit lanes, 6 bytes of
//! 16-bit ones. No register form fits it, so it lives in memory as a
//! struct does and is copied by its bytes; across a call it is a
//! value, the 16 bytes of a slot or of a vector register with its
//! bytes at the bottom
def is_small3(t : TypeDeclPtr) : bool => !t.isArray && (kind(t) & KIND_SMALL3) != 0u

//! where each 12-byte vector among the fields of a value of type `t`
//! starts, `base` bytes into it, in order
def vec3_starts(t : TypeDeclPtr; base : int; var starts : array<int>) {
    if (scalar_bits(t) == 96) {
        starts |> push(base)
    } elif (!t.isArray && t.baseType == Type.tStructure && t.structType != null) {
        for (field in t.structType.fields) {
            vec3_starts(field._type, base + field.offset, starts)
        }
    }
}

def scalar_bits(t : TypeDeclPtr) : int => t.isArray ? 0 : int(kind(t) & 0xffu)

def private scalar_bits_of(b : Type) : int {
    let small = small_bits_of(b)
    return small if (small != 0)
    return 32 if (b == Type.tInt || b == Type.tUInt || b == Type.tFloat || b == Type.tBitfield
                  || b == Type.tEnumeration)
    return 96 if (b == Type.tFloat3 || b == Type.tInt3 || b == Type.tUInt3)
    return 128 if (b == Type.tFloat4 || b == Type.tInt4 || b == Type.tUInt4 || b == Type.tRange64
                   || b == Type.tURange64)
    return 64 if (b == Type.tInt2 || b == Type.tUInt2 || b == Type.tRange || b == Type.tURange
                  || b == Type.tInt64 || b == Type.tUInt64 || b == Type.tDouble || b == Type.tFloat2
        || b == Type.tPointer || b == Type.tString || b == Type.tBitfield64
        || b == Type.tEnumeration64 || b == Type.tLambda || b == Type.tFunction)
    return 8 if (b == Type.tBool || b == Type.tInt8 || b == Type.tUInt8 || b == Type.tBitfield8
                 || b == Type.tEnumeration8)
    return 16 if (b == Type.tInt16 || b == Type.tUInt16 || b == Type.tBitfield16
                  || b == Type.tEnumeration16)
    return 0
}

//! the integer type whose values `t` holds: an enumeration's is the
//! type it was declared over
def integer_base(t : TypeDeclPtr) : Type =>
    t.isEnum && t.enumType != null ? t.enumType.baseType : value_base(t)

def is_fp(t : TypeDeclPtr) : bool => (kind(t) & (KIND_FP | KIND_LANES)) != 0u

//! how many 32-bit lanes a vector has; 0 for anything else. A vector
//! of floats and a vector of integers both live in an xmm register
//! and move the same way: only the operators tell them apart
def lanes_of(t : TypeDeclPtr) : int => int((kind(t) & KIND_LANES) >> 16u)

def private lanes_of_base(b : Type) : int {
    return 2 if (b == Type.tFloat2 || b == Type.tInt2 || b == Type.tUInt2 || b == Type.tRange
                 || b == Type.tURange)
    return 3 if (b == Type.tFloat3 || b == Type.tInt3 || b == Type.tUInt3)
    return 4 if (b == Type.tFloat4 || b == Type.tInt4 || b == Type.tUInt4 || b == Type.tRange64
                 || b == Type.tURange64 || small_bits_of(b) == 128)
    return 0
}

let private KIND_LANES = 7u << 16u
let private KIND_SMALL3 = 1u << 19u
let private KIND_FP = 1u << 20u
let private KIND_WRAPS = 1u << 21u

//! what the questions above answer for a base type, in one number:
//! the width of a scalar in bits 0..7, of a small vector in 8..15,
//! the lanes in 16..18, then the flags
def private kind_of(b : Type) : uint {
    var res = (uint(scalar_bits_of(b)) | (uint(small_bits_of(b)) << 8u)
        | (uint(lanes_of_base(b)) << 16u))
    if (b == Type.tByte3 || b == Type.tUByte3 || b == Type.tHalf3 || b == Type.tShort3
        || b == Type.tUShort3) {
        res |= KIND_SMALL3
    }
    if (b == Type.tFloat || b == Type.tDouble) {
        res |= KIND_FP
    }
    if (b == Type.tDistinct || b == Type.tHandle) {
        res |= KIND_WRAPS
    }
    return res
}

let private KINDS <- [for (b in range(256)); kind_of(unsafe(reinterpret<Type>(b)))]

//! the kind of the base type a value of type `t` has in a register
def private kind(t : TypeDeclPtr) : uint {
    let res = KINDS[int(t.baseType)]
    return (res & KIND_WRAPS) == 0u ? res : KINDS[int(value_base(t))]
}

//! a range of 64-bit ends: 16 bytes that move as four lanes do, and
//! read as two 64-bit integers
def is_range64(t : TypeDeclPtr) : bool =>
    t.baseType == Type.tRange64 || t.baseType == Type.tURange64

def is_int_vector(t : TypeDeclPtr) : bool {
    let b = value_base(t)
    return (b == Type.tInt2 || b == Type.tInt3 || b == Type.tInt4 || b == Type.tUInt2
            || b == Type.tUInt3 || b == Type.tUInt4
        || b == Type.tRange || b == Type.tURange)
}

//! one lane of a vector: its bytes, whether it is signed, whether it
//! is a float or a half float. A half float lane is 2 bytes, and its
//! bits move as an unsigned 16-bit lane's do. No bytes for a type
//! that is not a lane of one: a 64-bit integer, a range, anything
//! else
struct LaneKind {
    bytes : int
    signed : bool
    fp : bool
    half : bool
}

def lane_kind(t : TypeDeclPtr) : LaneKind {
    let b = value_base(t)
    if (b == Type.tFloat || b == Type.tFloat2 || b == Type.tFloat3 || b == Type.tFloat4
            || b == Type.tVFloat8 || b == Type.tVFloat16) {
        return LaneKind(bytes = 4, fp = true)
    } elif (b == Type.tDouble) {
        return LaneKind(bytes = 8, fp = true)
    } elif (b == Type.tInt || b == Type.tInt2 || b == Type.tInt3 || b == Type.tInt4
            || b == Type.tVInt8 || b == Type.tVInt16) {
        return LaneKind(bytes = 4, signed = true)
    } elif (b == Type.tUInt || b == Type.tUInt2 || b == Type.tUInt3 || b == Type.tUInt4
            || b == Type.tVUInt8 || b == Type.tVUInt16) {
        return LaneKind(bytes = 4)
    } elif (b == Type.tInt16 || b == Type.tShort2 || b == Type.tShort3 || b == Type.tShort4
            || b == Type.tShort8 || b == Type.tShort16 || b == Type.tShort32) {
        return LaneKind(bytes = 2, signed = true)
    } elif (b == Type.tUInt16 || b == Type.tUShort2 || b == Type.tUShort3 || b == Type.tUShort4
            || b == Type.tUShort8 || b == Type.tUShort16 || b == Type.tUShort32) {
        return LaneKind(bytes = 2)
    } elif (b == Type.tFloat16 || b == Type.tHalf2 || b == Type.tHalf3 || b == Type.tHalf4
            || b == Type.tHalf8 || b == Type.tHalf16 || b == Type.tHalf32) {
        return LaneKind(bytes = 2, half = true)
    } elif (b == Type.tInt8 || b == Type.tByte2 || b == Type.tByte3 || b == Type.tByte4
            || b == Type.tByte8 || b == Type.tByte16 || b == Type.tByte32 || b == Type.tByte64) {
        return LaneKind(bytes = 1, signed = true)
    } elif (b == Type.tUInt8 || b == Type.tUByte2 || b == Type.tUByte3 || b == Type.tUByte4
            || b == Type.tUByte8 || b == Type.tUByte16 || b == Type.tUByte32
            || b == Type.tUByte64) {
        return LaneKind(bytes = 1)
    }
    return LaneKind()
}

//! the bytes of one lane of a vector: of 8-bit or 16-bit lanes their
//! size, of any other 4
def lane_bytes(t : TypeDeclPtr) : int => is_small(t) || wide_small_lanes(t) ? lane_kind(t).bytes : 4

//! how many half floats a type holds: 1 for the scalar, the lane
//! count for a vector of them the JIT has a register form for, 0 for
//! any other type
def half_lanes(t : TypeDeclPtr) : int => lane_kind(t).half && is_small(t) ? t.sizeOf / 2 : 0

//! true for a vector whose lanes are signed integers
def signed_lanes(t : TypeDeclPtr) : bool {
    let b = value_base(t)
    return b == Type.tInt2 || b == Type.tInt3 || b == Type.tInt4 || b == Type.tRange
}

//! the width a value has once it leaves its variable: a float3 or a
//! float4 is a whole xmm register, 16 bytes in a slot
def value_width(bits : int; lanes : int) : int => lanes >= 3 ? 128 : bits

//! the packed form of a scalar float row: the same opcode with no
//! prefix
def packed(op : Sse) : Sse => unsafe(reinterpret<Sse>(uint(op) & 0xffff00ffu))

//! a struct or a fixed array of plain data: it lives only in memory
//! and is copied byte by byte
def is_block_of_bytes(t : TypeDeclPtr) : bool =>
    (t.baseType == Type.tStructure || t.isArray) && t.isPod

//! how many elements the first dimension of a fixed array has
def array_count(t : TypeDeclPtr) : int => t.stride != 0 ? t.sizeOf / t.stride : t.countOf

//! a type whose value is only ever reached by address: every type the
//! language passes by reference
def is_addressed(t : TypeDeclPtr) : bool => t.isRefType || t.isWideVectorType || is_small3(t)

//! a vector of 8 or 16 lanes held by value: it lives in memory, 32 or
//! 64 bytes of it, and is worked on 16 bytes at a time
def wide_floats(t : TypeDeclPtr) : bool =>
    t.baseType == Type.tVFloat8 || t.baseType == Type.tVFloat16

def wide_signed(t : TypeDeclPtr) : bool => t.baseType == Type.tVInt8 || t.baseType == Type.tVInt16

//! a 32- or 64-byte vector of 8-bit or 16-bit lanes. It lives in
//! memory as every wide vector does; its lanes are read and written
//! at their own width, and every operator on one is the runtime's
def wide_small_lanes(t : TypeDeclPtr) : bool =>
    int(t.baseType) >= int(Type.tByte32) && int(t.baseType) <= int(Type.tHalf32)

//! notes in `slots` the slot of every argument that is not at its own
//! index: those after a wide vector passed by value, which takes two
//! or four slots
def lay_arguments(var slots : table<uint64; int>; arguments) {
    var slot = 0
    for (arg, index in arguments, count()) {
        if (slot != index) {
            slots |> insert(intptr(arg), slot)
        }
        slot += arg._type.argumentSlots
    }
}

def is_called_operator(func : Function const?; a, b : Expression const?) : bool =>
    (func != null && (!func.flags.builtIn || a._type.isHandle || b._type.isHandle
        || is_host_logical_operator(func)))

//! a value is passed by its address when it is a reference or lives
//! only in memory
def by_address(t : TypeDeclPtr) : bool => t.flags.ref || (scalar_bits(t) == 0 && is_addressed(t))

//! true for a value that is somewhere in memory: at an address in a
//! register or a slot, or at a fixed place
def is_place(l : Loc) : bool => l.kind == LocKind.ind || l.kind == LocKind.mem

[arch(at = "../ARCHITECTURE.md#wide-values")]
def is_ymm_value(l : Loc) : bool => l.bits == 256

//! a wide vector of 32 bytes in the ymm register `r`
def ymm_value(r : Reg) : Loc => Loc(kind = LocKind.reg, reg = r, bits = 256, fp = true)

//! `l` read as a value of type `t`: its width, whether it is a float,
//! and how many lanes it has
def typed(l : Loc; t : TypeDeclPtr) : Loc {
    return l if (l.bits == 256)
    var res = l
    res.bits = scalar_bits(t)
    res.fp = is_fp(t)
    res.lanes = lanes_of(t)
    return res
}

//! the index of a register in `owner`: general registers first, xmm
//! after them
def owner_of(r : Reg) : int => (int(r) >> 5) >= 4 ? 16 + (int(r) & 15) : int(r) & 15

//! the double form of a scalar float row: the same opcode behind the
//! other prefix
def sized_sse(op : Sse; bits : int) : Sse {
    return op if (bits != 64)
    return Sse.ucomisd if (op == Sse.ucomiss)
    return unsafe(reinterpret<Sse>((uint(op) & 0xffff00ffu) | 0xf200u))
}

def value_bits(t : TypeDeclPtr) : int => t.flags.ref ? 0 : scalar_bits(t)

def is_signed(t : TypeDeclPtr) : bool {
    let b = integer_base(t)
    return b == Type.tInt || b == Type.tInt64 || b == Type.tInt8 || b == Type.tInt16
}

def wide(bits : int) : int => max(bits, 32)

//! the label kept in `tab` for `k`, made on the first ask and bound
//! when the program is installed; `made` runs on the first ask, once
//! the label is in `tab`
def late_of(var prog : JitProgram; var tab : table<auto(KT); Label>; k : KT;
            made : block<(l : Label) : void>) : Label {
    let known = tab?[k] ?? Label()
    return known if (known.id >= 0)
    let l = late_label(prog)
    tab |> insert(k, l)
    made |> invoke(l)
    return l
}

def late_of(var prog : JitProgram; var tab : table<auto(KT); Label>; k : KT) : Label {
    return late_of(prog, tab, k) $(_l) {
        pass
    }
}

def entry_of(var prog : JitProgram; fun : uint64) : Label => late_of(prog, prog.entries, fun)

def native_of(var prog : JitProgram; fun : uint64) : Label => late_of(prog, prog.natives, fun)

//! true for a function whose result is built at an address the caller
//! of its interpreter's entry passes
def built_by_address(fun : Function const?) : bool =>
    fun.flags.copyOnReturn || fun.flags.moveOnReturn || isWideValue(fun.result)

//! true for a 32-byte wide vector type whose values are kept in a ymm
//! register by code built for `features`: the instructions that work
//! its lanes 32 bytes a step are AVX for float lanes and AVX2 for
//! integer ones
def rides(features : CpuFeatures; t : TypeDeclPtr) : bool =>
    isWideValue(t) && t.sizeOf == 32 && (wide_floats(t) ? features.avx : features.avx2)

//! how a parameter reaches a native entry
enum ParamWay {
    //! a parameter the function never reads is not passed
    nowhere
    //! the 8 bytes of its slot, or the address of a value that lives in
    //! memory, in a general register
    general
    //! a vector of more than 8 bytes in an xmm register, a wide one that
    //! rides in a ymm
    vector
}

//! one parameter of a native entry
struct NativeParam {
    way : ParamWay
    //! the register it arrives in; none for one past the registers of
    //! its kind, which is in the caller's outgoing arguments from slot
    //! `stack` on
    reg : Reg = Reg.none
    stack : int = -1
    slot : int      //! its first slot in an argument array
    //! what moves: 32 or 64 bits of a general register, 128 or 256 of a
    //! vector one
    bits : int
    //! a wide vector passed by its address: this many bytes, which the
    //! callee copies into its own argument array
    copied : int
}

//! how the result of a native entry comes back
enum ResultWay {
    nothing
    in_rax      //! a whole number, a pointer, a reference
    in_xmm      //! a float, a vector of up to 16 bytes
    in_ymm      //! a 32-byte wide vector that rides
    //! built at the address that arrives in the first general parameter
    //! register
    in_memory
}

//! what the parameters of a native entry come to
struct NativeShape {
    native : bool       //! the function has a native entry
    result : ResultWay
    slots : int         //! the slots of its argument array
    stack : int         //! the slots of the caller's outgoing arguments it reads
    takes_ymm : bool    //! a parameter arrives in a ymm register
}

//! the vector registers the parameters of a native entry travel in,
//! from xmm2: the two below are scratch. Under Windows xmm6 and up
//! are kept for the C++ that calls the interpreter's entry
def vector_parameters(prog : JitProgram) : int => prog.win64 ? 4 : 6

//! the code of `fun` rounds a product and a sum once where the
//! runtime does: never in a module with `options strict_math`
def function_fuses(prog : JitProgram; fun : Function?) : bool =>
    prog.vecmath_fma && !fun._module.moduleFlags.strictMath

//! true for a parameter of `fun` that nothing reads: no code of the
//! function does, and the function runs as that code. One a JIT is
//! told to leave alone, or one bound to a C function, runs as
//! something else, which may read every parameter
def is_unread(fun : Function const?; arg : Variable const?) : bool {
    let f = arg.access_flags
    return (!(f.access_get || f.access_init || f.access_pass || f.access_ref)
        && !fun.moreFlags.requestNoJit && !fun.moreFlags.pinvoke)
}

//! how the result of `fun` comes back from its native entry
def native_result_way(prog : JitProgram; fun : Function const?) : ResultWay {
    let t = fun.result
    return ResultWay.nothing if (t.isVoid)
    return ResultWay.in_ymm if (rides(prog.features, t))
    return ResultWay.in_memory if (built_by_address(fun))
    return (t.flags.ref || (!is_small3(t) && scalar_bits(t) != 0 && !is_fp(t))
        ? ResultWay.in_rax : ResultWay.in_xmm)
}

//! lays out the native entry of `fun` into `params`, one for each
//! parameter; `native` of the answer is false for a function that has
//! the interpreter's entry alone
[arch(at = "../ARCHITECTURE.md#native-entry")]
def lay_native(prog : JitProgram; fun : Function const?;
               var params : array<NativeParam>) : NativeShape {
    params |> clear()
    var shape = NativeShape(result = native_result_way(prog, fun))
    return shape if (prog.debug_frames)
    var general = shape.result == ResultWay.in_memory ? 1 : 0
    var vectors = 0
    let vector_count = vector_parameters(prog)
    for (arg in fun.arguments) {
        let t = arg._type
        let bits = scalar_bits(t)
        if (!has_native_way(fun, arg)) {
            params |> clear()
            return shape
        }
        var p = NativeParam(slot = shape.slots)
        shape.slots += t.argumentSlots
        if (is_unread(fun, arg)) {
            p.way = ParamWay.nowhere
        } elif (isWideValue(t) && rides(prog.features, t)) {
            p.way = ParamWay.vector
            p.bits = 256
            shape.takes_ymm = true
        } elif (isWideValue(t)) {
            p.way = ParamWay.general
            p.bits = 64
            p.copied = t.sizeOf
        } elif (by_address(t) || bits <= 64) {
            p.way = ParamWay.general
            p.bits = by_address(t) || bits > 32 ? 64 : 32
        } else {
            p.way = ParamWay.vector
            p.bits = 128
        }
        if (p.way == ParamWay.general && general < length(NATIVE_ARGS)) {
            p.reg = gp(64, NATIVE_ARGS[general++])
        } elif (p.way == ParamWay.vector && vectors < vector_count) {
            p.reg = p.bits == 256 ? ymm(2 + vectors) : xmm(2 + vectors)
            vectors ++
        } elif (p.way != ParamWay.nowhere) {
            p.stack = shape.stack
            shape.stack += p.bits == 256 ? 2 : 1
        }
        params |> push(p)
    }
    shape.native = true
    return shape
}

//! `lay_native` of `fun`, laid out the first time it is asked for and
//! kept: a function is called from many places
def native_entry(var prog : JitProgram; fun : Function const?;
                 var params : array<NativeParam>) : NativeShape {
    let key = intptr(fun)
    var shape = NativeShape()
    var known = false
    prog.shapes |> get(key) $(s) {
        shape = s
        known = true
    }
    if (known) {
        prog.shape_params |> get(key) $(p) {
            params := p
        }
        return shape
    }
    shape = lay_native(prog, fun, params)
    prog.shapes |> insert(key, shape)
    var kept := params
    prog.shape_params[key] <- kept
    return shape
}

//! the register the address of a result built in memory arrives in
//! at a native entry
def native_result() : Reg => gp(64, NATIVE_ARGS[0])

//! `m` moved by `by` bytes
def shifted(m : Mem; by : int) : Mem {
    var res = m
    res.disp += by
    return res
}

//! the registers the interpreter's entry of a native one keeps for
//! C++: the context's, and under Windows rsi and rdi, in which
//! compiled code passes parameters
def host_kept(prog : JitProgram) : array<Reg> {
    var res <- [CTX]
    if (prog.win64) {
        res |> push_from(fixed_array(Reg.rsi, Reg.rdi))
    }
    return <- res
}

//! the start of code whose whole frame is `room` bytes of stack,
//! taken in one step after a push of each of `keep`, and its end,
//! which returns
def open_small_frame(var prog : JitProgram; room : int; keep : array<Reg>) {
    let begin = length(prog.a.code)
    var pushed_at : int[10]
    for (r, i in keep, count()) {
        prog.a |> push(r)
        pushed_at[i] = length(prog.a.code) - begin
    }
    if (room != 0) {
        prog.a |> alu(Alu.sub, Reg.rsp, room)
    }
    prog.unwind_ranges |> push(UnwindRange(begin = begin, frame = length(prog.unwind_frames),
                                           entry = true))
    var frame = UnwindFrame(begin = begin, alloc_at = length(prog.a.code) - begin, alloc = room)
    for (r, i in keep, count()) {
        frame.push_at[i] = pushed_at[i]
        frame.push_reg[i] = index_of(r)
    }
    frame.pushes = length(keep)
    prog.unwind_frames |> push(frame)
}

def close_small_frame(var prog : JitProgram; room : int; keep : array<Reg>) {
    if (room != 0) {
        prog.a |> alu(Alu.add, Reg.rsp, room)
    }
    for (i in range(length(keep))) {
        prog.a |> pop(keep[length(keep) - 1 - i])
    }
    prog.a |> ret()
    prog.unwind_ranges[length(prog.unwind_ranges) - 1].end = length(prog.a.code)
}

def text_of(var prog : JitProgram; text : string) : Label => late_of(prog, prog.texts, text)

//! one function being compiled: where its values live, which
//! registers and slots are taken, its labels
//! an operand of a lane operation: a wide vector or a vector of three
//! small lanes is read from memory, `at`, 16 bytes at a time; any
//! other value is read whole into an xmm register
//! the native parameter `p`, none of whose bytes are copied, moved
//! from where it arrives - its register, or `stacked` among the
//! caller's outgoing arguments - to `slot`, its place in an argument
//! array. rax and xmm0 are changed
def param_to_slot(var prog : JitProgram; p : NativeParam; slot, stacked : Mem) {
    if (p.way == ParamWay.vector) {
        var x = p.reg
        if (x == Reg.none) {
            x = vec_of(Reg.xmm0, p.bits)
            prog.a |> sse(Sse.movups, x, stacked)
        }
        prog.a |> sse_store(Sse.movups, slot, x)
    } elif (p.reg == Reg.none) {
        move_param(prog, p, slot, stacked)
    } else {
        prog.a |> mov(slot, p.reg)
    }
}

//! the parameter `p`, of 64 bits or fewer, moved from `from` to `to`
//! through rax. It is read at its own width: a read wider than the
//! write that left it there waits until that write is in the cache
def move_param(var prog : JitProgram; p : NativeParam; to, from : Mem) {
    prog.a |> mov(gp(p.bits, 0), sized(from, p.bits))
    prog.a |> mov(to, Reg.rax)
}

struct Lanes {
    l : Loc = Loc()
    at : Mem = Mem()
    placed : bool
}

class JitFrame : AstConstVisitor {
    @do_not_delete prog : JitProgram?
    failed : string
    entered : Expression const?     //! the node the visit went into last
    //! how many errors the program being compiled had when this function
    //! began
    errors_seen : int
    blamed : Expression const?      //! the node whose handler panicked
    locs : table<uint64; Loc>
    owner : uint64[32]
    slots : array<bool>
    branch_conds : table<uint64; Targets>
    logics : table<uint64; Logic>
    range_calls : table<uint64>
    ifs : table<uint64; IfLabels>
    loops : table<uint64; Loop>
    loop_sources : array<LoopSource>
    loop_stack : array<uint64>
    making : table<uint64; Loc>     //! where each struct literal being built puts its fields
    //! the pool register the value of an expression is wanted in: the
    //! register a call takes that argument in
    asked_in : table<uint64; Reg>
    //! the register the handler now running is asked to make its value
    //! in, none when any will do
    prefer : Reg = Reg.none
    //! the literals whose memory the runtime constructed, a `new` of a
    //! type it binds: their fields are stored into it as it is
    constructed : table<uint64>
    //! by the left side of a copy: the right side, already evaluated, to
    //! read before it
    read_before : table<uint64; Expression const?>
    //! the calls whose string dies in the call that consumes it, and
    //! whether the buffer stays busy
    temp_sites : table<uint64; bool>
    asserts : table<uint64; Label>      //! where each assert goes when its condition is false
    checks : array<Check>
    //! the first check of the frame being compiled: the ones before it
    //! are an outer frame's
    checks_from : int
    placed : array<Place>
    places : array<uint8>
    //! each `?:` whose value a return hands back as it is: its arms put
    //! the result where the caller reads it and leave. One whose first
    //! arm is a plain value has a label in `fork_stubs`, which its
    //! condition jumps to and `return_stubs` lays after the function
    returned_forks : table<uint64>
    fork_stubs : table<uint64; Label>
    return_stubs : array<ReturnStub>
    backs : array<int>      //! where each epilogue's `add rsp` keeps the frame's size
    last_leave : int = -1   //! where the latest jump to the epilogue is
    //! the latest move `result` made of a general scratch register into a
    //! pool one: the two registers, and where the move's bytes start and
    //! end
    moved_from : Reg = Reg.none
    moved_to : Reg = Reg.none
    moved_start : int = -1
    moved_end : int = -1
    statement : uint64      //! the block statement being visited: its value is not wanted
    //! the last statement a handler lowered; any other statement fails
    //! the function
    handled : uint64
    //! the function carries hint(unsafe_range_check): an index is not
    //! compared with the array's size
    unchecked_index : bool
    vec3_ldu : bool         //! the program's setting, or the function's own hint(vec3_ldu)
    fuses : bool            //! `function_fuses` of the function
    strict_math : bool      //! the function's module has `options strict_math`
    //! the function carries [unsafe_deref] or hint(unsafe_range_check):
    //! a pointer is not compared with null before it is used
    unchecked_deref : bool
    locals : int
    extra : int             //! bytes of the frame handed out by frame_bytes
    this_block : uint64     //! the body of the block being compiled, 0 in the function itself
    //! where a function that returns by value keeps the address its
    //! caller gave it
    result_home : Mem = Mem()
    by_value : bool         //! this function's result is built at that address
    outer : array<Activation>
    blocks : table<uint64; BlockInfo>
    //! each block argument, and the body of the block it belongs to
    block_vars : table<uint64; uint64>
    //! the first slot of each argument that is not at its own index: a
    //! wide
    arg_slots : table<uint64; int>
                                        //! vector passed by value takes two or four slots, and
                                        //! moves those after it
    //! by block body, where the function's frame keeps the address of
    //! that block's arguments
    block_args : table<uint64; Mem>
    top_block : uint64                  //! the function's own body
    compiling : Function const?         //! the function being compiled
    //! under the debugger, by expression, the position the interpreter's
    //! node for it carries, and the `last_line` that marks those
    frame_pos : table<uint64; uint>
    frame_space : uint
    loop_bodies : table<uint64; bool>   //! the bodies of loops: each statement steps
    top_final : bool                    //! that body has a finally section
    //! by block, the slot its result waits in while its finally section
    //! runs
    finals : table<uint64; int>
    //! the inner blocks with a finally section that are open, innermost
    //! last
    final_stack : array<FinalBlock>
    label_scopes : array<LabelScope>    //! the open blocks that declare labels, innermost last
    //! in a block body whose result lives in memory: the slot holding the
    //! address its caller passed for it
    block_result : int = -1
    //! the ends of the open blocks a macro spliced in as they were
    //! written: a return in one leaves that block
    spliced : array<Label>
    spliced_finals : array<int>         //! how many inner finally sections were open around each
    label_ids : array<int>              //! the numbers of those labels, a block's side by side
    label_targets : array<Label>        //! and where each is in the code
    //! where a returned value waits while inner finally sections run; no
    //! base until one needs it
    result_parked : Mem = Mem()
    //! by dynamic array literal, the slot holding the address of its
    //! elements
    heap_arrays : table<uint64; int>
    unwind_stack : array<int>
    probes : array<int>
    //! the two arms of every try being compiled, by their blocks: each is
    //! a block body
    arms : table<uint64; BlockInfo>
    arm_exits : table<uint64; ArmExit>     //! by either arm of a try whose arms leave it
    max_args : int
    frame_at : int
    epilogue : Label = Label()
    //! the plan made before the function is emitted: by variable, the
    //! register it lives in; and by body, the function's own as 0, the
    //! registers of the first KEPT_HOMES its variables live in, a bit
    //! each at the register's number
    reg_homes : table<uint64; Home>
    kept_bodies : table<uint64; int>
    //! by body, which pool registers of HOMES hold a variable there: a
    //! bit each, at the register's place in HOMES
    pool_bodies : table<uint64; int>
    call_free_live : int        //! live variables that sit in a register a call changes
    //! by statement, how many of them are needed no longer once it ends
    home_ends : table<uint64; int>
    //! by variable whose register ends at a call, how many scopes were
    //! open when it took the register
    home_depths : table<uint64; int>
    tail_sites : table<uint64>  //! the calls a return hands straight back
    scope_marks : array<int>    //! by open block, `call_free_live` when it opened
    //! the registers the frame being compiled pushes after rbp, in order
    saves : array<Reg>
    pushed_bytes : int      //! the bytes the function's own pushes take
    //! under Windows, the xmm registers the function saved for its caller
    //! and where each is kept
    kept_xmm : array<Reg>
    kept_xmm_at : array<Mem>
    //! the arguments of the native call being made, in order, and the
    //! moves that put them and the rest of the call in its registers
    staged : array<Staged>
    moves : array<Staged>
    //! the argument array of a function with a native entry: it is in the
    //! function's own frame, and every body reaches it through rbp
    own_args : Mem = Mem()
    //! how many parameters the function's native entry takes, -1 when it
    //! has none, and whether its result leaves in rax
    native_args : int = -1
    rax_result : bool
    ymm_result : bool       //! this function's native entry hands a wide result back in ymm0
    native_shape : NativeShape = NativeShape()
    native_params : array<NativeParam>
    call_params : array<NativeParam>    //! the parameters of the function a call is being laid for
    call_shape : NativeShape = NativeShape()
    //! where the function's frame begins under rbp: the bytes its
    //! prologue pushes, rounded up to 16
    saved : int
    //! the two scratch vector registers at the width of the lane
    //! operation being lowered: xmm0 and xmm1, or ymm0 and ymm1 while
    //! one takes 32 bytes a step; and the bytes of a step
    x0 : Reg = Reg.xmm0
    x1 : Reg = Reg.xmm1
    lane_step : int = 16
    //! the function works on wide vectors, so with AVX its code may
    //! leave something in the upper half of a ymm register: each call
    //! and each return clears them first
    wide_ops : bool

    //! what follows is jumped to again and again: it starts at a multiple
    //! of `to` bytes
    def align_target(to : int) {
        if (to > 1) {
            prog.a |> align(to)
        }
    }

    //! where the head of a loop starts: at the bytes its own `align`
    //! hint names, as in `for [align = 64] (x in xs)`, or else at the
    //! program's; a value code cannot be aligned to is no hint
    def loop_align(hints : AnnotationArgumentList) : int {
        for (a in hints) {
            return a.iValue if (a.name == "align" && a.basicType == Type.tInt
                                && is_alignment(a.iValue))
        }
        return prog.align
    }

    def fail(why : string; at : LineInfo) {
        if (empty(failed)) {
            failed = "{why} at {describe(at)}"
        }
    }

    //! a place reached through a pointer that lives in a register names
    //! that register and does not own it: the register stays the home of
    //! its variable
    def set_loc(e : Expression const?; l : Loc) {
        if (l.reg != Reg.none && !l.homed && owner[owner_of(l.reg)] != HOME) {
            owner[owner_of(l.reg)] = key(e)
        }
        locs |> insert(key(e), l)
    }

    //! removes and returns where `e` is, an `ind` left as it is: for a
    //! consumer that writes it or needs its address. A variable read
    //! from its register is copied out of it now, so the consumer owns
    //! what it gets
    def take_ref(e : Expression const?) : Loc {
        let res = take_loc(e)
        //! a wide vector in a register is a place in memory for every
        //! consumer that does not ask for the register with `take_loc`
        return wide_parked(res) if (res.bits == 256 && !(res.homed && res.stores))
        return res.homed && !res.stores ? valued(res) : res
    }

    //! the wide vector in the ymm register of `l` goes to bytes of the
    //! frame, where it is a place; one that lives in its variable's
    //! register is copied there
    def wide_parked(l : Loc) : Loc {
        let at = frame_bytes(32)
        prog.a |> sse_store(Sse.movups, at, l.reg)
        release(l)
        return Loc(kind = LocKind.mem, mem = at)
    }

    //! the wide vector `l`, a register or a place, into the ymm register
    //! `r`
    def load_wide(r : Reg; l : Loc) {
        if (l.kind != LocKind.reg) {
            prog.a |> sse(Sse.movups, r, direct(l).mem)
        } elif (l.reg != r) {
            prog.a |> sse(Sse.movaps, r, l.reg)
        }
    }

    //! the wide vector `src` of type `t` written to the place `dst`: one
    //! store from a register, a copy from a place
    def wide_put(dst, src : Loc; t : TypeDeclPtr) {
        if (is_ymm_value(src)) {
            let from = unmoved(src)
            prog.a |> sse_store(Sse.movups, direct(dst).mem, from.reg)
        } else {
            place_copy(dst, src, t, false)
        }
    }

    //! the wide vector an instruction left in the ymm register `x`
    //! becomes the value of `expr`: in a register of the pool, or in
    //! bytes of the frame when the pool has none
    def wide_result(expr : Expression const?; x : Reg) {
        let d = alloc_ymm()
        if (d == Reg.none) {
            set_loc(expr, wide_parked(ymm_value(x)))
            return
        }
        let start = length(prog.a.code)
        prog.a |> sse(Sse.movaps, d, x)
        note_move(d, x, start)
        set_loc(expr, ymm_value(d))
    }

    //! true for a wide vector type whose values are kept in a ymm
    //! register: 32 bytes, with the code built for the instructions that
    //! work its lanes 32 bytes a step
    def rides(t : TypeDeclPtr) : bool => rides(prog.features, t)

    //! the vector register a return leaves the function's value in
    def result_vector() : Reg => ymm_result ? vec_of(Reg.xmm0, 256) : Reg.xmm0

    //! how many bytes of the frame hold that register
    def result_bytes() : int => ymm_result ? 32 : 16

    //! true when a return hands its value back in rax: the function has
    //! a native entry that does, and the code is not a block body
    def result_in_rax() : bool => rax_result && this_block == 0ul

    //! the new value of a variable a compound assignment changed, from
    //! `r` back to where the variable lives
    def store_back(l : Loc; r : Reg) {
        if (!l.homed) {
            put(l.mem, r, l.bits)
        } elif (l.reg != r) {
            prog.a |> sse(Sse.movaps, l.reg, r)
        }
    }

    //! the value of `e` for a consumer that only reads it: a variable
    //! that lives in a register is read where it is
    def take_operand(e : Expression const?) : Loc {
        let res = take_loc(e)
        return res.kind == LocKind.ind && res.bits != 0 ? valued(res) : res
    }

    //! removes and returns where `e` is, as it was recorded
    def take_loc(e : Expression const?) : Loc {
        var res = Loc()
        locs |> get(key(e)) $(l) {
            res = l
        }
        if (res.kind == LocKind.none) {
            fail("no value for {e.__rtti}", e.at)
            //! the handler that asked goes on to its end: a zero, or some memory,
            //! of the node's own shape keeps what it emits well-formed until the
            //! function is dropped
            let bits = scalar_bits(e._type)
            res = Loc(kind = bits != 0 ? LocKind.imm : LocKind.mem, mem = mem(Reg.rsp), bits = bits,
                      fp = is_fp(e._type), lanes = lanes_of(e._type))
        }
        locs |> erase(key(e))
        return res
    }

    //! removes and returns the value of `e`; the caller releases it once
    //! the value is used. A scalar or a vector behind a pointer is loaded
    //! here, so no consumer of a value sees an `ind`
    def take(e : Expression const?) : Loc {
        let res = take_ref(e)
        return res.kind == LocKind.ind && res.bits != 0 ? valued(res) : res
    }

    //! the memory an `ind` names, the pointer loaded into ADDR when no
    //! register holds it
    def direct(l : Loc) : Loc {
        return l if (l.kind != LocKind.ind)
        var res = l
        res.kind = LocKind.mem
        res.offset = 0
        if (l.reg != Reg.none) {
            res.mem = mem(l.reg, l.offset)
        } else {
            prog.a |> mov(ADDR, l.mem)
            res.mem = mem(ADDR, l.offset)
        }
        return res
    }

    //! the place `by` bytes into the place `l`
    def shifted(l : Loc; by : int) : Loc {
        var res = l
        if (l.kind == LocKind.ind) {
            res.offset += by
        } else {
            res.mem.disp += by
        }
        return res
    }

    //! true when `a` and `b` are one place in memory
    def same_place(a, b : Loc) : bool {
        //! each read of a variable that holds an address in a register copies
        //! that address, and marks the copy with the variable
        return a.offset == b.offset if (a.kind == LocKind.ind && b.kind == LocKind.ind
                                        && a.imm != 0l && a.imm == b.imm)
        return (a.kind == b.kind && a.reg == b.reg && a.offset == b.offset
            && a.mem.base == b.mem.base && a.mem.index == b.mem.index && a.mem.disp == b.mem.disp
            && a.mem.anchor.id == b.mem.anchor.id)
    }

    def valued(l : Loc) : Loc {
        let m = direct(l)
        let r = alloc(m.bits, m.fp)
        load(r, m)
        release(m)
        return into_slot(r, m.bits, m.lanes) if (index_of(r) == 0)
        return Loc(kind = LocKind.reg, reg = r, bits = value_width(m.bits, m.lanes), fp = m.fp,
                   lanes = m.lanes)
    }

    //! a place whose address sits in a pool register keeps that address
    //! in a slot instead, across calls
    def settled(home : Loc) : Loc {
        return home if (home.kind != LocKind.ind || home.reg == Reg.none)
        let s = alloc_slot()
        prog.a |> mov(slot_mem(s), home.reg)
        release(home)
        return Loc(kind = LocKind.ind, mem = slot_mem(s), offset = home.offset, bits = home.bits,
                   slot = s)
    }

    //! `l` as a place in memory: a value in a register or a constant
    //! moves to a slot
    def in_memory(l : Loc) : Loc {
        return l if (is_place(l))
        return parked(l) if (l.kind == LocKind.reg)
        let r = l.fp ? Reg.xmm0 : gp(wide(l.bits), 0)
        load(r, l)
        return into_slot(r, l.bits, l.lanes)
    }

    //! an argument of a C call that sits in a pool register moves to a
    //! slot: loading the argument registers overwrites the pool
    def parked(l : Loc) : Loc {
        return l if (l.kind != LocKind.reg || l.reg == CTX)
        return wide_parked(l) if (is_ymm_value(l))
        let s = alloc_slot()
        put(slot_mem(s), l.reg, wide(l.bits))
        release(l)
        return Loc(kind = LocKind.mem, mem = slot_mem(s), bits = l.bits, fp = l.fp, lanes = l.lanes,
                   slot = s)
    }

    //! the bytes of a vector of three small lanes at `from`, as the 16
    //! bytes of a slot with the rest zero, stored at once
    def small3_vector(from : Loc; size : int) : Loc {
        var at = from.mem
        if (from.kind != LocKind.mem) {
            address(Reg.rax, from)
            at = mem(Reg.rax)
        }
        if (size == 3) {
            prog.a |> movzx(Reg.ecx, word_ptr(at))
            prog.a |> movd(Reg.xmm0, Reg.ecx)
            prog.a |> pinsr(Reg.xmm0, shifted(at, 2), 8, 2)
        } else {
            prog.a |> sse(Sse.movss, Reg.xmm0, at)
            prog.a |> pinsr(Reg.xmm0, shifted(at, 4), 16, 2)
        }
        release(from)
        let s = alloc_slot()
        prog.a |> sse_store(Sse.movups, slot_mem(s), Reg.xmm0)
        return Loc(kind = LocKind.mem, mem = slot_mem(s), bits = 128, fp = true, lanes = 4,
                   slot = s)
    }

    //! a fresh slot, its 16 bytes zero
    def zeroed_slot() : int {
        let s = alloc_slot()
        prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
        prog.a |> sse_store(Sse.movups, slot_mem(s), Reg.xmm0)
        return s
    }

    //! the vector of three small lanes that came back in xmm0 becomes the
    //! value of `expr`: a place, in bytes of the frame kept for it
    def small3_place(expr : Expression const?) {
        let home = frame_bytes(16)
        prog.a |> sse_store(Sse.movups, home, Reg.xmm0)
        set_loc(expr, Loc(kind = LocKind.mem, mem = home))
    }

    //! where a wide vector an expression produces is written: the memory
    //! its consumer named, or bytes of the function's frame kept for it
    def wide_home(expr : Expression const?) : Loc {
        var home = making?[key(expr)] ?? Loc()
        making |> erase(key(expr))
        if (home.kind == LocKind.none) {
            home = Loc(kind = LocKind.mem, mem = frame_bytes(expr._type.sizeOf))
        }
        return home
    }

    //! the address of `l` into the 64-bit register `r`
    def address(r : Reg; l : Loc) {
        if (l.homed) {
            fail("the address of a variable that lives in a register", LineInfo())
            return
        }
        if (l.kind != LocKind.ind) {
            prog.a |> lea(r, l.mem)
            return
        }
        if (l.reg == Reg.none) {
            prog.a |> mov(r, l.mem)
        } elif (l.reg != r) {
            prog.a |> mov(r, l.reg)
        }
        if (l.offset != 0) {
            prog.a |> lea(r, mem(r, l.offset))
        }
    }

    //! writes `total` bytes at `dst` through ADDR, 16 at a time and then
    //! the tail: copied from `src` through rax, or when `src` is nowhere
    //! a pattern already repeated across xmm0, and across eax for the
    //! pieces under 4 bytes. From LOOP_BYTES up the 16-byte steps are a
    //! loop counted in ecx, which leaves the addresses at the tail. A
    //! 12-byte vector that starts at one of `thirds` is copied as the 8
    //! bytes and the 4 a store of one writes: a load of 16 over those two
    //! stores would wait for both to leave the store queue
    def fill_bytes(dst, src : Loc; total : int; thirds : array<int>) {
        let copy = src.kind != LocKind.none
        if (copy) {
            address(Reg.rax, src)
        }
        address(ADDR, dst)
        var size = total
        if (total >= LOOP_BYTES) {
            let top = new_label(prog.a)
            prog.a |> mov(Reg.ecx, total / 16)
            prog.a |> bind(top)
            if (copy) {
                prog.a |> sse(Sse.movups, Reg.xmm0, mem(Reg.rax))
                prog.a |> alu(Alu.add, Reg.rax, 16)
            }
            prog.a |> sse_store(Sse.movups, mem(ADDR), Reg.xmm0)
            prog.a |> alu(Alu.add, ADDR, 16)
            prog.a |> alu(Alu.sub, Reg.ecx, 1)
            prog.a |> jcc(Cond.ne, top)
            size = total % 16
        }
        var at = 0
        var third = 0
        while (at < size) {
            while (third < length(thirds) && thirds[third] < at) {
                third ++
            }
            let stop = third < length(thirds) ? min(thirds[third], size) : size
            var bits = 128
            if (at == stop) {
                fill_piece(copy, at, 64)
                at += 8
                bits = 32
                third ++
            } else {
                let room = stop - at
                let narrow = room >= 8 ? 64 : (room >= 4 ? 32 : (room >= 2 ? 16 : 8))
                bits = (room >= 32 && wide_ops && prog.features.avx ? 256
                    : (room >= 16 ? 128 : narrow))
            }
            fill_piece(copy, at, bits)
            at += bits / 8
        }
    }

    //! `bits` of the bytes `fill_bytes` writes, `at` bytes in. A piece
    //! of 256 bits is for a function that works on wide vectors, built
    //! for AVX: a wide vector written in one piece is one the next
    //! instruction reads in one piece
    def fill_piece(copy : bool; at, bits : int) {
        if (bits >= 128) {
            let x = vec_of(Reg.xmm0, bits)
            if (copy) {
                prog.a |> sse(Sse.movups, x, mem(Reg.rax, at))
            }
            prog.a |> sse_store(Sse.movups, mem(ADDR, at), x)
        } elif (copy) {
            prog.a |> mov(gp(bits, 1), mem(Reg.rax, at))
            prog.a |> mov(mem(ADDR, at), gp(bits, 1))
        } elif (bits >= 32) {
            prog.a |> sse_store(bits == 64 ? Sse.movsd : Sse.movss, mem(ADDR, at), Reg.xmm0)
        } else {
            prog.a |> mov(mem(ADDR, at), gp(bits, 0))
        }
    }

    def copy_bytes(dst, src : Loc; total : int) {
        var whole : array<int>
        fill_bytes(dst, src, total, whole)
    }

    //! `fill_bytes` of zeros: xmm0 and eax cleared first
    def zero_bytes(dst : Loc; total : int) {
        var whole : array<int>
        prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm0)
        prog.a |> alu(Alu.xor, Reg.eax, Reg.eax)
        fill_bytes(dst, Loc(), total, whole)
    }

    def release(l : Loc) {
        if (l.reg != Reg.none && !l.homed && owner[owner_of(l.reg)] != HOME) {
            owner[owner_of(l.reg)] = 0ul
        }
        if (l.slot >= 0) {
            slots[l.slot] = false
        }
    }

    //! the register `r` the code being emitted held goes back to the pool
    def release_reg(r : Reg) {
        release(Loc(kind = LocKind.reg, reg = r))
    }

    def done(e : Expression const?) {
        handled = key(e)
    }

    def alloc_gp(bits : int) : Reg {
        if (prefer != Reg.none) {
            let asked = index_of(prefer)
            prefer = Reg.none
            if (owner[asked] == 0ul) {
                owner[asked] = TAKEN
                return gp(wide(bits), asked)
            }
        }
        for (i in POOL) {
            if (owner[i] == 0ul) {
                owner[i] = TAKEN
                return gp(wide(bits), i)
            }
        }
        return Reg.none
    }

    def alloc_xmm() : Reg {
        for (i in XPOOL) {
            //! xmm6 and up are the caller's to keep under Windows, so a float
            //! lives only below them there
            break if (prog.win64 && i >= 6)
            if (owner[16 + i] == 0ul) {
                owner[16 + i] = TAKEN
                return xmm(i)
            }
        }
        return Reg.none
    }

    //! a free register of the pool for a wide vector. It marks the
    //! function: the plan does not see every expression that makes one
    def alloc_ymm() : Reg {
        let x = alloc_xmm()
        return x if (x == Reg.none)
        wide_ops = true
        return vec_of(x, 256)
    }

    //! a free register of the pool. When the pool is empty the values
    //! waiting in it move to slots and the pool is asked again - Windows
    //! leaves a float only four registers. None when the code being
    //! emitted holds the whole pool itself: a handler that has emitted
    //! nothing yet declines its call to the runtime then
    def pool_reg(bits : int; fp : bool) : Reg {
        let r = fp ? alloc_xmm() : alloc_gp(bits)
        return r if (r != Reg.none)
        spill_pool()
        return fp ? alloc_xmm() : alloc_gp(bits)
    }

    //! a free register of the class: of the pool, or the class's first
    //! scratch register when the code being emitted holds the whole pool
    def alloc(bits : int; fp : bool) : Reg {
        let r = pool_reg(bits, fp)
        return r != Reg.none ? r : scratch(bits, fp, 0)
    }

    def scratch(bits : int; fp : bool; index : int) : Reg => fp ? xmm(index) : gp(wide(bits), index)

    //! an instruction that writes only lane 0 waits for whatever wrote
    //! the rest of its destination; zeroing the register first cuts that
    //! wait, which otherwise chains one loop iteration to the next
    def fresh(d : Reg) {
        if (is_xmm(d)) {
            prog.a |> sse(Sse.xorps, d, d)
        }
    }

    def alloc_slot() : int {
        for (i in range(length(slots))) {
            if (!slots[i]) {
                slots[i] = true
                return i
            }
        }
        slots |> push(true)
        return length(slots) - 1
    }

    //! slot `i`: right under the function's locals, or in a block body
    //! under the top of its own frame, which r13 holds
    def slot_mem(i : int) : Mem =>
        this_block == 0ul ? mem(Reg.rbp, -saved - locals - 16 * (i + 1)) : mem(SLOTS, -16 * (i + 1))

    //! bytes of the function's frame for the length of the function,
    //! under its slots. How many slots there are is known when the
    //! function ends, so the address is off `Reg.frame`: `close` moves it
    //! down by them
    def frame_bytes(size : int) : Mem {
        extra += (size + 15) & ~15
        return mem(Reg.frame, -saved - locals - extra)
    }

    //! under the debugger, the bit of the register that holds the frame:
    //! a function and a block body both keep it
    def debug_kept() : int => prog.debug_frames ? 1 << index_of(FRAME) : 0

    def local_mem(stack_top : uint) : Mem =>
        (prog.debug_frames ? mem(FRAME, int(stack_top))
            : mem(Reg.rbp, -saved - locals + int(stack_top)))

    //! where `e` is, as the interpreter's node for it says, its frame
    //! position with it under the debugger
    def stamped(e : Expression const?) : Label {
        var at = e.at
        let pos = frame_pos?[key(e)] ?? 0u
        if (pos != 0u) {
            at.last_line = frame_space
            at.last_column = pos
        }
        return place(at)
    }

    //! under the debugger, the position the interpreter's node for each
    //! expression of `fun` carries
    def take_frame_positions(fun : Function const?) {
        return if (!prog.debug_frames)
        jit_frame_positions(prog.program, fun) $(e, line, pos) {
            frame_pos |> insert(intptr(e), pos)
            frame_space = line
        }
    }

    //! under the debugger, the step before `e`, as the interpreter's
    //! debug nodes take it
    def step_at(e : Expression const?; force : bool) {
        return if (!prog.debug_frames || e == null)
        prog.a |> lea(Reg.rax, stamped(e))
        prog.a |> call(step_routine(*prog, force))
    }

    //! the arguments of a C call, each by where the host's convention
    //! wants it: a register, or the stack by way of rax. So the value of
    //! a later argument must not wait in rax
    def ca(i : int) : Reg => c_reg(*prog, i)

    def arg_reg(i : int; r : Reg) {
        let d = ca(i)
        if (d == Reg.none) {
            prog.a |> mov(c_stack(*prog, i), r)
        } elif (d != r) {
            prog.a |> mov(d, r)
        }
    }

    //! the register argument `i` is made in: its own, or rax when it
    //! travels on the stack
    def arg_target(i : int) : Reg {
        let d = ca(i)
        return d == Reg.none ? Reg.rax : d
    }

    //! rax to the stack when that is where argument `i` travels
    def arg_settle(i : int) {
        if (ca(i) == Reg.none) {
            prog.a |> mov(c_stack(*prog, i), Reg.rax)
        }
    }

    def arg_mem(i : int; m : Mem) {
        prog.a |> mov(arg_target(i), m)
        arg_settle(i)
    }

    def arg_int(i : int; value : int) {
        let d = c_reg(*prog, i, 32)
        if (d == Reg.none) {
            prog.a |> mov(qword_ptr(c_stack(*prog, i)), value)
        } else {
            prog.a |> mov(d, value)
        }
    }

    def arg_zero(i : int) {
        let d = c_reg(*prog, i, 32)
        if (d == Reg.none) {
            prog.a |> mov(qword_ptr(c_stack(*prog, i)), 0)
        } else {
            prog.a |> alu(Alu.xor, d, d)
        }
    }

    //! the address of `target`, or of `m`, as argument `i`
    def arg_label(i : int; target : Label) {
        prog.a |> lea(arg_target(i), target)
        arg_settle(i)
    }

    def arg_lea(i : int; m : Mem) {
        prog.a |> lea(arg_target(i), m)
        arg_settle(i)
    }

    //! where argument `index` of a das call, an invoke or a string
    //! builder waits: 16 bytes each
    def out_arg(index : int) : Mem => mem(Reg.rsp, out_base(*prog) + 16 * index)

    //! the address of those arguments as argument `i` of a C call
    def arg_out(i : int) {
        if (out_base(*prog) == 0) {
            arg_reg(i, Reg.rsp)
        } else {
            arg_lea(i, mem(Reg.rsp, out_base(*prog)))
        }
    }

    //! register to memory at the value's width
    def put(m : Mem; r : Reg; bits : int) {
        let cls = int(r) >> 5
        if (cls == 5) {
            prog.a |> sse_store(Sse.movups, m, r)
        } elif (cls != 4) {
            prog.a |> mov(m, gp(bits, index_of(r)))
        } elif (bits == 128) {
            prog.a |> sse_store(Sse.movups, m, r)
        } elif (bits == 96) {
            let third = index_of(r) == 1 ? Reg.xmm0 : Reg.xmm1
            var z = m
            z.disp += 8
            prog.a |> sse_store(Sse.movsd, m, r)
            prog.a |> sse(Sse.movaps, third, r)
            prog.a |> shufps(third, third, 170)
            prog.a |> sse_store(Sse.movss, z, third)
        } else {
            prog.a |> sse_store(sized_sse(Sse.movss, bits), m, r)
        }
    }

    //! a general register takes the value, or the bit pattern of a float
    //! that is not in a register
    def load_gp(r : Reg; l : Loc) {
        if (l.kind == LocKind.reg) {
            if (is_xmm(l.reg)) {
                prog.a |> movd(r, l.reg)
            } elif (l.reg != r) {
                prog.a |> mov(r, l.reg)
            }
        } elif (l.kind == LocKind.mem) {
            if (l.bits == 8) {
                prog.a |> movzx(r, byte_ptr(l.mem))
            } elif (l.bits == 16) {
                prog.a |> movzx(r, word_ptr(l.mem))
            } else {
                prog.a |> mov(r, l.mem)
            }
        } elif (l.kind == LocKind.place) {
            prog.a |> lea(r, Label(id = l.then_id))
        } else {
            prog.a |> mov(r, l.imm)
        }
    }

    def load(r : Reg; l : Loc) {
        let cls = int(r) >> 5
        if (cls == 5) {
            load_wide(r, l)
        } elif (cls != 4) {
            load_gp(r, l)
        } elif (l.kind == LocKind.reg) {
            if (l.reg != r) {
                prog.a |> sse(Sse.movaps, r, l.reg)
            }
        } elif (l.kind == LocKind.place) {
            prog.a |> sse(Sse.movups, r, Label(id = l.then_id))
        } elif (l.kind == LocKind.mem && (l.bits == 128 || (l.bits == 96 && vec3_ldu))) {
            prog.a |> sse(Sse.movups, r, l.mem)
        } elif (l.kind == LocKind.mem && l.bits == 96) {
            var z = l.mem
            z.disp += 8
            prog.a |> sse(Sse.movss, r, z)
            prog.a |> shufps(r, r, 64)
            prog.a |> sse(Sse.movlps, r, l.mem)
        } elif (l.kind == LocKind.mem) {
            prog.a |> sse(sized_sse(Sse.movss, l.bits), r, l.mem)
        } elif (l.imm == 0l) {
            prog.a |> sse(Sse.xorps, r, r)
        } else {
            let bits = gp(l.bits, 2)
            prog.a |> mov(bits, l.imm)
            prog.a |> movd(r, bits)
        }
    }

    //! writes `l` to memory `to_bits` wide; the width is the value's own
    //! unless the destination says otherwise
    def store(m : Mem; l : Loc; to_bits : int = 0) {
        let bits = to_bits != 0 ? to_bits : l.bits
        if (l.kind == LocKind.reg) {
            put(m, l.reg, bits)
        } elif (bits > 64) {
            load(Reg.xmm0, l)
            put(m, Reg.xmm0, bits)
        } elif (l.kind == LocKind.imm && fits32(l.imm)) {
            prog.a |> mov(sized(m, bits), int(l.imm))
        } else {
            load_gp(gp(wide(bits), 0), l)
            prog.a |> mov(m, gp(bits, 0))
        }
    }

    //! a writable register holding `l`: its own register when it has one,
    //! else a pool register, else scratch `l` into eax or rax, a narrow
    //! signed value sign-extended to 32 bits
    def load_integer(l : Loc; sx : bool) {
        load(gp(wide(l.bits), 0), l)
        if (l.bits < 32 && sx) {
            prog.a |> movsx(Reg.eax, gp(l.bits, 0))
        }
    }


    //! how many pool registers are free: general ones, or xmm ones
    def spare(fp : bool) : int {
        var n = 0
        if (fp) {
            for (i in XPOOL) {
                break if (prog.win64 && i >= 6)
                n += owner[16 + i] == 0ul ? 1 : 0
            }
        } else {
            for (i in POOL) {
                n += owner[i] == 0ul ? 1 : 0
            }
        }
        return n
    }

    //! the value of the arm of a fork that ran first waits in `d` while
    //! the other arm is emitted. It stays there, pinned, when the pool
    //! still has three registers for that arm - an element reached by a
    //! computed index takes that many; otherwise it moves to a slot, so
    //! a chain of forks never pins the whole pool. The answer
    //! is the slot, or -1 for the pinned register
    def hold_arm(d : Reg; width : int) : int {
        if (index_of(d) != 0 && spare(is_xmm(d)) >= 3) {
            owner[owner_of(d)] = PINNED
            return -1
        }
        let s = alloc_slot()
        put(slot_mem(s), d, width)
        if (index_of(d) != 0) {
            owner[owner_of(d)] = 0ul
        }
        return s
    }

    //! a free pool register for an address; none with the function failed
    //! with `why` when the pool is empty
    def gp_or_fail(why : string; at : LineInfo) : Reg {
        let p = pool_reg(64, false)
        if (p == Reg.none) {
            fail(why, at)
        }
        return p
    }

    //! `d *= by`, a constant: a power of two is a shift, and three, five
    //! or nine times one is `lea` and a shift, each quicker than the
    //! multiply the rest take
    def times(d : Reg; by : int) {
        let twos = by > 0 ? int(ctz(uint(by))) : 0
        let odd = by >> twos
        if (odd != 1 && odd != 3 && odd != 5 && odd != 9) {
            prog.a |> imul(d, d, by)
            return
        }
        if (odd != 1) {
            prog.a |> lea(d, Mem(base = gp(64, index_of(d)), index = gp(64, index_of(d)),
                                 scale = odd - 1))
        }
        if (twos != 0) {
            prog.a |> shift(Shift.shl, d, twos)
        }
    }

    //! `d *= r`; a constant no instruction form takes goes through the
    //! scratch register 1
    def imul_loc(d : Reg; r : Loc) {
        if (r.kind == LocKind.reg) {
            prog.a |> imul(d, r.reg)
        } elif (r.kind == LocKind.mem) {
            prog.a |> imul(d, r.mem)
        } elif (fits32(r.imm)) {
            times(d, int(r.imm))
        } else {
            let s = gp(bits_of(d), 1)
            load(s, r)
            prog.a |> imul(d, s)
        }
    }

    //! a shift count that is not a constant goes to cl, ahead of the
    //! value it shifts
    def shift_count(r : Loc) {
        if (r.kind != LocKind.imm) {
            load(gp(wide(r.bits), 1), r)
        }
    }

    //! `d` shifted by the constant `r`, taken modulo the `bits` of `d`,
    //! or by cl
    def shift_by(op : Shift; d : Reg; r : Loc; bits : int) {
        if (r.kind == LocKind.imm) {
            prog.a |> shift(op, d, int(r.imm) & (bits - 1))
        } else {
            prog.a |> shift(op, d, Reg.cl)
        }
    }

    //! into rax: the pointer `l` holds when `through`, else the address
    //! of the place `l` is
    def pointer_or_address(l : Loc; through : bool) {
        if (through) {
            load(Reg.rax, l)
        } else {
            address(Reg.rax, l)
        }
        release(l)
    }

    //! the bits of `l` at the bottom of the xmm register `x`: in one
    //! instruction from a general register or from 4 bytes of memory and
    //! more, a `whole` vector or float as it is, anything else by way of
    //! eax or rax
    def in_xmm(x : Reg; l : Loc; whole : bool) {
        if (l.kind == LocKind.reg && !is_xmm(l.reg)) {
            prog.a |> movd(x, gp(wide(l.bits), index_of(l.reg)))
        } elif (whole || (l.kind == LocKind.mem && l.bits >= 32)) {
            var bytes = l
            bytes.fp = true
            load(x, bytes)
        } else {
            load_integer(l, false)
            prog.a |> movd(x, l.bits == 64 ? Reg.rax : Reg.eax)
        }
    }

    //! a null pointer `p` raises the interpreter's panic, unless the
    //! function is [unsafe_deref]
    def null_check(p : Loc; at : LineInfo) {
        return if (unchecked_deref)
        if (p.kind == LocKind.reg) {
            prog.a |> test(p.reg, p.reg)
        } else {
            prog.a |> alu(Alu.cmp, qword_ptr(p.mem), 0)
        }
        prog.a |> jcc(Cond.e, check("dereferencing null pointer", at))
    }

    //! the 32-bit value `l` in every lane of `x`: a constant of the blob
    //! as it is, a float spread from lane 0, an integer by way of eax
    def spread(x : Reg; l : Loc) {
        if (l.kind == LocKind.place) {
            load(x, l)
        } elif (l.fp) {
            load(x, l)
            prog.a |> shufps(x, x, 0)
        } else {
            load_integer(l, false)
            prog.a |> movd(x, Reg.eax)
            prog.a |> pshufd(x, x, 0)
        }
    }

    //! 16 bytes kept in the blob, the 32-bit lanes `x`, `y`, `z` and `w`:
    //! a constant of `lanes` lanes. The blob does not align them, so they
    //! are read with movups only
    def blob(x, y, z, w : uint; lanes : int) : Loc {
        let target = late_label(*prog)
        var c = WideConst(target = target)
        c.lanes[0] = x
        c.lanes[1] = y
        c.lanes[2] = z
        c.lanes[3] = w
        prog.wide |> push(c)
        return Loc(kind = LocKind.place, bits = 128, fp = true, lanes = lanes, then_id = target.id)
    }

    //! the constant of the blob with `bits` in every 32-bit lane
    def every(bits : uint) : Loc => blob(bits, bits, bits, bits, 4)

    //! every lane of `x` inverted, with `ones` made all ones
    def invert(x, ones : Reg) {
        prog.a |> sse(Sse.pcmpeqd, ones, ones)
        prog.a |> sse(Sse.pxor, x, ones)
    }

    //! the operand `arg`, ready to read: a vector of three small lanes is
    //! copied into the 16 bytes of a slot, the rest of them zero
    def lane_operand(arg : Expression const?) : Lanes {
        let t = arg._type
        if (isWideValue(t)) {
            let l = take_loc(arg)
            return is_ymm_value(l) ? Lanes(l = l) : Lanes(l = l, placed = true)
        } elif (is_small3(t)) {
            let l = small3_vector(take_ref(arg), t.sizeOf)
            return Lanes(l = l, at = l.mem, placed = true)
        }
        return Lanes(l = take(arg))
    }

    //! the memory of the wide value `l`: where it is, or behind its
    //! pointer, loaded into `r`. Answers whether `r` was taken
    def wide_at(var at : Mem&; l : Loc; r : Reg; site : LineInfo) : bool {
        if (l.kind == LocKind.mem) {
            at = l.mem
            return false
        }
        if (l.kind != LocKind.ind) {
            fail("a wide vector with no place in memory", site)
        }
        address(r, l)
        at = mem(r)
        return true
    }

    //! how many bytes of a wide operand one step of a lane operation
    //! takes: 32 where the code has the instructions for it - AVX for
    //! lanes of floats, AVX2 for any other - else 16
    def wide_step(floats : bool) : int =>
        (floats ? prog.features.avx : prog.features.avx2) ? 32 : 16

    //! the vector register `x` at the width of a step
    def stepped(x : Reg) : Reg => vec_of(x, 8 * lane_step)

    //! the upper halves of the ymm registers become zero ahead of code
    //! that is not this function's own
    def clean_wide() {
        if (wide_ops && prog.features.avx) {
            prog.a |> vzeroupper()
        }
    }

    //! the 16 bytes from `by` on of the operand `o` in an xmm register:
    //! the one they are in already, or `x`, which they are loaded into
    def bytes_at(o : Lanes; by : int; x : Reg) : Reg {
        if (o.placed) {
            prog.a |> sse(Sse.movups, x, shifted(o.at, by))
            return x
        }
        if (is_ymm_value(o.l)) {
            return vec_of(o.l.reg, 128) if (by == 0)
            prog.a |> vextractf128(x, o.l.reg, 1)
            return x
        }
        let from = o.l.kind == LocKind.reg && is_xmm(o.l.reg) ? o.l.reg : x
        if (from == x) {
            in_xmm(x, o.l, o.l.fp)
        }
        return from if (by == 0)
        prog.a |> pshufd(x, from, by == 8 ? 238 : by / 4 * 85)
        return x
    }

    //! the lanes in the `n` bytes from `by` on of the operand `o`,
    //! widened by `row` into `d`: straight from memory that holds as
    //! many, else through the xmm register `x`
    def widened_bytes(row : Sse38; d : Reg; o : Lanes; by, n : int; x : Reg) {
        if (o.placed || (o.l.kind == LocKind.mem && o.l.bits >= 8 * (by + n))) {
            prog.a |> sse38(row, d, shifted(o.placed ? o.at : o.l.mem, by))
        } else {
            prog.a |> sse38(row, d, bytes_at(o, by, x))
        }
    }

    //! one step of the operand `o`, the `k`th of a wide one, into the
    //! vector register `x`
    def read_lanes(o : Lanes; k : int; x : Reg) {
        if (o.placed) {
            prog.a |> sse(Sse.movups, stepped(x), shifted(o.at, lane_step * k))
        } elif (is_ymm_value(o.l)) {
            load_wide(stepped(x), o.l)
        } else {
            in_xmm(x, o.l, o.l.fp)
        }
    }

    //! the register step `k` of the operand `o` is read from: the one it
    //! is in, which the caller does not write, else `x`, which it is
    //! loaded into
    def lane_reg(o : Lanes; k : int; x : Reg) : Reg {
        return bytes_at(o, 16 * k, x) if (lane_step == 16)
        return o.l.reg if (is_ymm_value(o.l))
        read_lanes(o, k, x)
        return stepped(x)
    }

    //! what a lane instruction of the legacy encoding needs first: `a`
    //! moved to `d`, which it both reads and writes
    def legacy_first(d, a, b : Reg) {
        return if (a == d)
        if (b == d) {
            panic("jit_x64: a legacy lane instruction would write over its second source")
        }
        prog.a |> sse(Sse.movaps, d, a)
    }

    //! `d` takes the row `op` of every lane of `a` and `b`: one
    //! instruction of the VEX encoding, which changes neither; of the
    //! legacy one a move of `a` first, where `a` is not `d` already
    def lane_op(op : Sse; d, a, b : Reg) {
        if (prog.a.vex) {
            prog.a |> sse(op, d, a, b)
            return
        }
        legacy_first(d, a, b)
        prog.a |> sse(op, d, b)
    }

    //! `lane_op` of an `Sse38` row
    def lane_op38(op : Sse38; d, a, b : Reg) {
        if (prog.a.vex) {
            prog.a |> sse38(op, d, a, b)
            return
        }
        legacy_first(d, a, b)
        prog.a |> sse38(op, d, b)
    }

    //! the low `width` bytes of eax, 1 or 2 of them, in every lane of
    //! that width of the xmm register `x`
    def lane_in_every(x : Reg; width : int) {
        prog.a |> movzx(Reg.eax, gp(8 * width, 0))
        prog.a |> imul(Reg.eax, Reg.eax, width == 1 ? 16843009 : 65537)
        prog.a |> movd(x, Reg.eax)
        prog.a |> pshufd(x, x, 0)
    }

    //! the half floats in xmm0 and in xmm1 widened to floats where they
    //! are: four in each xmm register, or all `eight` in ymm0 and ymm1.
    //! F16C
    def widen_halves(eight : bool) {
        prog.a |> vcvtph2ps(eight ? Reg.ymm0 : Reg.xmm0, Reg.xmm0)
        prog.a |> vcvtph2ps(eight ? Reg.ymm1 : Reg.xmm1, Reg.xmm1)
    }

    //! the upper halves of the ymm registers cleared after scratch use
    //! of one, in a function that keeps no wide value: a function that
    //! does clears them itself before it calls out
    def scratch_ymm_done() {
        if (!wide_ops) {
            prog.a |> vzeroupper()
        }
    }

    //! the low `lanes` 16-bit lanes of xmm0 kept and the rest cleared
    def keep_half_lanes(lanes : int) {
        spread(Reg.xmm1, half_lanes_of(0xffffu, lanes))
        prog.a |> sse(Sse.pand, Reg.xmm0, Reg.xmm1)
    }

    //! what the body of a lane operation finds ready before its first
    //! step: the wide operands that are in registers settled; with
    //! `wide`, each operand from `first` on that is one value for every
    //! lane in every lane of `t`; and `splat`, when it is not 0, in every
    //! 32-bit lane of `t`
    def ready_lanes(var ops : array<Lanes>; first : int; t : Reg; splat : uint; wide : bool) {
        settle_lanes(ops)
        for (i in range(first, length(ops))) {
            if (wide && is_spread(ops[i])) {
                spread(t, ops[i].l)
                both_halves(t, lane_step)
            }
        }
        if (splat != 0u) {
            spread(t, every(splat))
            both_halves(t, lane_step)
        }
    }

    //! the 16 bytes of the xmm register `x` in both halves of its ymm
    //! register, when a step takes 32 bytes
    def both_halves(x : Reg; step : int) {
        if (step == 32) {
            prog.a |> vinsertf128(vec_of(x, 256), vec_of(x, 128), 1)
        }
    }

    //! 16 bytes of the blob with `word` in the first `lanes` 16-bit
    //! lanes and zeros in the rest
    def half_lanes_of(word : uint; lanes : int) : Loc {
        let pair = word | (word << 16u)
        return blob(lanes >= 2 ? pair : word, lanes >= 4 ? pair : (lanes == 3 ? word : 0u),
                    lanes == 8 ? pair : 0u, lanes == 8 ? pair : 0u, 4)
    }

    //! the half float `l` as a float, the value of `e`: vcvtph2ps of
    //! its 16 bits. F16C
    def half_to_float(e : Expression const?; l : Loc) {
        load_integer(l, false)
        release(l)
        prog.a |> movd(Reg.xmm0, Reg.eax)
        prog.a |> vcvtph2ps(Reg.xmm0, Reg.xmm0)
        result(e, Reg.xmm0, 32)
    }

    //! the float `l` as a half float, a value of `bits` bits, the value
    //! of `e`: vcvtps2ph rounded to the nearest, ties to even. F16C
    def float_to_half(e : Expression const?; l : Loc; bits : int) {
        load(Reg.xmm0, l)
        release(l)
        prog.a |> vcvtps2ph(Reg.xmm0, Reg.xmm0, 0)
        prog.a |> movd(Reg.eax, Reg.xmm0)
        prog.a |> movzx(Reg.eax, Reg.ax)
        result(e, Reg.eax, bits)
    }

    //! the result of a lane operation in the xmm register `x` becomes the
    //! value of `expr`: a vector of three small lanes in bytes of the
    //! frame, a vector of 32-bit lanes or of 16 bytes in a register, and
    //! a narrower vector or a whole number in a general register, a
    //! 16-bit one with its upper half clear
    def lanes_out(expr : Expression const?; x : Reg) {
        let t = expr._type
        if (is_small3(t)) {
            if (x != Reg.xmm0) {
                prog.a |> sse(Sse.movaps, Reg.xmm0, x)
            }
            small3_place(expr)
        } elif (is_fp(t)) {
            result(expr, x, scalar_bits(t), lanes_of(t))
        } else {
            let bits = scalar_bits(t)
            let r = gp(wide(bits), 0)
            prog.a |> movd(r, x)
            if (bits == 16) {
                prog.a |> movzx(Reg.eax, gp(16, 0))
            }
            result(expr, r, bits)
        }
    }

    //! `body` once for each step of the operands' `bytes`, which it
    //! reads itself; with a `home`, the register it answers is
    //! written to the same bytes there. A step is `lane_step` bytes,
    //! and the caller sets it. A wide value behind a pointer is read
    //! through a scratch register of its own, rax, rcx, rdx and ADDR
    //! in turn: at most three operands and the home, which with
    //! `scratch_for_body` takes ADDR and leaves the rest to the body.
    //! The answer is the register of the last step
    def lane_chunks(var ops : array<Lanes>; home : Loc; bytes : int; site : LineInfo;
                    body : block<(ops : array<Lanes>; k : int) : Reg>;
                    scratch_for_body : bool = false) : Reg {
        let through = fixed_array(Reg.rax, Reg.rcx, Reg.rdx, ADDR)
        var next = 0
        for (o in ops) {
            if (o.placed && wide_at(o.at, o.l, through[next], site)) {
                next ++
            }
        }
        var home_at = Mem()
        let homed = home.kind != LocKind.none
        if (homed) {
            wide_at(home_at, home, scratch_for_body ? ADDR : through[next], site)
        }
        var x = Reg.none
        for (k in range(bytes / lane_step)) {
            x = invoke(body, ops, k)
            if (homed) {
                prog.a |> sse_store(Sse.movups, shifted(home_at, lane_step * k), x)
            }
        }
        return x
    }

    //! the wide operands that are in registers go to memory, unless a
    //! step takes the whole of one
    def settle_lanes(var ops : array<Lanes>) {
        return if (lane_step == 32)
        for (o in ops) {
            if (is_ymm_value(o.l)) {
                o.l = wide_parked(o.l)
                o.placed = true
            }
        }
    }

    //! true for an operand of a wide operation that is one value for
    //! every lane, to be spread
    def is_spread(o : Lanes) : bool => !o.placed && !is_ymm_value(o.l)

    //! `body` with a step of `step` bytes, 16 or 32: `lane_step`, `x0`
    //! and `x1` are of that width while it runs
    def at_step(step : int; body : block) {
        lane_step = step
        x0 = stepped(Reg.xmm0)
        x1 = stepped(Reg.xmm1)
        invoke(body)
        lane_step = 16
        x0 = Reg.xmm0
        x1 = Reg.xmm1
    }

    //! lowers `expr` over the operands `ops` a step at a time: `body`
    //! reads their `k`th step and answers the vector register that holds
    //! that of the result. A step is 16 bytes, or `step` bytes of a wide
    //! result. `t` is the body's too, at the width of a step: it holds
    //! `splat` in every 32-bit lane when that is not 0, and the scalar
    //! operand of a wide result in every lane
    def lanes_over(expr : Expression const?; var ops : array<Lanes>; t : Reg; splat : uint;
                   step : int; body : block<(ops : array<Lanes>; k : int; t : Reg) : Reg>) {
        let wide = isWideValue(expr._type)
        at_step(wide ? step : 16) {
            ready_lanes(ops, 0, t, splat, wide)
            lane_results(expr, ops, false) $(o, k) {
                return invoke(body, o, k, t == Reg.none ? t : stepped(t))
            }
        }
    }

    //! the value of `expr` from the steps `body` makes of it, over
    //! operands that are ready, at the step `at_step` set. With
    //! `scratch_for_body` the body makes its answer in `x0`, spends `x0`
    //! and `x1` alone, and may use the general scratch registers no
    //! operand's address is in
    def lane_results(expr : Expression const?; var ops : array<Lanes>;
                     scratch_for_body : bool;
                     body : block<(ops : array<Lanes>; k : int) : Reg>) {
        let t = expr._type
        let wide = isWideValue(t)
        //! a result one step makes whole stays in a register, unless its
        //! consumer named the memory it is built in
        let rides_out = (wide && lane_step == 32 && t.sizeOf == 32
            && made(expr).kind == LocKind.none)
        //! the body makes such a result in `x0`: a register of the pool
        //! when it has one, so that the answer is where it stays
        let stays = rides_out || (scratch_for_body && !wide && is_fp(t))
        let own = stays ? alloc_xmm() : Reg.none
        if (own != Reg.none) {
            x0 = stepped(own)
        }
        let home = wide && !rides_out ? wide_home(expr) : Loc()
        let x = lane_chunks(ops, home, wide ? t.sizeOf : 16, expr.at, body, scratch_for_body)
        for (o in ops) {
            release(o.l)
        }
        if (own != Reg.none) {
            if (x != x0) {
                prog.a |> sse(Sse.movaps, x0, x)
            }
            if (wide) {
                set_loc(expr, ymm_value(x0))
            } else {
                finish(expr, own, scalar_bits(t), lanes_of(t))
            }
        } elif (rides_out) {
            wide_result(expr, x)
        } elif (wide) {
            set_loc(expr, home)
        } else {
            lanes_out(expr, x)
        }
    }

    //! lowers the call `expr` a step at a time over its arguments, as
    //! `lanes_over` does. With `temp`, `t` is a register of the pool, and
    //! the call stays the runtime's when the pool has none to give;
    //! without, `t` is the second scratch register, which the body
    //! leaves alone when it holds `splat`
    def lanewise(expr : ExprCall const?; temp : bool; splat : uint; step : int;
                 body : block<(ops : array<Lanes>; k : int; t : Reg) : Reg>) : bool {
        let t = temp ? pool_reg(128, true) : Reg.xmm1
        return false if (t == Reg.none)
        var ops <- [for (arg in expr.arguments); lane_operand(arg)]
        lanes_over(expr, ops, t, splat, step, body)
        if (temp) {
            release_reg(t)
        }
        return true
    }

    //! an end of a range in a slot of its own, where it stays while the
    //! loop runs; a constant as it is
    def held_aside(l : Loc; bits : int) : Loc {
        return l if (l.kind == LocKind.imm || l.slot >= 0)
        let s = alloc_slot()
        prog.a |> mov(slot_mem(s), read_reg(l, 0))
        release(l)
        return Loc(kind = LocKind.mem, mem = slot_mem(s), bits = bits, slot = s)
    }

    //! `p` moved to element `index` of `stride` bytes. The index is
    //! compared with `bound` elements, with the size in the header of the
    //! dynamic array `p` points at for 0, and with nothing for -1; a
    //! dynamic array's `p` moves to its data
    def index_into(p : Reg; index : Loc; stride, bound : int; at : LineInfo) {
        load(gp(index.bits, 0), index)
        release(index)
        if (bound >= 0 && !unchecked_index) {
            if (bound > 0) {
                prog.a |> alu(Alu.cmp, gp(index.bits, 0), bound)
            } else {
                prog.a |> alu(Alu.cmp, Reg.rax, mem(p, ARRAY_SIZE))
            }
            prog.a |> jcc(Cond.ae, check("index out of range", at))
        } elif (index.bits == 32) {
            prog.a |> movsxd(Reg.rax, Reg.eax)
        }
        if (bound == 0) {
            prog.a |> mov(p, mem(p, ARRAY_DATA))
        }
        if (stride == 1 || stride == 2 || stride == 4 || stride == 8) {
            //! the addressing mode scales the index by itself
            prog.a |> lea(p, Mem(base = p, index = Reg.rax, scale = stride))
        } else {
            times(Reg.rax, stride)
            prog.a |> alu(Alu.add, p, Reg.rax)
        }
    }

    //! a value of type `shape` from `src` to `dst` unless they are one
    //! place; a `moved` source is left zeroed
    def place_copy(dst, src : Loc; shape : TypeDeclPtr; moved : bool) {
        return if (same_place(src, dst))
        let size = shape.sizeOf
        var thirds : array<int>
        if (size < LOOP_BYTES) {
            vec3_starts(shape, 0, thirds)
        }
        fill_bytes(dst, src, size, thirds)
        if (moved) {
            zero_bytes(src, size)
        }
    }

    //! where `e` is, for a consumer that needs a place in memory; the
    //! function fails with `why` when it is not one
    def place_ref(e : Expression const?; why : string; at : LineInfo) : Loc {
        let l = take_ref(e)
        if (!is_place(l)) {
            fail(why, at)
        }
        return l
    }

    //! the place the pointer `p` points at; none for a constant pointer
    def pointed_place(p : Loc) : Loc {
        return Loc(kind = LocKind.ind, reg = p.reg) if (p.kind == LocKind.reg)
        return Loc(kind = LocKind.ind, mem = p.mem, slot = p.slot) if (p.kind == LocKind.mem)
        return Loc()
    }

    //! where `e` is, left where it was recorded; none before it has a
    //! value
    def peek(e : Expression const?) : Loc => locs?[key(e)] ?? Loc()

    //! the memory the consumer of `expr` named for it to be built in;
    //! none when it named none
    def made(expr : Expression const?) : Loc => making?[key(expr)] ?? Loc()

    //! `made(expr)`, taken out of `making`
    def take_made(expr : Expression const?) : Loc {
        let home = made(expr)
        making |> erase(key(expr))
        return home
    }

    //! compares the counter of `src` with its limit; the answer is the
    //! condition of a counter at its end
    def counter_test(src : LoopSource) : Cond {
        var counter = src.reg
        if (counter == Reg.none) {
            counter = gp(src.bits, 0)
            prog.a |> mov(counter, src.counter)
        }
        alu_loc(Alu.cmp, counter, src.limit)
        return src.is_unsigned ? Cond.ae : Cond.ge
    }

    //! the counter of `src` moves on by its step
    def counter_step(src : LoopSource) {
        if (src.reg != Reg.none) {
            prog.a |> alu(Alu.add, src.reg, src.step)
        } else {
            prog.a |> alu(Alu.add, sized(src.counter, src.bits), src.step)
        }
    }

    //! the rounds a range loop makes, into the 64-bit register of
    //! `src`: its limit less its start, each widened by its own sign so
    //! the difference cannot wrap; a range with nothing in it leaves for
    //! `done`
    def rounds_left(src : LoopSource; done : Label) {
        let rounds = gp(64, index_of(src.reg))
        if (src.start.kind == LocKind.imm && src.limit.kind == LocKind.imm) {
            //! a 32-bit constant is kept as its bit pattern sign-extended: each
            //! end is widened by the sign of the range first
            let count = (constant_value(src.limit.imm, src.bits, !src.is_unsigned)
                - constant_value(src.start.imm, src.bits, !src.is_unsigned))
            let wide_unsigned = src.is_unsigned && src.bits == 64
            let none = (wide_unsigned ? uint64(src.limit.imm) <= uint64(src.start.imm)
                : count <= 0l)
            if (none) {
                prog.a |> jmp(done)
            } else {
                prog.a |> mov(rounds, count)
            }
            return
        }
        widened(Reg.rax, src.limit, src)
        widened(Reg.rcx, src.start, src)
        prog.a |> alu(Alu.cmp, Reg.rax, Reg.rcx)
        prog.a |> jcc(src.is_unsigned && src.bits == 64 ? Cond.be : Cond.le, done)
        prog.a |> alu(Alu.sub, Reg.rax, Reg.rcx)
        prog.a |> mov(rounds, Reg.rax)
    }

    //! an end of the range of `src` in the 64-bit register `r`, widened
    //! the same way
    def widened(r : Reg; l : Loc; src : LoopSource) {
        if (src.bits == 64) {
            load(r, l)
        } elif (l.kind == LocKind.imm) {
            prog.a |> mov(r, constant_value(l.imm, src.bits, !src.is_unsigned))
        } else {
            load(gp(32, index_of(r)), l)
            if (!src.is_unsigned) {
                prog.a |> movsxd(r, gp(32, index_of(r)))
            }
        }
    }

    //! a register of the pool the caller may write, holding `l`: its own
    //! when it has one, else a fresh one `l` is loaded into. None, with
    //! `l` as it was, when the pool is empty
    def pool_own(l : Loc) : Reg {
        return l.reg if (l.kind == LocKind.reg && !l.homed)
        let r = pool_reg(l.bits, l.fp)
        if (r != Reg.none) {
            load(r, l)
            release(l)
        }
        return r
    }

    //! `pool_own`, or with the pool empty the first scratch register
    def own_reg(l : Loc) : Reg {
        let r = pool_own(l)
        return r if (r != Reg.none)
        let s = scratch(l.bits, l.fp, 0)
        load(s, l)
        release(l)
        return s
    }

    //! a register to read `l` from, loaded into the scratch register
    //! `index` when it lives elsewhere; the value stays `l`'s
    def read_reg(l : Loc; index : int) : Reg {
        return l.reg if (l.kind == LocKind.reg)
        let r = scratch(l.bits, l.fp, index)
        load(r, l)
        return r
    }

    //! moves the value in `r` to a fresh slot and answers where it is now
    def into_slot(r : Reg; width : int; lanes : int = 0) : Loc {
        let bits = value_width(width, lanes)
        let s = alloc_slot()
        if (is_xmm(r)) {
            put(slot_mem(s), r, bits)
        } else {
            prog.a |> mov(slot_mem(s), r)
        }
        return Loc(kind = LocKind.mem, mem = slot_mem(s), bits = bits, fp = is_xmm(r),
                   lanes = lanes, slot = s)
    }

    def to_slot(e : Expression const?; r : Reg; width : int; lanes : int = 0) {
        set_loc(e, into_slot(r, width, lanes))
    }

    //! records `r` as the value of `e`; a value computed in a scratch
    //! register moves to a fresh slot
    def finish(e : Expression const?; r : Reg; bits : int; lanes : int = 0) {
        if (index_of(r) == 0) {
            to_slot(e, r, bits, lanes)
        } else {
            set_loc(e,
                    Loc(kind = LocKind.reg, reg = r, bits = value_width(bits, lanes),
                        fp = is_xmm(r), lanes = lanes))
        }
    }

    //! records the value an instruction left in the scratch register `r`
    //! as the value of `e`
    def result(e : Expression const?; r : Reg; bits : int; lanes : int = 0) {
        let d = is_xmm(r) ? alloc_xmm() : alloc_gp(bits)
        if (d == Reg.none) {
            to_slot(e, r, bits, lanes)
        } else {
            let start = length(prog.a.code)
            load(d, Loc(kind = LocKind.reg, reg = r))
            if (!is_xmm(r)) {
                note_move(d, r, start)
            }
            set_loc(e,
                    Loc(kind = LocKind.reg, reg = d, bits = value_width(bits, lanes),
                        fp = is_xmm(r), lanes = lanes))
        }
    }

    //! the flags are the value when a branch consumes them; anywhere else
    //! they become 0 or 1 in a register
    def flags_value(expr : Expression const?; cond : Cond; unordered : bool) {
        if (branch_conds |> key_exists(key(expr))) {
            set_loc(expr, Loc(kind = LocKind.flags, cond = cond, bits = 8, unordered = unordered))
            return
        }
        if (!unordered) {
            prog.a |> setcc(cond, Reg.al)
        } elif (cond == Cond.e) {
            prog.a |> setcc(Cond.np, Reg.al)
            prog.a |> setcc(Cond.e, Reg.cl)
            prog.a |> alu(Alu.and, Reg.al, Reg.cl)
        } else {
            prog.a |> setcc(Cond.p, Reg.al)
            prog.a |> setcc(Cond.ne, Reg.cl)
            prog.a |> alu(Alu.or, Reg.al, Reg.cl)
        }
        let d = alloc(32, false)
        prog.a |> movzx(d, Reg.al)
        finish(expr, d, 8)
    }

    //! the memory a compound assignment writes, or with `register_too`
    //! the register its variable lives in; the function fails when the
    //! target is neither
    def assign_target(expr : ExprOp2 const?; register_too : bool = false) : Loc {
        let l = direct(take_ref(expr.left))
        if (l.kind != LocKind.mem && !(register_too && l.homed)) {
            fail("operator {expr.op} on an unsupported target", expr.at)
        }
        return l
    }

    //! the end of a compound assignment: both sides are done with
    def assigned(expr : Expression const?; r, l : Loc) {
        release(r)
        release(l)
        done(expr)
    }

    //! notes the move of the scratch register `from` into the pool
    //! register `to` that starts at `start` and ends the code
    def note_move(to, from : Reg; start : int) {
        moved_from = from
        moved_to = to
        moved_start = start
        moved_end = length(prog.a.code)
    }

    //! the register `r` holds, as `unmoved` gives it to a consumer
    def unmoved_reg(r : Reg) : Reg =>
        unmoved(Loc(kind = LocKind.reg, reg = r)).reg

    //! `l` for a consumer that reads it once, in the next instruction it
    //! emits, and is its last: a value `result` has just moved out of a
    //! scratch register is read where it was, and the move is taken back.
    //! A label bound at the move or after it keeps the move: code jumps
    //! there
    def unmoved(l : Loc) : Loc {
        return l if (l.kind != LocKind.reg || moved_end != length(prog.a.code) || l.reg != moved_to
                     || prog.a.bound_last >= moved_start)
        prog.a.code |> resize(moved_start)
        moved_end = -1
        owner[owner_of(l.reg)] = 0ul
        var res = l
        res.reg = is_vec(l.reg) ? moved_from : gp(bits_of(l.reg), index_of(moved_from))
        return res
    }

    //! `op dst, r`; an operand no instruction form takes directly goes
    //! through rcx
    def alu_loc(op : Alu; dst : Reg; r : Loc) {
        if (r.kind == LocKind.reg) {
            prog.a |> alu(op, dst, r.reg)
        } elif (r.kind == LocKind.mem && r.bits >= 32) {
            prog.a |> alu(op, dst, r.mem)
        } elif (r.kind == LocKind.imm && fits32(r.imm)) {
            prog.a |> alu(op, dst, int(r.imm))
        } else {
            let s = gp(bits_of(dst), 1)
            load(s, r)
            prog.a |> alu(op, dst, s)
        }
    }

    //! `op dst, src`; with a `first`, the VEX form `op dst, first, src`,
    //! which changes neither source
    def row_of(op : Sse; dst, first, src : Reg) {
        if (first == Reg.none) {
            prog.a |> sse(op, dst, src)
        } else {
            prog.a |> sse(op, dst, first, src)
        }
    }

    //! `row_of` with its source in memory
    def row_at(op : Sse; dst, first : Reg; src : Mem) {
        if (first == Reg.none) {
            prog.a |> sse(op, dst, src)
        } else {
            prog.a |> sse(op, dst, first, src)
        }
    }

    //! `op dst, r` for a packed row, or `op dst, first, r`: its memory
    //! form wants 16 aligned bytes, so anything not in a register goes
    //! through xmm1
    def vec_loc(op : Sse; dst : Reg; r : Loc; first : Reg = Reg.none) {
        row_of(op, dst, first, read_reg(r, 1))
    }

    //! the float row `op` applied to `d` and `r`, packed for a vector and
    //! sized for a scalar; with a `first`, `d` takes the row of `first`
    //! and `r`
    def float_op(op : Sse; d : Reg; r : Loc; first : Reg = Reg.none) {
        if (r.lanes != 0) {
            vec_loc(packed(op), d, r, first)
        } else {
            sse_loc(sized_sse(op, r.bits), d, r, first)
        }
    }

    //! true for a variable read in its own xmm register by code of the
    //! VEX encoding: an operator reads it there and makes its answer in
    //! a fresh register, with no copy of the variable
    def reads_in_place(l : Loc) : bool =>
        prog.a.vex && l.kind == LocKind.reg && l.homed && !l.stores && is_xmm(l.reg)

    //! `op dst, r` for a float row, or `op dst, first, r`; a constant
    //! goes through xmm1
    def sse_loc(op : Sse; dst : Reg; r : Loc; first : Reg = Reg.none) {
        if (r.kind == LocKind.reg) {
            row_of(op, dst, first, r.reg)
        } elif (r.kind == LocKind.mem) {
            row_at(op, dst, first, r.mem)
        } else {
            load(Reg.xmm1, r)
            row_of(op, dst, first, Reg.xmm1)
        }
    }

    def spill(i : int) {
        let k = owner[i]
        if (k >= FIRST_VALUE && locs |> key_exists(k)) {
            var l = Loc()
            locs |> get(k) $(v) {
                l = v
            }
            if (is_ymm_value(l)) {
                locs |> insert(k, wide_parked(l))
                return
            }
            let s = alloc_slot()
            if (l.kind == LocKind.ind) {
                prog.a |> mov(slot_mem(s), l.reg)
                l.reg = Reg.none
                l.mem = slot_mem(s)
                l.slot = s
                locs |> insert(k, l)
            } else {
                if (l.fp) {
                    put(slot_mem(s), l.reg, l.bits)
                } else {
                    prog.a |> mov(slot_mem(s), unmoved_reg(l.reg))
                }
                locs |> insert(k,
                               Loc(kind = LocKind.mem, mem = slot_mem(s), bits = l.bits, fp = l.fp,
                                   lanes = l.lanes, slot = s, then_id = l.then_id))
            }
            owner[i] = 0ul
        }
    }

    //! moves every value living in a pool register to a slot, where it
    //! stays
    def spill_pool() {
        for (i in POOL) {
            spill(i)
        }
        for (i in XPOOL) {
            spill(16 + i)
        }
    }

    //! the register the plan gave `arg`, none when it lives in memory
    def give_home(arg : Variable const?) : Reg {
        let h = reg_homes?[intptr(arg)] ?? Home()
        call_free_live += h.call_free ? 1 : 0
        if (h.ends_at != 0ul) {
            home_depths |> insert(intptr(arg), length(scope_marks))
        }
        return h.reg
    }

    //! an argument of a call that is the last read of a variable whose
    //! register ends there: the variable is live no longer, in this
    //! scope and in each one opened since it took the register
    def note_last_use(arg : Expression const?) {
        return if (empty(home_depths))
        let named = named_variable(arg)
        return if (named == null)
        let h = reg_homes?[intptr(named.variable)] ?? Home()
        return if (h.ends_at == 0ul || h.ends_at != intptr(named))
        call_free_live --
        for (at in range(home_depths?[intptr(named.variable)] ?? 0, length(scope_marks))) {
            scope_marks[at] --
        }
    }

    //! the pool registers the plan gave variables of `body` leave the
    //! pool while that body is compiled
    def take_pool_homes(body : uint64) {
        let mask = pool_bodies?[body] ?? 0
        for (h in range(KEPT_HOMES, length(HOMES))) {
            if ((mask & (1 << h)) != 0) {
                owner[HOMES[h]] = HOME
            }
        }
        for (x in range(16)) {
            if ((mask & xmm_home_bit(x)) != 0) {
                owner[16 + x] = HOME
            }
        }
    }

    def open_scope() {
        scope_marks |> push(call_free_live)
    }

    //! the variables the closing block declared are no longer live
    def close_scope() {
        call_free_live = scope_marks[length(scope_marks) - 1]
        scope_marks |> pop()
    }

    //! a call is next. With a variable live in a register a call
    //! changes, the plan missed this call: the function fails, and is
    //! planned again without those registers. A call that `takes_ymm`
    //! has its parameters in the upper halves this would clear; after a
    //! `tail` call nothing of the function runs, so it needs no register
    //! kept
    def about_to_call(what : string; takes_ymm : bool = false; tail : bool = false) {
        if (call_free_live != 0 && !tail) {
            fail("{CALL_NOT_PLANNED}: {what}", LineInfo())
        }
        if (!takes_ymm) {
            clean_wide()
        }
    }

    //! a use of a variable that lives in a register is that register: a
    //! store writes it, a read waits there for its consumer
    def home_use(expr : ExprVar const?) {
        let h = reg_homes?[intptr(expr.variable)] ?? Home()
        if (h.body != this_block) {
            fail("variable {expr.name} lives in a register of another body", expr.at)
        } elif (holds_address(expr.variable, expr.varFlags.argument)) {
            //! the address is copied before it is followed: whoever follows it
            //! may change the register it is in
            let p = gp_or_fail("no register for the address {expr.name} holds", expr.at)
            return if (p == Reg.none)
            prog.a |> mov(p, gp(64, index_of(h.reg)))
            var l = typed(Loc(kind = LocKind.ind, reg = p), expr.variable._type)
            l.imm = int64(intptr(expr.variable))
            prog.address_reads ++
            set_loc(expr, l)
        } else {
            var l = typed(Loc(kind = LocKind.reg, reg = h.reg, homed = true,
                              stores = expr.varFlags.write), expr.variable._type)
            if (is_ymm(h.reg)) {
                l.bits = 256
                l.fp = true
            } else {
                l.bits = value_width(l.bits, l.lanes)
            }
            set_loc(expr, l)
        }
    }

    //! one call of a function of the runtime, its arguments already where
    //! the host's convention wants them
    def call_runtime(id : ExternId) {
        about_to_call(extern_name(id))
        prog.a |> call(*prog |> runtime_slot(id))
    }

    //! keeps the bytes of a source place and answers where they are in
    //! `places`
    def remember(at : LineInfo) : int {
        let offset = length(places)
        unsafe {
            let bytes = addr<uint8?>(at)
            for (i in range(typeinfo sizeof(at))) {
                places |> push(bytes[i])
            }
        }
        return offset
    }

    //! a label of the source place `at`, a record of the data area
    def place(at : LineInfo) : Label {
        let l = late_label(*prog)
        placed |> push(Place(target = l, at = remember(at)))
        return l
    }

    //! locks or unlocks, in place, the dynamic array whose address is in
    //! slot `held`, as the runtime does: an array with an exempting flag
    //! is left alone; the first lock finds no mark and sets it, a later
    //! one finds it and a count that has room for one more; an unlock
    //! finds the mark and a count above zero, and the last one clears the
    //! mark. Anything else goes to `failed`. It changes rax and rcx and
    //! makes no call
    def array_lock(held : int; unlock : bool; failed : Label) {
        let over = new_label(prog.a)
        let mark = dword_ptr(mem(Reg.rcx, ARRAY_MARK))
        prog.a |> mov(Reg.rcx, slot_mem(held))
        prog.a |> mov(Reg.eax, dword_ptr(mem(Reg.rcx, ARRAY_FLAGS)))
        prog.a |> test(Reg.eax, int(ARRAY_LOCK_EXEMPT_FLAGS))
        prog.a |> jcc(Cond.ne, over)
        prog.a |> mov(Reg.eax, dword_ptr(mem(Reg.rcx, ARRAY_LOCK)))
        if (unlock) {
            prog.a |> alu(Alu.cmp, mark, int(ARRAY_MAGIC))
            prog.a |> jcc(Cond.ne, failed)
            prog.a |> alu(Alu.sub, Reg.eax, 1)
            prog.a |> jcc(Cond.b, failed)
            //! the store leaves the flags of the subtraction as they are
            prog.a |> mov(mem(Reg.rcx, ARRAY_LOCK), Reg.eax)
            prog.a |> jcc(Cond.ne, over)
            prog.a |> mov(mark, 0)
        } else {
            let later = new_label(prog.a)
            let counted = new_label(prog.a)
            prog.a |> test(Reg.eax, Reg.eax)
            prog.a |> jcc(Cond.ne, later)
            prog.a |> alu(Alu.cmp, mark, 0)
            prog.a |> jcc(Cond.ne, failed)
            prog.a |> mov(mark, int(ARRAY_MAGIC))
            prog.a |> jmp(counted)
            prog.a |> bind(later)
            prog.a |> alu(Alu.cmp, mark, int(ARRAY_MAGIC))
            prog.a |> jcc(Cond.ne, failed)
            prog.a |> bind(counted)
            prog.a |> alu(Alu.add, Reg.eax, 1)
            prog.a |> jcc(Cond.e, failed)
            prog.a |> mov(mem(Reg.rcx, ARRAY_LOCK), Reg.eax)
        }
        prog.a |> bind(over)
    }

    //! a label the code jumps to when a runtime check fails: the panic
    //! `text` is raised there, or with `lock` 1 or 2 the runtime's own
    //! array lock or unlock is called for the panic it raises
    def check(text : string; at : LineInfo; lock : int = 0) : Label {
        let l = new_label(prog.a)
        checks |> push(Check(target = l, text = text, at = remember(at), lock = lock))
        return l
    }

    [arch(at = "../ARCHITECTURE.md#keep-alive-routine")]
    def count_round() {
        return if (!prog.keep_alive)
        let round = Check(target = new_label(prog.a), back = new_label(prog.a))
        prog.a |> unary(Unary.dec, sized(mem(CTX, int(CONTEXT_OFFSET_OF_KEEP_ALIVE)), 32))
        prog.a |> jcc(Cond.e, round.target)
        prog.a |> bind(round.back)
        checks |> push(round)
    }

    def begin_frame() {
        let now = length(prog.a.code)
        if (!empty(prog.unwind_ranges) && !empty(unwind_stack)) {
            prog.unwind_ranges[length(prog.unwind_ranges) - 1].end = now
        }
        unwind_stack |> push(length(prog.unwind_frames))
        prog.unwind_ranges |> push(
                                   UnwindRange(begin = now, frame = length(prog.unwind_frames),
                                               entry = true))
        prog.unwind_frames |> push(UnwindFrame(begin = now))
    }

    //! a push of the prologue, which the frame's record names
    def pushed(r : Reg) {
        prog.a |> push(r)
        var frame & = unsafe(prog.unwind_frames[unwind_stack[length(unwind_stack) - 1]])
        frame.push_at[frame.pushes] = length(prog.a.code) - frame.begin
        frame.push_reg[frame.pushes] = index_of(r)
        frame.pushes ++
    }

    def frame_taken() {
        var frame & = unsafe(prog.unwind_frames[unwind_stack[length(unwind_stack) - 1]])
        frame.alloc_at = length(prog.a.code) - frame.begin
        return if (!prog.win64)
        probes |> push(length(prog.a.code))
        for (b in fixed_array(0x0f, 0x1f, 0x44, 0x00, 0x00)) {
            prog.a |> db(b)
        }
    }

    //! Windows grows the stack a page at a time, as each page is first
    //! touched in order. A frame of `taken` bytes from `top` down that
    //! covers a page or more touches each of its pages before anything
    //! else runs
    def probe(taken : int; top : Reg) {
        return if (!prog.win64)
        let at = probes[length(probes) - 1]
        probes |> pop()
        return if (taken < 4000)
        let stub = length(prog.a.code)
        let again = new_label(prog.a)
        let back = new_label(prog.a)
        prog.a |> bind_to(back, at + 5)
        prog.a |> mov(Reg.rax, top)
        prog.a |> bind(again)
        prog.a |> alu(Alu.sub, Reg.rax, 4096)
        prog.a |> alu(Alu.cmp, Reg.rax, Reg.rsp)
        prog.a |> jcc(Cond.b, back)
        prog.a |> alu(Alu.cmp, dword_ptr(mem(Reg.rax)), 0)
        prog.a |> jmp(again)
        prog.a.code[at] = 0xe9u8
        prog.a |> patch32(at + 1, stub - (at + 5))
    }

    //! the frame's code ends here and its size is known; the code that
    //! follows runs in the frame around it
    def end_frame(taken : int) {
        let now = length(prog.a.code)
        prog.unwind_frames[unwind_stack[length(unwind_stack) - 1]].alloc = taken
        prog.unwind_ranges[length(prog.unwind_ranges) - 1].end = now
        unwind_stack |> pop()
        if (!empty(unwind_stack)) {
            prog.unwind_ranges |> push(
                                       UnwindRange(begin = now,
                                                   frame = unwind_stack[length(unwind_stack) - 1],
                entry = false))
        }
    }

    def open(fun : Function?) { // nolint:STYLE037 one arm per part of the prologue
        vec3_ldu = prog.vec3_ldu
        fuses = function_fuses(*prog, fun)
        strict_math = fun._module.moduleFlags.strictMath
        lay_arguments(arg_slots, fun.arguments)
        unchecked_deref = fun.flags.unsafeDeref
        for (ann in fun.annotations) {
            if (ann.annotation.name == "hint") {
                for (arg in ann.arguments) {
                    if (arg.name == "unsafe_range_check") {
                        unchecked_index ||= arg.basicType == Type.tBool && arg.bValue
                    } elif (arg.name == "vec3_ldu") {
                        vec3_ldu = arg.bValue
                    }
                }
            }
        }
        locals = (int(fun.totalStackSize) + 15) & ~15
        epilogue = new_label(prog.a)
        errors_seen = prog.program != null ? length(prog.program.errors) : 0
        top_block = intptr(fun.body)
        top_final = fun.body is ExprBlock && !empty((fun.body as ExprBlock).finalList)
        if (prog.dump) {
            let from = fun._module == null || empty(fun._module.name) ? "" : "{fun._module.name}::"
            let at = fun.at.fileInfo == null ? "" : "{fun.at.fileInfo.name}:{int(fun.at.line)}"
            *prog |> note(MapKind.func, "{from}{fun.name}", at)
        }
        //! the interpreter's entry saves the context's register; the others
        //! are saved only when a variable lives there or rbx holds the
        //! argument array
        native_shape = native_entry(*prog, fun, native_params)
        native_args = native_shape.native ? length(native_params) : -1
        compiling = fun
        take_frame_positions(fun)
        let kept = ((kept_bodies?[0ul] ?? 0) | (native_args < 0 ? 1 << index_of(ARGS) : 0)
            | debug_kept())
        var fixed : array<Reg>
        if (native_args < 0) {
            fixed |> push(CTX)
        }
        saves <- frame_saves(fixed, kept, [ARGS, SLOTS, BLOCK_ARGS, Reg.r15], 1, native_args < 0)
        pushed_bytes = 8 * length(saves)
        saved = (pushed_bytes + 15) & ~15
        prog.a.frame_disps |> clear()
        take_pool_homes(0ul)
        begin_frame()
        pushed(Reg.rbp)
        prog.a |> mov(Reg.rbp, Reg.rsp)
        push_saved()
        frame_at = prog.a |> alu_wide(Alu.sub, Reg.rsp, 0)
        frame_taken()
        keep_xmm()
        ymm_result = native_shape.native && native_shape.result == ResultWay.in_ymm
        by_value = (native_shape.native ? native_shape.result == ResultWay.in_memory
            : built_by_address(fun))
        rax_result = native_shape.native && native_shape.result == ResultWay.in_rax
        if (native_args < 0) {
            prog.a |> mov(CTX, ca(0))
        }
        if (prog.debug_frames) {
            prog.a |> mov(FRAME, mem(CTX, int(CONTEXT_OFFSET_OF_EVAL_TOP)))
        }
        if (prog.stack_size != 0u) {
            //! the floor is zero until a wrapper sets it, and no stack is
            //! below zero
            prog.a |> alu(Alu.cmp, Reg.rsp, mem(CTX, int(CONTEXT_OFFSET_OF_JIT_STACK_FLOOR)))
            prog.a |> jcc(Cond.b, check("stack overflow, jit_max_stack_size " +
                "{int(prog.stack_size)} exceeded in {fun.name}", fun.at))
        }
        if (by_value) {
            result_home = frame_bytes(16)
            prog.a |> mov(result_home, native_args >= 0 ? native_result() : ca(2))
        }
        if (native_args >= 0) {
            take_parameters(fun)
        } else {
            prog.a |> mov(ARGS, ca(1))
        }
    }

    //! under Windows, the end of the prologue saves each xmm register a
    //! variable of the function's own body lives in, and the frame's
    //! record names the saves
    def keep_xmm() {
        kept_xmm |> clear()
        kept_xmm_at |> clear()
        return if (!prog.win64)
        let mask = pool_bodies?[0ul] ?? 0
        var frame & = unsafe(prog.unwind_frames[unwind_stack[length(unwind_stack) - 1]])
        for (x in range(16)) {
            continue if ((mask & xmm_home_bit(x)) == 0)
            let at = frame_bytes(16)
            prog.a |> sse_store(Sse.movups, at, xmm(x))
            frame.xmm_reg[frame.xmm_saves] = x
            frame.xmm_at[frame.xmm_saves] = length(prog.a.code) - frame.begin
            frame.xmm_saves ++
            kept_xmm |> push(xmm(x))
            kept_xmm_at |> push(at)
        }
    }

    //! the registers a frame pushes after rbp: `fixed`, then each of
    //! `maybe` that has its bit in `kept`, `times` over, and with
    //! `from_host` under Windows rsi and rdi, which C++ expects kept
    //! and compiled code passes parameters in
    def frame_saves(fixed : array<Reg>; kept : int; maybe : array<Reg>; times : int;
                    from_host : bool) : array<Reg> {
        var res := fixed
        res |> reserve(length(fixed) + times * length(maybe) + 2)
        for (r in maybe) {
            if ((kept & (1 << index_of(r))) != 0) {
                for (_ in range(times)) {
                    res |> push(r)
                }
            }
        }
        if (prog.win64 && from_host) {
            res |> push_from(fixed_array(Reg.rsi, Reg.rdi))
        }
        return <- res
    }

    //! the parameters of a native entry go from where they arrive to
    //! where the body reads them: the register the plan gave, or an
    //! argument array of the function's own, in its frame. A wide vector
    //! that came by its address is copied into the array first, while
    //! the address is still in its register
    def take_parameters(fun : Function?) {
        let home = frame_bytes(16 * max(native_shape.slots, 1))
        own_args = home
        //! the outgoing arguments of the caller, from this frame
        let passed = mem(Reg.rbp, 16 + out_base(*prog))
        var lives : array<Reg>
        lives |> reserve(length(fun.arguments))
        for (arg, p in fun.arguments, native_params) {
            let r = p.way == ParamWay.nowhere ? Reg.none : give_home(arg)
            lives |> push(r)
            let slot = shifted(home, 16 * p.slot)
            let stacked = shifted(passed, 16 * p.stack)
            if (p.way == ParamWay.nowhere) {
                continue
            } elif (p.copied != 0) {
                let from = (p.reg != Reg.none ? Loc(kind = LocKind.ind, reg = p.reg)
                    : Loc(kind = LocKind.ind, mem = stacked))
                copy_bytes(Loc(kind = LocKind.mem, mem = slot), from, p.copied)
            } elif (r == Reg.none) {
                param_to_slot(*prog, p, slot, stacked)
            } elif (p.way == ParamWay.vector && p.reg == Reg.none) {
                prog.a |> sse(Sse.movups, r, stacked)
            } elif (p.way == ParamWay.vector) {
                prog.a |> sse(Sse.movaps, r, p.reg)
            } elif (p.reg == Reg.none) {
                if (is_xmm(r)) {
                    prog.a |> sse(sized_sse(Sse.movss, p.bits), r, stacked)
                }
            } elif (is_xmm(r)) {
                //! a float arrives as its bits in a general register
                prog.a |> movd(r, gp(p.bits, index_of(p.reg)))
            }
        }
        //! the rest go from the register each arrives in to the one it lives
        //! in; one of a ring waits in ADDR
        var from <- [for (p in native_params); p.reg]
        var dests <- [for (r, p in lives, native_params);
            (r == Reg.none || is_vec(r) || p.way != ParamWay.general || p.reg == Reg.none
                || p.copied != 0 || index_of(r) == index_of(p.reg)) ? -1 : index_of(r)]
        var reads <- [for (p in native_params);
            p.way == ParamWay.general && p.reg != Reg.none ? 1 << index_of(p.reg) : 0]
        in_order(dests, reads, $(i : int) {
            prog.a |> mov(lives[i], gp(bits_of(lives[i]), index_of(from[i])))
        }, $(i : int) : int {
            prog.a |> mov(ADDR, from[i])
            from[i] = ADDR
            return 1 << index_of(ADDR)
        })
        //! one that came in the caller's outgoing arguments and lives in a
        //! general register is read last: that register may have held another
        for (r, p in lives, native_params) {
            if (p.way == ParamWay.general && p.reg == Reg.none && p.copied == 0 && r != Reg.none
                    && !is_vec(r)) {
                prog.a |> mov(gp(bits_of(r), index_of(r)), sized(shifted(passed, 16 * p.stack),
                                                                 bits_of(r)))
            }
        }
    }

    //! runs `put` for each move whose place in `dests` is a register,
    //! not -1, in an order that writes no register a move still to run
    //! reads: `reads` has a bit for each general register the source of
    //! a move is read through. When every move left waits for another,
    //! `park` takes the first of them out of the ring - it moves that
    //! source elsewhere and answers the registers it is now read through
    def in_order(var dests, reads : array<int>; put : block<(i : int) : void>;
                 park : block<(i : int) : int>) {
        var left = 0
        for (d in dests) {
            left += d >= 0 ? 1 : 0
        }
        while (left > 0) {
            var moved = false
            for (i in range(length(dests))) {
                continue if (dests[i] < 0)
                var waits = false
                for (j in range(length(dests))) {
                    waits ||= j != i && dests[j] >= 0 && (reads[j] & (1 << dests[i])) != 0
                }
                continue if (waits)
                invoke(put, i)
                dests[i] = -1
                moved = true
                left --
            }
            continue if (moved)
            for (i in range(length(dests))) {
                continue if (dests[i] < 0)
                reads[i] = invoke(park, i)
                break
            }
        }
    }

    //! the registers a function or a block body keeps for its caller,
    //! after rbp
    def push_saved() {
        for (r in saves) {
            pushed(r)
        }
    }

    //! the same registers back, rbp after them, and the return
    def pop_saved() {
        for (i in range(length(saves))) {
            prog.a |> pop(saves[length(saves) - 1 - i])
        }
        prog.a |> pop(Reg.rbp)
        prog.a |> ret()
    }

    //! a record of the data area at `target`: the `LineInfo` kept at
    //! `at` in `places`
    def keep_place(target : Label; at : int) {
        var r = DataRecord(target = target, map_name = "place")
        r.bytes <- [for (b in range(typeinfo sizeof(type<LineInfo>))); places[at + b]]
        let file = *unsafe(addr<FileInfo ??>(places[at]))
        r.place_file = file != null ? string(file.name) : ""
        prog.records |> emplace(r)
    }

    //! the entry of a block body: its own saved registers and slots, the
    //! frame and the arguments of the function that made the block taken
    //! from the two words after the block, its own arguments in r14
    def open_block() {
        epilogue = new_label(prog.a)
        *prog |> note(MapKind.body, "")
        begin_frame()
        pushed(Reg.rbp)
        push_saved()
        prog.a |> mov(SLOTS, Reg.rsp)
        frame_at = prog.a |> alu_wide(Alu.sub, Reg.rsp, 0)
        frame_taken()
        prog.a |> mov(CTX, ca(0))
        if (prog.debug_frames) {
            //! the interpreter's invoke points the context's frame at the
            //! frame of the function that made the block
            prog.a |> mov(FRAME, mem(CTX, int(CONTEXT_OFFSET_OF_EVAL_TOP)))
        }
        prog.a |> mov(BLOCK_ARGS, ca(1))
        prog.a |> mov(Reg.rbp, mem(ca(3)))
        prog.a |> mov(ARGS, mem(ca(3), 8))
    }

    //! the end of a block body: the function's frame gets back the
    //! address of the arguments of whichever run of this block was under
    //! way before this one
    def close_block(args_home : Mem; before : int) {
        prog.a |> bind(epilogue)
        if (before >= 0) {
            prog.a |> mov(Reg.rax, slot_mem(before))
            prog.a |> mov(args_home, Reg.rax)
        }
        let back_at = prog.a |> alu_wide(Alu.add, Reg.rsp, 0)
        pop_saved()
        let taken = 16 * length(slots) + 16 * max_args + out_base(*prog)
        prog.a |> patch32(frame_at, taken)
        prog.a |> patch32(back_at, taken)
        probe(taken, SLOTS)
        lay_checks()
        end_frame(taken)
        *prog |> note(MapKind.resume, "")
    }

    //! a block body compiles in the middle of its function: the
    //! function's registers, slots and loops are set aside while it does,
    //! and come back after
    def enter_block(body : uint64) {
        var act = Activation(max_args = max_args, frame_at = frame_at, epilogue = epilogue,
                             statement = statement, handled = handled, this_block = this_block,
            checks_from = checks_from)
        act.owner = owner
        //! a block body keeps the registers of its fixed roles, and r15 when
        //! a variable of its own lives there: twice, so that the stack stays
        //! a multiple of 16
        act.saves <- saves
        let kept = (kept_bodies?[body] ?? 0) | debug_kept()
        saves <- frame_saves([ARGS, CTX, SLOTS, BLOCK_ARGS], kept, [Reg.r15], 2, true)
        act.call_free_live = call_free_live
        call_free_live = 0
        act.slots <- slots
        act.loop_stack <- loop_stack
        act.final_stack <- final_stack
        act.label_scopes <- label_scopes
        act.block_result = block_result
        block_result = -1
        act.spliced <- spliced
        act.spliced_finals <- spliced_finals
        act.result_parked = result_parked
        result_parked = Mem()
        outer |> emplace(act)
        for (o in owner) {
            o = 0ul
        }
        take_pool_homes(body)
        max_args = 0
        this_block = body
        checks_from = length(checks)
    }

    def leave_block() {
        let last = length(outer) - 1
        owner = outer[last].owner
        saves <- outer[last].saves
        call_free_live = outer[last].call_free_live
        slots <- outer[last].slots
        loop_stack <- outer[last].loop_stack
        final_stack <- outer[last].final_stack
        label_scopes <- outer[last].label_scopes
        block_result = outer[last].block_result
        spliced <- outer[last].spliced
        spliced_finals <- outer[last].spliced_finals
        result_parked = outer[last].result_parked
        max_args = outer[last].max_args
        frame_at = outer[last].frame_at
        epilogue = outer[last].epilogue
        statement = outer[last].statement
        handled = outer[last].handled
        this_block = outer[last].this_block
        checks_from = outer[last].checks_from
        outer |> pop()
    }

    [arch(at = "../ARCHITECTURE.md#keep-alive-routine")]
    def lay_round(c : Check) {
        *prog |> note(MapKind.stub, "keep alive")
        prog.a |> bind(c.target)
        prog.a |> call(keep_alive_routine(*prog))
        if (prog.features.avx) {
            scratch_ymm_done()
        }
        prog.a |> jmp(c.back)
    }

    //! the code the checks of the frame being closed jump to: a failed
    //! one raises the interpreter's panic, a keep-alive count goes back.
    //! It sits right after its own frame's code - a block body's after
    //! the block body - because it runs in that frame, and Windows walks
    //! the stack by which stretch of code the call came from
    def lay_checks() {
        for (i in range(checks_from, length(checks))) {
            let c & = unsafe(checks[i])
            if (c.back.id >= 0) {
                lay_round(c)
                continue
            }
            let at = late_label(*prog)
            let named = c.lock == 0 ? c.text : (c.lock == 1 ? "array lock" : "array unlock")
            *prog |> note(MapKind.stub, named)
            prog.a |> bind(c.target)
            //! a panic does not come back, so no register has to outlive it: this
            //! is not a call the plan counts
            if (c.lock != 0) {
                prog.a |> mov(ca(1), Reg.rcx)
                arg_reg(0, CTX)
                arg_label(2, at)
                let lock = *prog |> runtime_slot(runtime_extern("jit_array_lock"))
                let unlock = *prog |> runtime_slot(runtime_extern("jit_array_unlock"))
                prog.a |> mov(Reg.rax, c.lock == 1 ? lock : unlock)
            } else {
                arg_label(0, text_of(*prog, c.text))
                arg_reg(1, CTX)
                arg_label(2, at)
                prog.a |> mov(Reg.rax, *prog |> runtime_slot(runtime_extern("jit_exception")))
            }
            clean_wide()
            prog.a |> call(Reg.rax)
            prog.a |> int3()
            keep_place(at, c.at)
        }
        checks |> resize(checks_from)
    }

    //! a value of the function's result type goes to where a caller
    //! reads it: rax, or xmm0
    def result_from(l : Loc) {
        if (l.fp) {
            load(Reg.xmm0, l)
        } elif (result_in_rax()) {
            let r = read_reg(unmoved(l), 0)
            if (index_of(r) != 0) {
                let width = bits_of(r) == 64 ? 64 : 32
                prog.a |> mov(gp(width, 0), gp(width, index_of(r)))
            }
        } else {
            prog.a |> movd(Reg.xmm0, read_reg(l, 0))
        }
    }

    //! the function's way out: the xmm registers it saved, its frame
    //! given back, the registers it pushed, and the return
    def lay_epilogue() {
        if (!ymm_result) {
            clean_wide()
        }
        for (r, at in kept_xmm, kept_xmm_at) {
            prog.a |> sse(Sse.movups, r, at)
        }
        backs |> push(prog.a |> alu_wide(Alu.add, Reg.rsp, 0))
        pop_saved()
    }

    def close() {
        //! a return that ends the function is already at the epilogue
        if (last_leave >= 0 && last_leave + 5 == length(prog.a.code)) {
            prog.a |> drop_jump(epilogue)
        }
        prog.a |> bind(epilogue)
        lay_epilogue()
        //! each plain value a `?:` returns leaves from here on its own: the
        //! branch that picked it is the only jump on its way out
        for (stub in return_stubs) {
            prog.a |> bind(stub.target)
            result_from(stub.value)
            lay_epilogue()
        }
        //! an odd count of pushes leaves 8 bytes between them and the frame
        let taken = (saved - pushed_bytes + locals + extra + 16 * length(slots) + 16 * max_args
            + out_base(*prog))
        prog.a |> patch32(frame_at, taken)
        for (back_at in backs) {
            prog.a |> patch32(back_at, taken)
        }
        if (!empty(kept_xmm)) {
            //! each save as the record wants it: how far above rsp, which the
            //! frame's size now tells
            var frame & = unsafe(prog.unwind_frames[unwind_stack[length(unwind_stack) - 1]])
            for (at, k in kept_xmm_at, count()) {
                frame.xmm_off[k] = at.disp - 16 * length(slots) + pushed_bytes + taken
            }
        }
        //! what `frame_bytes` handed out sits under the slots
        for (at in prog.a.frame_disps) {
            prog.a |> shift32(at, -16 * length(slots))
        }
        prog.a.frame_disps |> clear()
        probe(taken, Reg.rbp)
        lay_checks()
        for (p in placed) {
            keep_place(p.target, p.at)
        }
        end_frame(taken)
    }
}
