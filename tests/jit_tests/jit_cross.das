options gen2
//! no_aot: every test here drives the JIT or a JIT-built artifact
options no_aot

require daslib/ast
require daslib/fio
require strings
require dastest/testing_boost
require daslib/strings_boost
require daslib/clargs
require math
require _jit_children

// A return, break or continue that leaves through a `finally`
// dispatches back to its continuation through a switch on an index;
// the wasm64 cross compile of that shape emits its object (the
// indirectbr form left IR the wasm backend crashed on), and a native
// run reaches every continuation.


let WASM_FINALLY_FIXTURE = "{get_das_root()}/tests/jit_tests/_wasm_finally_fixture.das"


[test(description = "a native run takes every exit through a finally once, and the wasm64 cross compile of that shape emits its object", timeout = 1200)]
def test_wasm_finally_return(tt : T?) {
    if (!llvm_jit_enabled()) {
        tt |> success(true)
        return
    }
    let bin = get_host_binary()
    tt |> run("a native run takes every exit through its finally once") @(t : T?) {
        var lines : array<string>
        let rc = spawn_child("\"{bin}\" -jit \"{WASM_FINALLY_FIXTURE}\"", lines)
        let output = join(lines, "\n")
        t |> equal(rc, 0, output)
        // pick: 2 finally runs; loop_exits(10): i = 0..4 enter the block, 4
        // breaks out -> 5 runs
        t |> success(find(output, "values 7 9 3 5 finally 7") >= 0, output)
    }
    tt |> run("the wasm64 cross compile emits its object") @(t : T?) {
        let obj = path_join(test_temp_dir(), "wasm_finally.o")
        var lines : array<string>
        let rc = spawn_child("\"{bin}\" -exe -output \"{obj}\" \"{WASM_FINALLY_FIXTURE}\" " +
            "-- --jit-target=wasm64-unknown-emscripten --jit-emit-object", lines)
        let output = join(lines, "\n")
        t |> equal(rc, 0, output)
        let st = stat(obj)
        t |> success(st.is_reg && st.size > 0ul, "{obj} written:\n{output}")
    }
}

// The signed idot family on the wasm64 cross target lowers to the
// ISA's exact int8 dot halves - the i16x8 extmul products summed by
// i32x4.extadd_pairwise_i16x8_s and folded even/odd - and never to
// the generic widen-multiply chain that runs a fifth as fast there;
// the relaxed 7-bit dot is refused by design (it wraps at -128, and
// the feature string carries no +relaxed-simd - WebKit runs none of
// it), so the dump carries no relaxed intrinsic either. A host
// compile of the same fixture emits no wasm intrinsic. Compile-only
// keeps both compiles on this host and never touches the artifact
// cache, so --jit-dump prints every time.


let WASM_IDOT_FIXTURE = "{get_das_root()}/tests/jit_tests/_wasm_idot_fixture.das"
let PAIRWISE_ADD = "llvm.wasm.extadd.pairwise.signed"
let RELAXED_DOT = "llvm.wasm.relaxed.dot"
let QUAD_LANE_FOLD = "<4 x i32> <i32 0, i32 2, i32 4, i32 6>"

[test(description = "the wasm64 cross compile lowers idot4 to the pairwise int8 dot with simd128 and no relaxed-simd, the scalar idot to the same dot with no quad-lane fold, and a host compile emits no wasm intrinsic", timeout = 1200)]
def test_wasm_idot_lowering(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> success(true)
        return
    }
    let bin = get_host_binary()
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "wasm_idot_{ref_time_ticks()}")
    t |> run("the wasm64 cross compile lowers idot4 to the exact pairwise int8 dot") @(t : T?) {
        var out : array<string>
        spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{WASM_IDOT_FIXTURE}\" -- " +
            "--jit-target=wasm64-unknown-emscripten "
            + "--jit-compile-only --jit-dump=\"{dump}.wasm\"", out)
        let ln <- split(fread("{dump}.wasm"), "\n")
        let pairs = count_with(ln, PAIRWISE_ADD)
        t |> success(pairs >= 3, "the declaration and the two half calls of {PAIRWISE_ADD} are in the dump ({pairs} lines, {length(ln)} lines total)")
        t |> success(count_with(ln, RELAXED_DOT) == 0, "the relaxed 7-bit dot is never emitted")
        t |> success(count_with(ln, "idot_prod") == 0, "no generic widen-multiply chain remains")
        // the unsigned-by-signed form takes the same path, widening its first
        // operand with ZExt: drop that arm and these two halves become the
        // 16-lane chain the line above bans
        let zexts = count_with(ln, "zext <8 x i8>")
        t |> success(zexts >= 2,
                     "both halves of the unsigned operand widen with ZExt ({zexts} lines)")
        let folds = count_with(ln, QUAD_LANE_FOLD)
        t |> success(folds == 2,
            "each idot4 call folds its pair sums into quad lanes ({folds} fold shuffles)")
        t |> success(count_with(ln, " = add <4 x i32> %idot_pairs_lo") == 1,
            "the scalar idot adds its two pair-sum vectors unfolded")
    }
    t |> run("a host compile emits no wasm intrinsic") @(t : T?) {
        var out : array<string>
        spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{WASM_IDOT_FIXTURE}\" -- --jit-compile-only "
            + "--jit-dump=\"{dump}.host\"", out)
        let ln <- split(fread("{dump}.host"), "\n")
        t |> success(length(ln) > 20, "the host dump printed ({length(ln)} lines)")
        t |> success(count_with(ln, "llvm.wasm.") == 0, "no wasm intrinsic on the host")
    }
    t |> run("the wasm object's target features carry simd128 and no relaxed-simd") @(t : T?) {
        let dir_r = create_temp_directory_result("wasm_idot_features")
        if (!(dir_r is value)) {
            t |> failure("temp dir failed")
            return
        }
        let dir = unsafe(dir_r.value)
        let obj = "{dir}/idot.o"
        var ln : array<string>
        spawn_child("\"{bin}\" -no-module-cache -exe -output \"{obj}\" " +
            "\"{WASM_IDOT_FIXTURE}\" -- " +
            "--jit-target=wasm64-unknown-emscripten --jit-emit-object", ln)
        let features = object_target_features(obj)
        t |> success(find(features, "simd128") >= 0,
                     "the object's target_features section names simd128: {features}")
        t |> success(find(features, "relaxed-simd") < 0,
                     "no relaxed opcode can be in a module WebKit must run: {features}")
        rmdir_rec_result(dir)
    }
    remove("{dump}.wasm", terr)
    remove("{dump}.host", terr)
}

// the object's `target_features` custom section as one text line -
// each feature name is ASCII inside a binary file, so the bytes are
// read into an array and every non-printable byte becomes a space
// before the search
def private object_target_features(path : string) : string {
    var bytes : array<uint8>
    fopen(path, "rb") $(f) {
        if (f == null) {
            return
        }
        bytes |> resize(int64(stat(path).size))
        fread(f, bytes)
    }
    let text = build_string() $(w) {
        for (b in bytes) {
            let c = int(b)
            w |> write(c >= 0x20 && c < 0x7f ? to_char(c) : " ")
        }
    }
    let at = find(text, "target_features")
    return at < 0 ? "" : slice(text, at, min(at + 256, length(text)))
}

let WASM_INLINED_MATH_CALLS = fixed_array("@llvm.sin.v4f32", "@llvm.cos.v4f32",
    "@llvm.exp.v4f32", "@llvm.exp2.v4f32", "@llvm.tanh.v4f32")

[test(description = "a wasm64 compile rounds through trunc, widens halves with no half type, both vectorized, takes float4 sin, cos, exp, exp2 and tanh as inline polynomials, and carries the user's hints, while a host compile marks no loop as one that must end", timeout = 1200)]
def test_wasm_lowerings(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> success(true)
        return
    }
    let bin = get_host_binary()
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "wasm_lowering_{ref_time_ticks()}")
    t |> run("the wasm64 cross compile") @(t : T?) {
        var out : array<string>
        spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{WASM_LOWERING_FIXTURE}\" -- " +
            "--jit-target=wasm64-unknown-emscripten "
            + "--jit-compile-only --jit-dump=\"{dump}.wasm\"", out)
        let ln <- split(fread("{dump}.wasm"), "\n")
        t |> success(count_with(ln, "@llvm.round.") == 0,
            "no llvm.round, which wasm turns into a roundf call ({length(ln)} lines)")
        let truncs = count_with(ln, "@llvm.trunc.v4f32")
        t |> success(truncs >= 2,
            "the rounding loop vectorizes over the truncation ({truncs} lines)")
        t |> success(count_with(ln, "x half>") == 0 && count_with(ln, "fpext") == 0,
            "no half type reaches the IR")
        let scales = count_with(ln, "fmul ", "splat (float {TWO_POW_112})")
        t |> success(scales >= 1,
            "the widening loop vectorizes over the 2^112 scale ({scales} lines)")
        for (call in WASM_INLINED_MATH_CALLS) {
            t |> success(count_with(ln, call) == 0,
                "no {call}, which wasm turns into four scalar calls")
        }
        t |> success(count_with(ln, " noinline ") >= 1, "a function hint reaches its attributes")
        t |> success(count_with(ln, "llvm.loop.vectorize.enable", "i1 false") >= 1,
            "a loop hint reaches the loop's metadata")
    }
    t |> run("a host compile keeps llvm.round and no 2^112 scale") @(t : T?) {
        var out : array<string>
        spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{WASM_LOWERING_FIXTURE}\" --"
            + " --jit-compile-only "
            + "--jit-dump=\"{dump}.host\"", out)
        let ln <- split(fread("{dump}.host"), "\n")
        t |> success(count_with(ln, "@llvm.round.") >= 1, "the host rounds through llvm.round")
        t |> success(count_with(ln, "@llvm.sin.v4f32") == 0, "the host takes sin inline too")
        t |> success(count_with(ln, "@llvm.exp.v4f32") == 0, "the host takes exp inline too")
        t |> success(count_with(ln, "llvm.loop.mustprogress") == 0, "no loop is promised to end")
    }
    remove("{dump}.wasm", terr)
    remove("{dump}.host", terr)
}

// x64_avx verbs on an x86_64 cross target lower to the instruction
// each row names (ARCHITECTURE_TARGET_FEATURES.md#isa-verb-rows)
// given the gate: x86-amx all, x86-avx2 avx2 only; aarch64 none.
// The fixture holds the 16-byte idot too (#idot-lowerings): the
// instruction where the class has it at 128 bits, else the generic
// products.

let X64_VERBS_FIXTURE = "{get_das_root()}/tests/jit_tests/_x64_verbs_fixture.das"

let X64_AVX2_ROWS = fixed_array("llvm.x86.avx2.pmadd.ub.sw", "llvm.x86.avx2.psign.b")
let X64_WIDE_ROWS = fixed_array("llvm.x86.avx512.vpdpbusd.256",
    "llvm.x86.avx512.pmultishift.qb.512", "llvm.x86.avx512.vpermi2var.qi.512", "to bfloat")
let X64_IDOT_ROW = "call <4 x i32> @llvm.x86.avx512.vpdpbusd.128"

//! the IR lines of a compile of the x64 verb fixture with `jit_args`
//! after the separator
def private x64_verbs_dump(bin, dump, jit_args : string) : array<string> {
    var out : array<string>
    spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{X64_VERBS_FIXTURE}\" -- {jit_args} "
        + "--jit-compile-only --jit-dump=\"{dump}\"", out)
    return <- split(fread(dump), "\n")
}

[test(description = "on an x86_64 cross target the x86-amx class lowers maddubs to pmaddubsw, sign_apply to psignb, a wide unsigned idot4 to vpdpbusd, multishift and permute2 to the VBMI pair and to_bf16 to a bfloat narrowing; the x86-vnni256 class lowers the 16-byte idot of either signedness to vpdpbusd; the x86-avx2 class keeps only the avx2 rows and the generic idot; the x86-vnni512 class lowers the VBMI rows and no bfloat narrowing; an aarch64 compile emits no x86 intrinsic", timeout = 1200)]
def test_x64_verb_lowering(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the IR dump comes from the LLVM JIT, which this run does not drive")
        return
    }
    let bin = get_host_binary()
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "x64_verbs_{ref_time_ticks()}")
    let triple = "--jit-target=x86_64-unknown-linux-gnu"
    t |> run("the x86-amx class lowers every row") @(t : T?) {
        let ln <- x64_verbs_dump(bin, "{dump}.amx", "{triple} --jit-target-arch=x86-amx")
        for (row in X64_AVX2_ROWS) {
            t |> success(count_with(ln, row) >= 1, "{row} is in the dump ({length(ln)} lines)")
        }
        for (row in X64_WIDE_ROWS) {
            t |> success(count_with(ln, row) >= 1, "{row} is in the dump ({length(ln)} lines)")
        }
    }
    t |> run("the x86-vnni256 class lowers both 16-byte idots to vpdpbusd") @(t : T?) {
        let ln <- x64_verbs_dump(bin, "{dump}.v256", "{triple} --jit-target-arch=x86-vnni256")
        t |> equal(count_with(ln, X64_IDOT_ROW), 3,
            "one for the unsigned first operand, two for the signed one ({length(ln)} lines)")
        t |> equal(count_with(ln, "idot_prod"), 0, "no generic products remain")
    }
    t |> run("the x86-avx2 class lowers the avx2 rows and none above them") @(t : T?) {
        let ln <- x64_verbs_dump(bin, "{dump}.avx2", "{triple} --jit-target-arch=x86-avx2")
        for (row in X64_AVX2_ROWS) {
            t |> success(count_with(ln, row) >= 1, "{row} is in the dump ({length(ln)} lines)")
        }
        for (row in X64_WIDE_ROWS) {
            t |> equal(count_with(ln, row), 0, "{row} needs a gate the class lacks")
        }
        t |> equal(count_with(ln, X64_IDOT_ROW), 0, "no vpdpbusd without the vnni gate")
        t |> success(count_with(ln, "idot_prod") >= 2, "both idots keep the generic products")
    }
    t |> run("the x86-vnni512 class, with no bf16 unit, keeps to_bf16 a loop") @(t : T?) {
        let ln <- x64_verbs_dump(bin, "{dump}.v512", "{triple} --jit-target-arch=x86-vnni512")
        t |> success(count_with(ln, "llvm.x86.avx512.pmultishift.qb.512") >= 1,
            "the VBMI rows lower ({length(ln)} lines)")
        t |> equal(count_with(ln, "to bfloat"), 0, "no bfloat narrowing without avx512bf16")
    }
    t |> run("an aarch64 compile emits no x86 intrinsic") @(t : T?) {
        let ln <- x64_verbs_dump(bin, "{dump}.arm",
            "--jit-target=aarch64-unknown-linux-gnu --jit-target-arch=arm-neon")
        t |> success(length(ln) > 20, "the aarch64 dump printed ({length(ln)} lines)")
        t |> equal(count_with(ln, "llvm.x86."), 0, "no x86 intrinsic on aarch64")
    }
    remove("{dump}.amx", terr)
    remove("{dump}.avx2", terr)
    remove("{dump}.v512", terr)
    remove("{dump}.v256", terr)
    remove("{dump}.arm", terr)
}

// avg, idot2 and shuffle pick the x86 instruction by width and class
// tier (ARCHITECTURE_TARGET_FEATURES.md#idot-lowerings): 16 bytes
// SSE, 32 AVX2, 64 AVX-512 BW; generic if the class lacks it.

let X64_WIDTHS_FIXTURE = "{get_das_root()}/tests/jit_tests/_x64_widths_fixture.das"

let X64_XMM_ROWS = fixed_array("llvm.x86.sse2.pavg.b", "llvm.x86.sse2.pmadd.wd")
let X64_YMM_ROWS = fixed_array("llvm.x86.avx2.pavg.b", "llvm.x86.avx2.pmadd.wd",
    "llvm.x86.avx2.pshuf.b", "llvm.x86.ssse3.pshuf.b.128")
let X64_ZMM_ROWS = fixed_array("llvm.x86.avx512.pavg.b.512", "llvm.x86.avx512.pmaddw.d.512",
    "llvm.x86.avx512.pshuf.b.512")

//! the IR lines of a compile of the widths fixture with `jit_args`
//! after the separator
def private x64_widths_dump(bin, dump, jit_args : string) : array<string> {
    var out : array<string>
    spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{X64_WIDTHS_FIXTURE}\" -- {jit_args} "
        + "--jit-compile-only --jit-dump=\"{dump}\"", out)
    return <- split(fread(dump), "\n")
}

//! every row of `rows` is in `ln` when `present`, none of them
//! otherwise
def private check_rows(t : T?; ln : array<string>; rows; present : bool) {
    for (row in rows) {
        if (present) {
            t |> success(count_with(ln, row) >= 1, "{row} is in the dump ({length(ln)} lines)")
        } else {
            t |> equal(count_with(ln, row), 0, "{row} needs a tier the class lacks")
        }
    }
}

[test(description = "on an x86_64 cross target avg, idot2 and shuffle of 16, 32 and 64 bytes lower to the SSE, AVX2 and AVX-512 instruction on the x86-amx class; the x86-avx2 class has none of the 512-bit ones, the x86-base class only the SSE avg and pmaddwd and no pshufb; a wasm compile lowers the 4-lane idot2 to its dot and names no x86 intrinsic", timeout = 1200)]
def test_x64_width_lowering(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the IR dump comes from the LLVM JIT, which this run does not drive")
        return
    }
    let bin = get_host_binary()
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "x64_widths_{ref_time_ticks()}")
    let triple = "--jit-target=x86_64-unknown-linux-gnu"
    t |> run("the x86-amx class has every width's instruction") @(t : T?) {
        let ln <- x64_widths_dump(bin, "{dump}.amx", "{triple} --jit-target-arch=x86-amx")
        check_rows(t, ln, X64_XMM_ROWS, true)
        check_rows(t, ln, X64_YMM_ROWS, true)
        check_rows(t, ln, X64_ZMM_ROWS, true)
    }
    t |> run("the x86-avx2 class stops at 32 bytes") @(t : T?) {
        let ln <- x64_widths_dump(bin, "{dump}.avx2", "{triple} --jit-target-arch=x86-avx2")
        check_rows(t, ln, X64_XMM_ROWS, true)
        check_rows(t, ln, X64_YMM_ROWS, true)
        check_rows(t, ln, X64_ZMM_ROWS, false)
    }
    t |> run("the x86-base class keeps the SSE forms and shuffles a lane at a time") @(t : T?) {
        let ln <- x64_widths_dump(bin, "{dump}.base", "{triple} --jit-target-arch=x86-base")
        check_rows(t, ln, X64_XMM_ROWS, true)
        check_rows(t, ln, X64_YMM_ROWS, false)
        check_rows(t, ln, X64_ZMM_ROWS, false)
    }
    t |> run("a wasm compile lowers the 4-lane idot2 to its dot") @(t : T?) {
        let ln <- x64_widths_dump(bin, "{dump}.wasm", "--jit-target=wasm64-unknown-emscripten")
        t |> success(count_with(ln, "llvm.wasm.dot") >= 1,
            "llvm.wasm.dot is in the dump ({length(ln)} lines)")
        t |> equal(count_with(ln, "llvm.x86."), 0, "no x86 intrinsic on wasm")
    }
    remove("{dump}.amx", terr)
    remove("{dump}.avx2", terr)
    remove("{dump}.base", terr)
    remove("{dump}.wasm", terr)
}

// Name-keyed rows beside x64_avx: x64_amx tile verbs on x86-amx (on
// Linux the permission request is a syscall), NEON zip / unzip and
// ushl; jit_converts_halves folds true on aarch64 and x86 with F16C.

let ISA_ROWS_FIXTURE = "{get_das_root()}/tests/jit_tests/_isa_rows_fixture.das"
let ISA_TILE_NUMBER_FIXTURE = "{get_das_root()}/tests/jit_tests/_isa_tile_number_fixture.das"

let AMX_ROWS = fixed_array("llvm.x86.ldtilecfg", "llvm.x86.tilezero", "llvm.x86.tileloadd64",
    "llvm.x86.tilestored64", "llvm.x86.tdpbf16ps", "@syscall")
let NEON_SHUFFLE_ROWS = fixed_array("%zip_low", "%zip_high", "%unzip_even", "%unzip_odd")
let NEON_USHL = "llvm.aarch64.neon.ushl"
//! what `halves_marker` of the fixture returns when
//! jit_converts_halves answers true, and false
let HALVES_TRUE = "7340033"
let HALVES_FALSE = "9437189"

//! the IR lines of a compile of the ISA rows fixture with `jit_args`
//! after the separator
def private isa_rows_dump(bin, dump, jit_args : string) : array<string> {
    var out : array<string>
    spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{ISA_ROWS_FIXTURE}\" -- {jit_args} "
        + "--jit-compile-only --jit-dump=\"{dump}\"", out)
    return <- split(fread(dump), "\n")
}

[test(description = "the x86-amx class on a Linux triple lowers the six x64_amx verbs to ldtilecfg, tilezero, tileloadd64, tilestored64, tdpbf16ps and the permission syscall, on a Windows triple the tile verbs with no syscall, and a tile numbered by a variable fails the compile naming the rule; an aarch64 class lowers zip_low, zip_high, unzip_even and unzip_odd to their named shuffles and ushl to the NEON intrinsic; jit_converts_halves is constant true on aarch64 and on x86 with F16C, false on x86 without it", timeout = 1200)]
def test_isa_row_lowering(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> skip("the IR dump comes from the LLVM JIT, which this run does not drive")
        return
    }
    let bin = get_host_binary()
    var terr : string
    mkdir_rec(OUTPUT_DIR)
    let dump = path_join(OUTPUT_DIR, "isa_rows_{ref_time_ticks()}")
    let linux_x64 = "--jit-target=x86_64-unknown-linux-gnu"
    t |> run(
        "the x86-amx class lowers every tile verb; F16C makes the halves answer true") @(t : T?) {
        let ln <- isa_rows_dump(bin, "{dump}.amx", "{linux_x64} --jit-target-arch=x86-amx")
        for (row in AMX_ROWS) {
            t |> success(count_with(ln, row) >= 1, "{row} is in the dump ({length(ln)} lines)")
        }
        t |> equal(count_with(ln, NEON_USHL), 0, "ushl keeps its loop off aarch64")
        t |> success(count_with(ln, HALVES_TRUE) >= 1 && count_with(ln, HALVES_FALSE) == 0,
            "jit_converts_halves is constant true")
    }
    t |> run(
        "off a Linux triple the tile verbs lower and the permission request does not") @(t : T?) {
        let ln <- isa_rows_dump(bin, "{dump}.win",
            "--jit-target=x86_64-pc-windows-msvc --jit-target-arch=x86-amx")
        t |> success(count_with(ln, "llvm.x86.tilezero") >= 1,
            "tile_zero lowers ({length(ln)} lines)")
        t |> equal(count_with(ln, "@syscall"), 0, "no permission call off Linux")
    }
    t |> run("a tile named by anything but a literal fails the compile") @(t : T?) {
        var out : array<string>
        spawn_in_temp("\"{bin}\" {NO_DLL_CACHE_JIT} \"{ISA_TILE_NUMBER_FIXTURE}\" -- {linux_x64} "
            + "--jit-target-arch=x86-amx --jit-compile-only --jit-dump=\"{dump}.tile\"", out)
        t |> success(count_with(out, "a tile is named by a literal 0 .. 7") >= 1,
            "the compile names the rule: {join(out, "\n")}")
    }
    t |> run("an aarch64 class lowers the NEON rows and answers true for halves") @(t : T?) {
        let ln <- isa_rows_dump(bin, "{dump}.arm",
            "--jit-target=aarch64-unknown-linux-gnu --jit-target-arch=arm-neon")
        for (row in NEON_SHUFFLE_ROWS) {
            t |> success(count_with(ln, row, "shufflevector") >= 1,
                "{row} is a shuffle in the dump ({length(ln)} lines)")
        }
        t |> success(count_with(ln, NEON_USHL) >= 1, "ushl lowers to {NEON_USHL}")
        t |> equal(count_with(ln, "llvm.x86."), 0, "no tile instruction on aarch64")
        t |> success(count_with(ln, HALVES_TRUE) >= 1 && count_with(ln, HALVES_FALSE) == 0,
            "jit_converts_halves is constant true")
    }
    t |> run("the x86-base class, without F16C, answers false for halves") @(t : T?) {
        let ln <- isa_rows_dump(bin, "{dump}.base", "{linux_x64} --jit-target-arch=x86-base")
        t |> success(count_with(ln, HALVES_FALSE) >= 1 && count_with(ln, HALVES_TRUE) == 0,
            "jit_converts_halves is constant false")
        t |> equal(count_with(ln, "llvm.x86.t"), 0, "no tile instruction without the matrix unit")
    }
    remove("{dump}.amx", terr)
    remove("{dump}.win", terr)
    remove("{dump}.tile", terr)
    remove("{dump}.arm", terr)
    remove("{dump}.base", terr)
}

// The target-side folds: get_target_triple /
// get_target_architecture_name answer for the artifact a compile
// EMITS (the --jit-target triple), the host's values with no triple,
// and a static_if over the triple selects the cross arm. Compile-only
// keeps the cross run on this host: the
// folds are decided from argv before the first module parses, and
// main runs interpreted. The children run with the default module
// cache on purpose: a --jit-target after the separator keys the
// cache, or a cached native compile serves the cross one with the
// host's folds.


let CROSS_TARGET_FIXTURE = "{get_das_root()}/tests/jit_tests/_cross_target_fixture.das"

[test(description = "the target triple and architecture name fold to the cross target's values for a --jit-target compile and to the host's otherwise", timeout = 1200)]
def test_cross_target_folds(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> success(true)
        return
    }
    let bin = get_host_binary()
    t |> run("a native compile answers the host and keeps the framework live") @(t : T?) {
        var ln : array<string>
        spawn_child("\"{bin}\" -jit \"{CROSS_TARGET_FIXTURE}\"", ln)
        t |> success(ln |> has("TRIPLE=[]"), "no triple on a native compile: {join(ln, " | ")}")
        t |> success(ln |> has("TARGET_ARCH=[{get_architecture_name()}]"),
                     "the target arch is the host's")
        t |> success(ln |> has("CROSS_PLATFORM=[]"), "no cross platform")
        t |> success(ln |> has("CROSS=[no]"), "a native compile takes the native arm")
        t |> success(ln |> has("LET_WASM=[false]"),
                     "a module-level let over the target folds false natively")
    }
    t |> run("a wasm64 cross target answers wasm64 on any host") @(t : T?) {
        var ln : array<string>
        spawn_child("\"{bin}\" -jit \"{CROSS_TARGET_FIXTURE}\" -- " +
            "--jit-target=wasm64-unknown-emscripten --jit-compile-only", ln)
        t |> success(ln |> has("TRIPLE=[wasm64-unknown-emscripten]"),
                     "the triple folds: {join(ln, " | ")}")
        t |> success(ln |> has("TARGET_ARCH=[wasm64]"), "the target arch is the triple's")
        t |> success(ln |> has("HOST_ARCH=[{get_architecture_name()}]"),
                     "the host arch stays the host's")
        t |> success(ln |> has("CROSS_PLATFORM=[emscripten]"), "the cross platform is emscripten")
        t |> success(ln |> has("CROSS=[yes]"), "a cross compile takes the cross arm")
        t |> success(ln |> has("LET_WASM=[true]"),
                     "a module-level let over the target folds true for wasm64")
    }
    t |> run("the last --jit-target on the command line wins, as every other argv reader takes it") @(t : T?) {
        var ln : array<string>
        spawn_child("\"{bin}\" -jit \"{CROSS_TARGET_FIXTURE}\" -- " +
            "--jit-target=x86_64-unknown-linux-gnu --jit-target=wasm64-unknown-emscripten " +
                "--jit-compile-only", ln)
        t |> success(ln |> has("TRIPLE=[wasm64-unknown-emscripten]"),
                     "the last triple folds: {join(ln, " | ")}")
    }
    t |> run("an x86_64 linux cross target answers x86_64") @(t : T?) {
        var ln : array<string>
        spawn_child("\"{bin}\" -jit \"{CROSS_TARGET_FIXTURE}\" -- " +
            "--jit-target=x86_64-unknown-linux-gnu --jit-compile-only", ln)
        t |> success(ln |> has("TARGET_ARCH=[x86_64]"),
                     "the target arch is the triple's: {join(ln, " | ")}")
        t |> success(ln |> has("CROSS_PLATFORM=[]"), "linux is not a cross platform name")
        t |> success(ln |> has("CROSS=[yes]"), "any cross target takes the cross arm")
    }
}

let OPERATOR_ONLY_PROGRAM = "options gen2
require UnitTest

[export]
def same(a, b : AbiRotor) : bool => a == b

[export]
def main \{
    pass
\}
"

let NO_EXTERN_PROGRAM = "options gen2

[export]
def sum(a, b : int) : int => a + b

[export]
def main \{
    pass
\}
"

[test(description = "a wasm64 -exe build asks for the runtime library when a bound operator is the program's only C++ call, and not when the program has none", timeout = 1200)]
def test_wasm_runtime_behind_an_operator(t : T?) {
    if (!llvm_jit_enabled()) {
        t |> success(true)
        return
    }
    let dir_r = create_temp_directory_result("wasm_runtime")
    if (!(dir_r is value)) {
        t |> failure("temp dir failed")
        return
    }
    let dir = unsafe(dir_r.value)
    let sources = fixed_array(OPERATOR_ONLY_PROGRAM, NO_EXTERN_PROGRAM)
    for (name, source, asks in ["operator", "plain"], sources, [true, false]) {
        let stem = "{dir}/{name}"
        t |> success(fwrite("{stem}.das", source), "{name}: the program is written")
        var inscope ln : array<string>
        spawn_in_temp("\"{get_host_binary()}\" {NO_DLL_CACHE_JIT} " +
            "-exe -output \"{stem}\" \"{stem}.das\" -- " +
            "--jit-target=wasm64-unknown-emscripten --jit-runtime-lib=\"{dir}/absent.a\" " +
            "--jit-path-to-linker=\"{dir}/absent\"", ln)
        let output = join(ln, "\n")
        t |> success(fexist("{stem}.o"), "{name}: the object is written: {output}")
        t |> equal(find(output, "runtime symbols referenced") >= 0, asks, "{name}: {output}")
    }
    rmdir_rec_result(dir)
}
