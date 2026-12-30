options gen2
options indenting = 4
options loop_unroll_cost = 0    // this fixture pins emitted loop shape; unrolling would rewrite it
options no_unused_block_arguments = false
options no_unused_function_arguments = false

// Shared fixtures + gates for the dasSpirv test suite. The Phase-1 `[compute_shader] square`
// lives here so its emitted blob (`square_spv`) has a single source shared by the opcode-shape,
// census, and spirv-val tests. validate_spirv shells out to SPIRV-Tools' spirv-val (the real
// witness); it soft-skips when the tool is absent, and CI carries none - the words assertions gate.

module _spirv_common shared public

require spirv/spirv_shader
require spirv/spirv_grammar
require spirv/spirv_dis
require spirv/spirv_builtins public
require daslib/fio
require math
require dastest/check_cache
require dastest/testing_support
require daslib/templates

// ===== Phase-1 fixture: data[i] = i*i, captured into the `square_spv : array<uint>` global =====
var @ssbo @binding = 0 data : array<uint>

// [marker(no_coverage)] keeps daslib/coverage from instrumenting the shader body: it is
// compile-time SPIR-V source, not runtime code, and the injected coverageData/ExprCall nodes
// are not lowerable by the emitter (they'd trip the annotation patch under --cov-path).
[compute_shader(local_size_x=64, name="square_spv"), marker(no_coverage)]
def square {
    let i = gl_GlobalInvocationID.x
    data[i] = i * i
}

// A fresh, caller-owned copy of the captured words (the global itself must not be mutated/moved).
def public square_words : array<uint> => clone_to_move(square_spv)

// ===== Phase-2 arithmetic fixtures: exercise every binary/unary scalar op the emitter supports.
// Operands are loaded SSBO values (+ the uint index), so no constants/conversions are needed yet —
// the opcode-shape + spirv-val gates only require each instruction to be emitted and valid. =====
var @ssbo @binding = 0 idata : array<int>
var @ssbo @binding = 0 fdata : array<float>

[compute_shader(local_size_x=64, name="uarith_spv"), marker(no_coverage)]
def uarith {
    let i = gl_GlobalInvocationID.x
    data[i] = data[i] + i       // IAdd
    data[i] = data[i] - i       // ISub
    data[i] = data[i] * i       // IMul
    data[i] = data[i] / i       // UDiv
    data[i] = data[i] % i       // UMod
}

[compute_shader(local_size_x=64, name="iarith_spv"), marker(no_coverage)]
def iarith {
    let i = gl_GlobalInvocationID.x
    idata[i] = idata[i] / 2     // SDiv  (signed int OpConstant 2)
    idata[i] = idata[i] % 3     // SRem  (OpConstant 3)
    idata[i] = -idata[i]        // SNegate
    idata[i] = ~idata[i]        // Not
}

[compute_shader(local_size_x=64, name="farith_spv"), marker(no_coverage)]
def farith {
    let i = gl_GlobalInvocationID.x
    fdata[i] = fdata[i] + 1.0f  // FAdd  (float OpConstant 1.0)
    fdata[i] = fdata[i] - 1.0f  // FSub
    fdata[i] = fdata[i] * 2.0f  // FMul  (OpConstant 2.0)
    fdata[i] = fdata[i] / 2.0f  // FDiv
    fdata[i] = fdata[i] % 2.0f  // FRem  (fmod, dividend's sign)
    fdata[i] = -fdata[i]        // FNegate
}

def public uarith_words : array<uint> => clone_to_move(uarith_spv)

def public iarith_words : array<uint> => clone_to_move(iarith_spv)

def public farith_words : array<uint> => clone_to_move(farith_spv)

var @ssbo @binding = 0 pr_x : array<float>
var @ssbo @binding = 1 pr_y : array<float2>

def private two_float_step(acc, x : float) : float {
    let s = acc + x
    let bv = s - acc
    return s + ((acc - (s - bv)) + (x - bv))
}

//! the body both twins share: the two-float step, the vector
//! products from either side, `fmod`, `mod`, `dot`, `mad`, a
//! compound step and an increment
def private precise_body(i : uint) {
    var s = two_float_step(pr_y[i].x, pr_x[i])
    s += dot(pr_y[i], float2(0.5, 0.25))
    s = mad(s, 0.5, pr_x[i])
    s++
    let v = 2.0 * pr_y[i] * 0.5 - float2(-s, s / 4.0 % 3.0)
    pr_y[i] = float2(fmod(v.x, 7.0), mod(v.y, 5.0))
}

[compute_shader(local_size_x=64, name="precise_spv", precise=true), marker(no_coverage)]
def precise_sum {
    precise_body(gl_GlobalInvocationID.x)
}

[compute_shader(local_size_x=64, name="plain_sum_spv"), marker(no_coverage)]
def plain_sum {
    precise_body(gl_GlobalInvocationID.x)
}

class PreciseKern {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>

    [spirv_kernel(local_size_x=64, name="precise_kern_spv", precise=true)]
    def run {
        let i = gl_GlobalInvocationID.x
        ys[i] = two_float_step(ys[i], xs[i])
    }
}

def public precise_words : array<uint> => clone_to_move(precise_spv)

def public plain_sum_words : array<uint> => clone_to_move(plain_sum_spv)

def public precise_kern_words : array<uint> => clone_to_move(precise_kern_spv)

// ===== Phase-2 control-flow fixtures: mutable locals (Function OpVariables), compound assignment,
// ++/--, comparisons (signed/unsigned/float), logical &&/||/!, and if/else (OpSelectionMerge +
// OpBranchConditional). One fixture per scalar class so every comparison-opcode flavor is covered. =====
[compute_shader(local_size_x=64, name="uctrl_spv"), marker(no_coverage)]
def uctrl {
    let i = gl_GlobalInvocationID.x
    var acc = data[i]           // mutable local -> Function OpVariable + Store
    var k = 0u
    k++                         // ++ -> Load/IAdd/Store
    acc += i                    // += -> IAdd
    acc -= k                    // -= -> ISub
    acc *= 2u                   // *= -> IMul
    if (acc > 100u) {           // UGreaterThan + if/else (SelectionMerge, BranchConditional)
        acc = acc / 3u
    } else {
        acc = acc + 1u
    }
    if (acc < i && i != 0u) {   // ULessThan, INotEqual, LogicalAnd, single-branch if
        acc = 0u
    }
    if (!(acc == 7u)) {         // IEqual + LogicalNot
        acc -= 2u
    }
    data[i] = acc
}

[compute_shader(local_size_x=64, name="ictrl_spv"), marker(no_coverage)]
def ictrl {
    let i = gl_GlobalInvocationID.x
    var acc = idata[i]
    if (acc >= 0) {             // SGreaterThanEqual
        acc += 2
    }
    if (acc <= 10) {            // SLessThanEqual
        acc -= 3
    }
    if (acc > 0 && acc < 100) { // SGreaterThan, SLessThan, LogicalAnd
        acc = acc / 2
    }
    idata[i] = acc
}

[compute_shader(local_size_x=64, name="fctrl_spv"), marker(no_coverage)]
def fctrl {
    let i = gl_GlobalInvocationID.x
    var acc = fdata[i]
    if (acc > 1.0f) {                       // FOrdGreaterThan
        acc *= 0.5f
    }
    if (acc < 0.0f || acc != 2.0f) {        // FOrdLessThan, FOrdNotEqual, LogicalOr
        acc += 3.0f
    }
    if (acc == 0.0f) {                      // FOrdEqual
        acc = 1.0f
    }
    if (acc >= 5.0f && acc <= 9.0f) {       // FOrdGreaterThanEqual, FOrdLessThanEqual
        acc -= 2.0f
    }
    fdata[i] = acc
}

def public uctrl_words : array<uint> => clone_to_move(uctrl_spv)

def public ictrl_words : array<uint> => clone_to_move(ictrl_spv)

def public fctrl_words : array<uint> => clone_to_move(fctrl_spv)

// ===== Phase-2 loop fixtures: while + range-for (OpLoopMerge 4-block) with break/continue. The
// structured CFG these produce is the real spirv-val workout — a misrouted break/continue or a
// missing block terminator fails validation. =====
[compute_shader(local_size_x=64, name="wloop_spv"), marker(no_coverage)]
def wloop {
    let i = gl_GlobalInvocationID.x
    var acc = 0u
    var k = data[i]
    while (k > 0u) {                // OpLoopMerge + UGreaterThan
        acc += k
        k--                        // -- decrement (ExprOp1) -> Load/ISub/Store
        if (acc > 1000u) {
            break                  // break -> Branch loop merge
        }
    }
    data[i] = acc
}

[compute_shader(local_size_x=64, name="floop_spv"), marker(no_coverage)]
def floop {
    let gi = gl_GlobalInvocationID.x
    var acc = 0
    for (j in range(10)) {          // range(n): init 0, SLessThan, IAdd update
        if (j == 5) {
            continue               // continue -> Branch loop continue block
        }
        acc += j
    }
    for (j in range(2, 8)) {        // range(lo, hi): init lo
        acc -= j
    }
    idata[gi] = acc
}

def public wloop_words : array<uint> => clone_to_move(wloop_spv)

def public floop_words : array<uint> => clone_to_move(floop_spv)

// ===== Phase-6 control-flow coverage fixtures (added during the AstVisitor port). Each targets a
// construct the Phase-2 fixtures left unexercised; all are byte-identical between the hand-walker and
// the visitor (golden gate) and spirv-val-clean — the structured-CFG validity oracle. =====

// nested loops (for inside while) + the full break/continue cross-product: continue+break in the
// inner for AND continue+break in the outer while (Phase-2 had break only in while, continue only in
// for). The loop_stack push/pop nesting is the #1 port risk; spirv-val rejects a misrouted target.
[compute_shader(local_size_x=64, name="nloop_spv"), marker(no_coverage)]
def nloop {
    let i = gl_GlobalInvocationID.x
    var acc = 0u
    var outer = data[i]
    while (outer > 0u) {
        outer--
        if (outer == 7u) {
            continue                    // continue in the OUTER while
        }
        for (j in range(4)) {
            if (j == 2) {
                continue                // continue in the INNER for
            }
            acc += outer
            if (acc > 5000u) {
                break                   // break out of the INNER for
            }
        }
        if (outer == 1u) {
            break                       // break out of the OUTER while
        }
    }
    data[i] = acc
}

// elif chain: if / elif / elif / else lowers to nested ExprIfThenElse in each if_false — exercises
// the recursive selection-merge nesting (Phase-2 only had single if and if/else).
[compute_shader(local_size_x=64, name="echain_spv"), marker(no_coverage)]
def echain {
    let i = gl_GlobalInvocationID.x
    var acc = idata[i]
    if (acc < 0) {
        acc = 0
    } elif (acc < 10) {
        acc++
    } elif (acc < 20) {
        acc += 2
    } else {
        acc = 100
    }
    idata[i] = acc
}

// early return inside a loop: the then-block terminates with OpReturn while the loop/merge blocks
// continue — the classic structured-CFG trap (a block already terminated + correct merge handling).
[compute_shader(local_size_x=64, name="eret_spv"), marker(no_coverage)]
def eret {
    let i = gl_GlobalInvocationID.x
    var acc = 0
    for (j in range(8)) {
        acc += idata[i] + j
        if (acc > 100) {
            idata[i] = acc
            return                      // early return from inside the for-loop
        }
    }
    idata[i] = acc
}

// runtime-bound for + bool local: `urange(0u, n)` with n a loaded SSBO value exercises the ExprCall
// (non-ExprConstRange) for-source path — endpoints come from emitted Loads, not folded constants
// (all Phase-2 ranges were constant). `var flag : bool` adds the bool Function-OpVariable store/load.
[compute_shader(local_size_x=64, name="rfor_spv"), marker(no_coverage)]
def rfor {
    let i = gl_GlobalInvocationID.x
    let n = data[i]                     // runtime upper bound
    var acc = 0u
    for (j in urange(0u, n)) {
        acc += j
    }
    var flag = acc > 50u               // nolint:LINT003 -- must stay `var`: the point is to exercise the bool Function OpVariable Store/Load path (a `let` would be an SSA value, not memory-backed)
    if (flag) {
        acc = 0u
    }
    data[i] = acc
}

def public nloop_words : array<uint> => clone_to_move(nloop_spv)

def public echain_words : array<uint> => clone_to_move(echain_spv)

def public eret_words : array<uint> => clone_to_move(eret_spv)

def public rfor_words : array<uint> => clone_to_move(rfor_spv)

//! three shapes, three folds: the bare induction constant, a nested pair through a `uint()` re-type, a non-zero lower bound.
[compute_shader(local_size_x=64, name="ufor_spv"), marker(no_coverage)]
def ufor {
    let gi = gl_GlobalInvocationID.x
    var acc : float[8]
    for [unroll_full] (i in range(8)) {
        acc[i] = float(i)
    }
    for [unroll_full] (t in range(2)) {
        for [unroll_full] (c in range(4)) {
            acc[t * 4 + c] += fdata[gi + (uint(t) * 8u + uint(c))]
        }
    }
    var s = 0.0
    for [unroll_full] (i in range(1, 8)) {
        s += acc[i]
    }
    fdata[gi] = s
}

def public ufor_words : array<uint> => clone_to_move(ufor_spv)

let private UFOLD_N = 4   //! a named module constant as the bound: the lint compile hands it over unfolded

//! every integer fold the unroll carries, over one induction variable: unary - and ~, the binary - / % << >> & | ^;
//! then the bound shapes a literal range() cannot spell: a literal urange, a zero-trip range and a one-trip range
[compute_shader(local_size_x=64, name="ufold_spv"), marker(no_coverage)]
def ufold {
    let gi = gl_GlobalInvocationID.x
    var s = 0.0
    for [unroll_full] (i in range(UFOLD_N)) {
        let u = uint(i)
        s += float(-i) + float(~u) + float(i - 1) + float(i / 2) + float(i % 3) + float(i << 1) + float(i >> 1) + float(i & 1) + float(i | 2) + float(i ^ 1)
    }
    for [unroll_full] (k in urange(2u, 5u)) {
        s += float(k)
    }
    for [unroll_full] (_z in range(0)) {
        s += 100.0
    }
    for [unroll_full] (_o in range(1)) {
        s++
    }
    fdata[gi] = s
}

def public ufold_words : array<uint> => clone_to_move(ufold_spv)

// ===== Phase-3 vertex/fragment fixtures: stage I/O (@in/@out + Location), rasterizer builtins
// (gl_Position/gl_VertexIndex/gl_InstanceIndex/gl_FragCoord), vector constructors
// (OpCompositeConstruct), dot (OpDot), and GLSL.std.450 math (OpExtInst). Each emitted blob is
// spirv-val'd; together they add the Phase-3 opcodes to the census. =====

// vertex: vertex-attribute -> clip position + a passthrough varying
var @in @location = 0 a_pos : float2
var @in @location = 1 a_color : float3
var @out @location = 0 v_color : float3
[vertex_shader(name="tri_vert_spv"), marker(no_coverage)]
def tri_vert {
    gl_Position = float4(a_pos, 0.0f, 1.0f)     // CompositeConstruct: vec2 + 2 scalars -> vec4
    v_color = a_color                            // varying passthrough (vec3 in -> vec3 out)
}

// fragment: varying -> framebuffer color (OriginUpperLeft execution mode)
var @in @location = 0 fi_color : float3
var @out @location = 0 frag_color : float4
[fragment_shader(name="tri_frag_spv"), marker(no_coverage)]
def tri_frag {
    frag_color = float4(fi_color, 1.0f)          // CompositeConstruct: vec3 + scalar -> vec4
}

// vertex: gl_VertexIndex / gl_InstanceIndex builtins driving a procedural position
var @out @location = 0 vi_col : float4
[vertex_shader(name="vindex_spv"), marker(no_coverage)]
def vindex {
    var x = 0.0f
    if (gl_VertexIndex == 0) {                    // VertexIndex (int Input builtin) + IEqual
        x = 1.0f
    }
    if (gl_InstanceIndex > 0) {                   // InstanceIndex (int Input builtin) + SGreaterThan
        x = x + 0.5f
    }
    gl_Position = float4(x, 0.0f, 0.0f, 1.0f)     // CompositeConstruct: 4 scalars
    vi_col = float4(x, x, x, 1.0f)
}

// vertex: gl_PointSize (BuiltIn PointSize Output) — the rasteriser uses this when the pipeline's
// topology is POINT_LIST, drawing each point as a screen-space splat of width gl_PointSize pixels.
// Same vertex-shader storage class as gl_Position (Output); writes route to a BuiltIn PointSize
// decorated OpVariable. Requires the largePoints device feature on the Vulkan side for sizes > 1.
[vertex_shader(name="point_size_spv"), marker(no_coverage)]
def point_size {
    gl_Position = float4(float(gl_VertexIndex), 0.0f, 0.0f, 1.0f)
    gl_PointSize = 4.0f                              // BuiltIn PointSize write -> screen-space splat width
}

// vertex: gl_DrawID (BuiltIn DrawIndex Input) — the multi-draw draw-call ordinal: 0 for the first
// vkCmdDraw / vkCmdDrawIndirect entry, 1 for the second, etc. Lets one vertex shader pick per-draw
// data (e.g. a per-draw transform out of an SSBO) without rebinding pipeline state. Triggers the
// DrawParameters capability emission (in core in SPIR-V 1.3).
[vertex_shader(name="draw_id_spv"), marker(no_coverage)]
def draw_id_vs {
    let x = float(gl_DrawID) * 0.1f                  // BuiltIn DrawIndex read -> per-draw offset
    gl_Position = float4(x, 0.0f, 0.0f, 1.0f)
}

// vertex: nonuniformEXT(idx) — VK_EXT_descriptor_indexing marker. Lowers to OpCopyObject (fresh result
// id) + OpDecorate NonUniform on the new id; triggers the OpCapability ShaderNonUniform + the
// OpExtension "SPV_EXT_descriptor_indexing" once-per-module. The descriptor-array indexing path that
// actually consumes the marked value lands in a separate slice; this fixture just exercises the marker
// emission + cap + extension.
[vertex_shader(name="nuext_spv"), marker(no_coverage)]
def nuext_vs {
    let i = nonuniformEXT(gl_VertexIndex)            // identity passthrough -> OpCopyObject + NonUniform decoration
    gl_Position = float4(float(i), 0.0f, 0.0f, 1.0f)
}

// fragment: gl_PointCoord (BuiltIn PointCoord Input) — the UV inside a rasterised point primitive,
// [0,1]^2 with (0.5, 0.5) at the centre of the sprite. Lets a fragment shader compute a circular
// mask + soft falloff for "pretty point sprites" without uploading a texture; valid only when the
// pipeline's topology is POINT_LIST. Storage class Input (read-only), fragment-stage-only.
var @out @location = 0 pc_color : float4
[fragment_shader(name="point_coord_spv"), marker(no_coverage)]
def point_coord {
    pc_color = float4(gl_PointCoord, 0.0f, 1.0f)     // BuiltIn PointCoord read -> sprite-space UV
}

// fragment: gl_FragCoord builtin + GLSL.std.450 math (dot/sqrt/clamp) -> grayscale
var @out @location = 0 m_out : float4
[fragment_shader(name="raster_math_spv"), marker(no_coverage)]
def raster_math {
    let p = gl_FragCoord                          // FragCoord (float4 Input builtin)
    let d = dot(p, p)                             // OpDot -> float
    let s = sqrt(d)                               // OpExtInst Sqrt (imports GLSL.std.450)
    let c = clamp(s, 0.0f, 1.0f)                  // OpExtInst FClamp
    m_out = float4(c, c, c, 1.0f)                 // CompositeConstruct
}

// vertex / fragment Flat-decoration fixtures: integer varyings auto-Flat (Vulkan spec mandate —
// the driver can't interpolate ints, so the emitter MUST decorate them), and an explicit @flat on a
// float varying forces flat-shading (a stylised-look knob). flat_vert/flat_frag cover both: an int
// passthrough (`mat_id`) which should emit Flat without the user asking, and a float passthrough
// (`flat_val`) carrying @flat which should also emit Flat. The plain float `smooth_val` carries no
// @flat and must NOT pick up the decoration — that's the negative control.
var @out @location = 0 mat_id : int                   // int Output -> auto-Flat
var @flat @out @location = 1 flat_val : float          // float Output + @flat -> Flat
var @out @location = 2 smooth_val : float              // float Output, no @flat -> no Flat
[vertex_shader(name="flat_vert_spv"), marker(no_coverage)]
def flat_vert {
    mat_id = gl_VertexIndex
    flat_val = float(gl_VertexIndex) * 0.5f
    smooth_val = float(gl_VertexIndex) * 0.25f
    gl_Position = float4(0.0f, 0.0f, 0.0f, 1.0f)
}

var @in @location = 0 fi_mat_id : int                  // int Input -> auto-Flat
var @flat @in @location = 1 fi_flat_val : float        // float Input + @flat -> Flat
var @in @location = 2 fi_smooth_val : float            // float Input, no @flat -> no Flat
var @out @location = 0 flat_color : float4
[fragment_shader(name="flat_frag_spv"), marker(no_coverage)]
def flat_frag {
    let m = float(fi_mat_id)
    flat_color = float4(m, fi_flat_val, fi_smooth_val, 1.0f)
}

// Neither END of the pipe is interpolated, so SPIR-V forbids an interpolation decoration on either —
// including the Flat an integer varying takes on every interface between them.  A vertex @in is an
// attribute the vertex buffer feeds whole (VUID-StandaloneSpirv-Flat-06202); a fragment @out is
// written straight to its attachment (VUID-StandaloneSpirv-Flat-06201).
var @in @location = 3 va_mat_id : int                  // int vertex attribute -> NO Flat
[vertex_shader(name="attr_vert_spv"), marker(no_coverage)]
def attr_vert {
    gl_Position = float4(float(va_mat_id), 0.0f, 0.0f, 1.0f)
}

var @out @location = 0 fo_mat_id : int                 // int fragment output -> NO Flat
[fragment_shader(name="attr_frag_spv"), marker(no_coverage)]
def attr_frag {
    fo_mat_id = 7
}

def public attr_vert_words : array<uint> => clone_to_move(attr_vert_spv)

def public attr_frag_words : array<uint> => clone_to_move(attr_frag_spv)

def public tri_vert_words : array<uint> => clone_to_move(tri_vert_spv)

def public point_size_words : array<uint> => clone_to_move(point_size_spv)

def public draw_id_words : array<uint> => clone_to_move(draw_id_spv)

def public nuext_words : array<uint> => clone_to_move(nuext_spv)

def public point_coord_words : array<uint> => clone_to_move(point_coord_spv)

def public tri_frag_words : array<uint> => clone_to_move(tri_frag_spv)

def public vindex_words : array<uint> => clone_to_move(vindex_spv)

def public raster_math_words : array<uint> => clone_to_move(raster_math_spv)

def public flat_vert_words : array<uint> => clone_to_move(flat_vert_spv)

def public flat_frag_words : array<uint> => clone_to_move(flat_frag_spv)

// ===== const arrays + dynamic indexing: the gl_VertexIndex hardcoded-triangle vertex shader.
// Exercises OpTypeArray, OpConstantComposite (vec + array constants), a Function-storage array
// OpVariable initialized from the constant, and OpAccessChain indexing by gl_VertexIndex. =====
var @out @location = 0 cv_color : float3
[vertex_shader(name="catri_spv"), marker(no_coverage)]
def catri {
    let positions = fixed_array(float2(0.0, -0.6), float2(0.6, 0.6), float2(-0.6, 0.6))
    let colors = fixed_array(float3(1.0, 0.0, 0.0), float3(0.0, 1.0, 0.0), float3(0.0, 0.0, 1.0))
    gl_Position = float4(positions[gl_VertexIndex], 0.0, 1.0)   // OpAccessChain + CompositeConstruct
    cv_color = colors[gl_VertexIndex]
}

def public catri_words : array<uint> => clone_to_move(catri_spv)

// ===== fixed-array literal of RUNTIME elements: glslang builds `int[5](a, b, c, d, e)` with one
// OpCompositeConstruct of the five values, then OpStores it into the array's Function-storage
// OpVariable. A `var` array is then written through OpAccessChain per element. =====
var @ssbo @binding = 0 rta_buf : array<float4>
[compute_shader(local_size_x=8, name="rtarr_spv"), marker(no_coverage)]
def rtarr {
    let i0 = int(gl_LocalInvocationID.x)
    let ticks = fixed_array(i0 - 2, i0 - 1, i0, i0 + 1, i0 + 2)
    var acc = float3(0.0, 0.0, 0.0)
    for (i in range(5)) {
        acc += rta_buf[ticks[i]].xyz
    }
    rta_buf[i0] = float4(acc, 0.0)
}

def public rtarr_words : array<uint> => clone_to_move(rtarr_spv)

// ===== Phase-4a UBO fixture: a @uniform struct read through OpAccessChain by field index. The
// struct's std140 layout exercises both packing edge cases — a scalar packing after a vec2
// (uv@16,flags@24,scale@28) and after a vec3 (dir@32,bias@44). Every field is read; member loads
// feed CompositeConstruct + scalar arithmetic + an int compare. No NEW opcodes vs const-arrays
// (member access is AccessChain/Load over a Block struct) — it broadens the resource surface. =====
struct Uniforms {
    color : float4      // std140 offset 0
    uv    : float2      // offset 16
    flags : int         // offset 24 (vec2 size 8 -> 24; int aligns to 4)
    scale : float       // offset 28
    dir   : float3      // offset 32 (vec3 aligns to 16)
    bias  : float       // offset 44 (packs into the vec3's trailing slot: vec3 size 12 -> 44)
}
var @uniform @binding = 0 ubo : Uniforms
var @out @location = 0 u_out : float4
[fragment_shader(name="ubo_frag_spv"), marker(no_coverage)]
def ubo_frag {
    var a = ubo.scale + ubo.bias            // FAdd: two scalar members (off 28 + 44)
    if (ubo.flags > 0) {                    // int member load + SGreaterThan
        a = a + 1.0f
    }
    let dir4 = float4(ubo.dir, a)           // CompositeConstruct: vec3 member + scalar
    let uv4 = float4(ubo.uv, a, a)          // CompositeConstruct: vec2 member + 2 scalars
    u_out = ubo.color                       // vec4 member load
    if (a > 0.0f) {
        u_out = dir4
    }
    if (a > 1.0f) {
        u_out = uv4
    }
}

def public ubo_frag_words : array<uint> => clone_to_move(ubo_frag_spv)

// ===== Phase-4b matrix fixture: a UBO with two float4x4 -> MVP transform. Matrices are tHandle
// types lowered to OpTypeMatrix (4 float4 columns); daslang stores them column-major (m[i] is
// column i) so they map to SPIR-V's default ColMajor (+ MatrixStride 16 in std140). Exercises
// OpMatrixTimesMatrix, OpMatrixTimesVector, OpVectorTimesScalar, and local-value swizzles
// (OpVectorShuffle for .xy, OpCompositeExtract for .w). =====
struct Camera {
    proj : float4x4     // std140 offset 0  (ColMajor, MatrixStride 16, size 64)
    view : float4x4     // std140 offset 64
}
var @uniform @binding = 0 cam : Camera
var @in @location = 0 in_pos : float3
var @out @location = 0 mv_color : float4
[vertex_shader(name="mvp_vert_spv"), marker(no_coverage)]
def mvp_vert {
    let mvp = cam.proj * cam.view           // OpMatrixTimesMatrix
    let world = float4(in_pos, 1.0f)        // OpCompositeConstruct
    let clip = mvp * world                  // OpMatrixTimesVector
    gl_Position = clip * 0.5f               // OpVectorTimesScalar (float4 * float)
    let xy = clip.xy                        // OpVectorShuffle (float2 from a local float4)
    let w = clip.w                          // OpCompositeExtract (float from a local float4)
    mv_color = float4(xy, w, 1.0f)          // OpCompositeConstruct from the swizzles
}

def public mvp_vert_words : array<uint> => clone_to_move(mvp_vert_spv)

// ===== Phase-4c push-constant fixture: a @push_constant struct -> PushConstant storage + Block,
// laid out like a UBO (std140 offsets) but with NO DescriptorSet/Binding (push constants are not
// descriptors) and not in the entry interface. Member access is the same OpAccessChain/OpLoad. =====
struct PushData {
    tint  : float4      // offset 0
    gamma : float       // offset 16
}
var @push_constant pc : PushData
var @out @location = 0 pc_out : float4
[fragment_shader(name="pc_frag_spv"), marker(no_coverage)]
def pc_frag {
    pc_out = pc.tint * pc.gamma     // PushConstant member loads -> VectorTimesScalar
}

def public pc_frag_words : array<uint> => clone_to_move(pc_frag_spv)

// ===== PR-G nested-block fixture: a UBO whose fields span the THREE composite shapes the pre-PR-G
// emitter rejected — a fixed-array of vec4 (ArrayStride 16), a nested struct (laid out non-Block at
// offset 48 / aligned to 16), and an array of struct (per-element ArrayStride 32). Every composite
// is read in the body so the OpAccessChain cascades (block -> field -> element -> sub-field) all
// land, including the ubo.lights[i].field shape that exercises both the storage-class fix in
// visitExprField and the chained-pointer branch in visitExprAt. =====
struct NMaterial {
    base_color : float4     // offset 0
    roughness  : float      // offset 16
    metallic   : float      // offset 20
}                           // size 24, std140 align 16, padded to 32

struct NLight {
    pos   : float4          // offset 0
    color : float4          // offset 16
}                           // size 32, std140 align 16

struct NestedUBO {
    palette  : float4[3]    // offset 0,  ArrayStride 16, total 48
    material : NMaterial    // offset 48 (aligned to 16), laid-out size 32
    lights   : NLight[2]    // offset 80, ArrayStride 32, total 64
}
var @uniform @binding = 0 nubo : NestedUBO
var @out @location = 0 nu_out : float4
[fragment_shader(name="ubo_nested_spv"), marker(no_coverage)]
def ubo_nested_frag {
    let p = nubo.palette[0]                                 // array-of-vec4 element
    let m = nubo.material.base_color * nubo.material.roughness  // nested-struct member
    let l = nubo.lights[1].pos + nubo.lights[1].color       // array-of-struct member chain
    nu_out = p + m + l
}

def public ubo_nested_words : array<uint> => clone_to_move(ubo_nested_spv)

// ===== Phase-4d combined image sampler fixture: a sampler2D global -> OpTypeImage +
// OpTypeSampledImage in UniformConstant storage + DescriptorSet/Binding; texture(tex, uv) ->
// OpLoad the sampled image + OpImageSampleImplicitLod (fragment-only, uses derivatives). =====
var @binding = 0 tex : sampler2D
var @in @location = 0 ti_uv : float2
var @out @location = 0 tex_out : float4
[fragment_shader(name="tex_frag_spv"), marker(no_coverage)]
def tex_frag {
    tex_out = texture(tex, ti_uv)       // OpLoad sampler + OpImageSampleImplicitLod
}

def public tex_frag_words : array<uint> => clone_to_move(tex_frag_spv)

// ===== PR-C descriptor array fixture: a sampler2D[8] global -> UniformConstant OpTypeArray of
// OpTypeSampledImage + DescriptorSet/Binding with count=8; texture(samplers[i], uv) ->
// OpAccessChain + OpLoad + OpImageSampleImplicitLod. nonuniformEXT on the index pulls in
// SampledImageArrayNonUniformIndexing cap + cascades NonUniform decoration onto the access-chain
// pointer + loaded sampler (the SPIR-V propagation rule for divergent descriptor indexing).
struct DarrPush {
    idx : int      // offset 0; the per-invocation descriptor index
}
var @set = 0 @binding = 0 samplers : sampler2D[8]
var @push_constant darr_pc : DarrPush
var @in @location = 0 darr_uv : float2
var @out @location = 0 darr_out : float4
[fragment_shader(name="darr_spv"), marker(no_coverage)]
def darr_fs {
    let i = nonuniformEXT(darr_pc.idx)    // OpCopyObject + NonUniform decoration on the marker id
    darr_out = texture(samplers[i], darr_uv)  // OpAccessChain (NonUniform-cascaded) + OpLoad + sample
}

def public darr_words : array<uint> => clone_to_move(darr_spv)

// ===== Phase-7.1a scalar conversions: float(int/uint), int(float/uint), uint(float/int) ->
// OpConvertSToF/UToF/FToS/FToU + OpBitcast (int<->uint same-width reinterpret). Reuses the existing
// int/uint/float SSBOs; every conversion opcode is exercised exactly once. =====
[compute_shader(local_size_x=64, name="conv_spv"), marker(no_coverage)]
def conv {
    let i = gl_GlobalInvocationID.x
    let s = idata[i]                    // int
    let u = data[i]                     // uint
    let f = fdata[i]                    // float
    fdata[i] = float(s) + float(u)      // ConvertSToF + ConvertUToF
    idata[i] = int(f) + int(u)          // ConvertFToS + Bitcast (uint -> int)
    data[i] = uint(f) + uint(s)         // ConvertFToU + Bitcast (int -> uint)
}

def public conv_words : array<uint> => clone_to_move(conv_spv)

// ===== Phase-7.1b storage image: an image2D global -> UniformConstant OpTypeImage (Rgba8, sampled=2)
// + DescriptorSet/Binding; imageLoad -> OpImageRead, imageStore -> OpImageWrite. A 2D dispatch writes a
// coordinate-derived gradient (the GPU gate proves the coordinate mapping; here it just emits valid SPIR-V). =====
var @binding = 0 img : image2D
[compute_shader(local_size_x=8, local_size_y=8, name="storimg_spv"), marker(no_coverage)]
def storimg {
    let gid = gl_GlobalInvocationID
    let coord = int2(int(gid.x), int(gid.y))
    let prev = imageLoad(img, coord)                                            // OpImageRead
    imageStore(img, coord, float4(float(gid.x), float(gid.y), prev.z, 1.0f))    // OpImageWrite
}

def public storimg_words : array<uint> => clone_to_move(storimg_spv)

// ===== storage-image @format qualifier: a bare image2D stays Rgba8 (default, back-compat); an
// @format = "r32f" image2D lowers to OpTypeImage format R32f (the Hi-Z depth-pyramid storage format).
// imageLoad/imageStore emit is format-agnostic (format lives on OpTypeImage), so the same ops serve both.
// Two distinct-format images -> two distinct OpTypeImage. spirv-val'd. =====
var @binding = 0 @format = "r32f" fmt_hzb : image2D
var @binding = 1 fmt_dst : image2D
[compute_shader(local_size_x=8, local_size_y=8, name="imgfmt_spv"), marker(no_coverage)]
def imgfmt {
    let gid = gl_GlobalInvocationID
    let coord = int2(int(gid.x), int(gid.y))
    let d = imageLoad(fmt_hzb, coord)                            // OpImageRead on the R32f image
    imageStore(fmt_dst, coord, float4(d.x, 0.0f, 0.0f, 1.0f))    // OpImageWrite on the default Rgba8 image
}

def public imgfmt_words : array<uint> => clone_to_move(imgfmt_spv)

// ===== local struct value member access: `let e = ssbo[i]; e.field` copies an SSBO struct element into
// an immutable local, then reads members off it. The let holds the loaded composite (OpLoad of the whole
// struct), so each member access lowers to OpCompositeExtract -- the value-path twin of the indexed
// access-chain form (`ssbo[i].field`). Reads only. spirv-val'd. =====
struct LsvElem {
    a : float4
    b : float4
}
var @ssbo @binding = 0 lsv_in : array<LsvElem>
var @ssbo @binding = 1 lsv_out : array<float4>
[compute_shader(local_size_x=64, name="lsvmember_spv"), marker(no_coverage)]
def lsvmember {
    let i = int(gl_GlobalInvocationID.x)
    let e = lsv_in[i]              // local copy of an SSBO struct element (OpLoad of the whole composite)
    lsv_out[i] = e.a + e.b         // two member reads -> exactly two OpCompositeExtract (no swizzles)
}

def public lsvmember_words : array<uint> => clone_to_move(lsvmember_spv)

// ===== Phase-7.2 explicit-LOD + texel fetch: textureLod -> OpImageSampleExplicitLod (Lod operand),
// texelFetch -> OpImage (extract image from the sampled image) + OpImageFetch. Both are derivative-free,
// so this fixture samples in a COMPUTE shader -- proving the stage lift (texture() is fragment-only). =====
var @binding = 1 cs_tex : sampler2D
[compute_shader(local_size_x=64, name="texlod_spv"), marker(no_coverage)]
def texlod {
    let i = gl_GlobalInvocationID.x
    let uv = float2(float(i) / 64.0f, 0.5f)                 // runtime uv (not a folded constant)
    let a = textureLod(cs_tex, uv, 1.0f)                    // OpImageSampleExplicitLod (in compute)
    let b = texelFetch(cs_tex, int2(int(i), 0), 0)          // OpImage + OpImageFetch
    fdata[i] = a.x + b.x                                    // scalar swizzles + FAdd
}

def public texlod_words : array<uint> => clone_to_move(texlod_spv)

// ===== Phase-7.3 additional sampler dimensionalities: samplerCube (Dim Cube), sampler3D (Dim 3D),
// sampler2DArray (Dim 2D + Arrayed). All sample via texture() with a float3 coordinate. These add NO
// new opcodes -- only different OpTypeImage Dim/Arrayed operands -- so they must stay within phase7b. =====
var @binding = 0 cube_tex : samplerCube
var @binding = 1 vol_tex : sampler3D
var @binding = 2 arr_tex : sampler2DArray
var @in @location = 0 dims_dir : float3
var @out @location = 0 dims_out : float4
[fragment_shader(name="dims_spv"), marker(no_coverage)]
def dims_frag {
    let c = texture(cube_tex, dims_dir)     // samplerCube -> OpTypeImage Dim Cube
    let v = texture(vol_tex, dims_dir)      // sampler3D   -> OpTypeImage Dim 3D
    let a = texture(arr_tex, dims_dir)      // sampler2DArray -> OpTypeImage Dim 2D, Arrayed 1
    dims_out = float4(c.x, v.y, a.z, 1.0f)  // scalar swizzles + CompositeConstruct
}

def public dims_words : array<uint> => clone_to_move(dims_spv)

// ===== Phase-7.4 separate image + sampler: a texture2D (standalone OpTypeImage) and a sampler
// (standalone OpTypeSampler) are two independent descriptors; sampleTexture combines them at the call
// site (OpSampledImage) before sampling. The Vulkan split model, distinct from the combined sampler2D. =====
var @binding = 0 sep_img : texture2D
var @binding = 1 sep_smp : sampler
var @in @location = 0 sep_uv : float2
var @out @location = 0 sep_out : float4
[fragment_shader(name="septex_spv"), marker(no_coverage)]
def septex_frag {
    sep_out = sampleTexture(sep_img, sep_smp, sep_uv)   // OpSampledImage + OpImageSampleImplicitLod
}

def public septex_words : array<uint> => clone_to_move(septex_spv)

// ===== Phase-8.1 ternary cond ? a : b -> OpSelect (branchless). A scalar select uses the scalar bool
// condition directly; a vector select with a scalar condition splats the bool to a bvecN first
// (SPIR-V < 1.4 requires the OpSelect condition width to match the result). =====
[compute_shader(local_size_x=64, name="tern_spv"), marker(no_coverage)]
def tern {
    let i = gl_GlobalInvocationID.x
    let a = fdata[i]
    let b = fdata[i + 1u]
    let s = a > b ? a : b                                        // nolint:PERF015 -- the scalar OpSelect fixture: the ternary IS the shape under test
    let v = a > b ? float4(a, a, a, a) : float4(b, b, b, b)      // vector OpSelect (splatted condition)
    fdata[i] = s + v.x
}

def public tern_words : array<uint> => clone_to_move(tern_spv)

// ===== tern_lazy: an ssbo load in a ternary / && / || operand - the branched lowering; the pure ternaries beside it stay OpSelect =====
[compute_shader(local_size_x=64, name="tern_lazy_spv"), marker(no_coverage)]
def tern_lazy {
    let i = gl_GlobalInvocationID.x
    let guarded = i < 100u ? fdata[i] : 0.0
    let both = i > 0u && fdata[i - 1u] > 0.0
    let either = i == 0u || fdata[i - 1u] < 0.0
    let pure = guarded > 0.0 ? guarded : -guarded           // nolint:PERF016 -- pure arms: still OpSelect
    fdata[i] = pure + (both ? 1.0 : 0.0) + (either ? 2.0 : 0.0)
}

def public tern_lazy_words : array<uint> => clone_to_move(tern_lazy_spv)

// ===== Phase-8.2 vector arithmetic + a folded const-vector operand. Component-wise +/-/ lower to
// OpFAdd/OpFSub/OpFDiv on the vector result type (scalar_class reads the lane kind); unary - is
// OpFNegate. float2(0.5,0.5) as an operand folds to ExprConstFloat2 -> OpConstantComposite (the gap
// Phase 7 deferred: a folded const vector used as an rvalue, not only inside a const-array init). =====
var @in @location = 0 va_in : float2
var @out @location = 0 va_out : float2
[fragment_shader(name="vecarith_spv"), marker(no_coverage)]
def vecarith {
    let a = va_in
    let b = va_in + float2(0.5, 0.5)    // folded const-vector operand + component-wise OpFAdd
    let c = a - b                       // component-wise OpFSub
    let d = c / b                       // component-wise OpFDiv
    va_out = -d                         // component-wise OpFNegate
}

def public vecarith_words : array<uint> => clone_to_move(vecarith_spv)

// ===== vec *= scalar: a compound-assignment multiply with a vector LHS and a scalar RHS must lower to
// OpVectorTimesScalar, NOT a component-wise OpFMul (illegal: OpFMul needs both operands == the result
// type). The `*` binop already routed mixed shapes through emit_mul; the `*=` path used to emit
// bo.code directly. Both a CONST scalar (the historical bug -- a folded constant went down the wrong
// path and crashed drivers) and a RUNTIME scalar are exercised. No NEW opcodes (VectorTimesScalar is
// already declared by the matrix fixture); spirv-val proves the shapes are legal. =====
var @in @location = 0 vts_in : float3
var @out @location = 0 vts_out : float3
[fragment_shader(name="vts_spv"), marker(no_coverage)]
def vts {
    var v = vts_in
    v *= 0.5            // vec3 *= CONST scalar  -> OpVectorTimesScalar
    var w = vts_in
    w *= vts_in.x       // vec3 *= RUNTIME scalar -> OpVectorTimesScalar
    vts_out = v + w
}

def public vts_words : array<uint> => clone_to_move(vts_spv)

// ===== Phase-8.3 GLSL.std.450 math breadth: exercise every reachable ext-inst the emitter maps beyond
// Phase 3's dot/sqrt/clamp. Keyed on the DASLANG name (lerp -> FMix, rsqrt -> InverseSqrt). Vectors are
// built from scalar swizzles (multi-component swizzle of a global is its own gap, closed in Phase 10.2).
// Each ext-inst is spirv-val'd + asserted by sub-opcode. =====
var @in @location = 0 mx_in : float4
var @out @location = 0 mx_out : float4
[fragment_shader(name="mathx_spv"), marker(no_coverage)]
def mathx {
    let x = mx_in.x
    let y = mx_in.y
    let v = float3(x, y, x)
    let w = float3(y, x, y)
    var r = 0.0f
    r += sin(x) + cos(x) + tan(x)
    r += asin(x) + acos(x) + atan(x) + atan2(y, x)
    r += pow(x, y) + exp(x) + log(x) + exp2(x) + log2(x)
    r += floor(x) + ceil(x) + round(x) + trunc(x) + fract(x)
    r += rsqrt(x)
    r += abs(x) + sign(x) + min(x, y) + max(x, y)
    r += lerp(x, y, 0.5f)                       // GLSL mix -> FMix
    r += length(v) + distance(v, w)
    let n = normalize(v)
    let cr = cross(v, w)
    let rf = reflect(v, w)
    let rr = refract(v, w, 0.5f)
    mx_out = float4(r + n.x + cr.x + rf.x + rr.x, 0.0f, 0.0f, 1.0f)
}

def public mathx_words : array<uint> => clone_to_move(mathx_spv)

// ===== Phase-10.1 SSBO std430 vector elements: array<float2/3/4> runtime arrays. The std430 ArrayStride
// is the element's base size rounded up to its base alignment: float2 -> 8, float3 -> 16 (size 12, align
// 16), float4 -> 16. Whole-element load/store + component-wise vector add; no new opcodes vs Phase 8. =====
var @ssbo @set = 0 @binding = 0 sv2 : array<float2>
var @ssbo @set = 0 @binding = 1 sv3 : array<float3>
var @ssbo @set = 0 @binding = 2 sv4 : array<float4>
[compute_shader(local_size_x=64, name="ssbovec_spv"), marker(no_coverage)]
def ssbovec {
    let i = gl_GlobalInvocationID.x
    sv2[i] = sv2[i] + float2(1.0, 0.0)          // float2 element: ArrayStride 8
    sv3[i] = sv3[i] + float3(0.0, 1.0, 0.0)     // float3 element: ArrayStride 16 (vec3 size 12, align 16)
    sv4[i] = sv4[i] + float4(0.0, 0.0, 0.0, 1.0) // float4 element: ArrayStride 16
}

// ===== Phase-10.1 SSBO std430 struct elements: array<Particle> runtime array. The element struct is
// laid out std430 (pos@0, vel@8, life@16; max member align 8 -> struct size 24 -> ArrayStride 24) and
// is NOT Block-decorated (only the outer wrapper struct is). Field access particles[i].field chains a
// second OpAccessChain off the element pointer. The compute-particle tutorial's foundation rail. =====
struct Particle {
    pos  : float2   // std430 offset 0
    vel  : float2   // offset 8
    life : float    // offset 16 (struct rounds to align 8 -> stride 24)
}
var @ssbo @binding = 0 particles : array<Particle>
[compute_shader(local_size_x=64, name="ssbostruct_spv"), marker(no_coverage)]
def ssbostruct {
    let i = gl_GlobalInvocationID.x
    let v = particles[i].vel                        // chained AccessChain (element + field) + Load
    particles[i].pos = particles[i].pos + v         // float2 field read + write
    particles[i].life = particles[i].life - 1.0f    // scalar field read + write
}

def public ssbovec_words : array<uint> => clone_to_move(ssbovec_spv)

def public ssbostruct_words : array<uint> => clone_to_move(ssbostruct_spv)

// ===== @readonly SSBO -> NonWritable. A rendering shader's shared-data buffers are declared readonly
// in GLSL so the driver may optimize (and no accidental write compiles); the @readonly annotation must
// lower to a NonWritable decoration on the OpVariable. Variable-level, NOT member-level: the block
// struct type is deduped (shared across same-element SSBOs), so a member decoration would leak onto a
// writable SSBO of the same element type. One readonly source + one writable dest -> exactly one
// NonWritable; spirv-val proves variable-level NonWritable is legal. =====
var @ssbo @readonly @binding = 0 ro_src : array<uint>
var @ssbo @binding = 1 ro_dst : array<uint>
[compute_shader(local_size_x=64, name="rossbo_spv"), marker(no_coverage)]
def rossbo {
    let i = gl_GlobalInvocationID.x
    ro_dst[i] = ro_src[i] * 2u      // read the readonly source, write the writable dest
}

def public rossbo_words : array<uint> => clone_to_move(rossbo_spv)

// ===== Phase-10.2 composite/global swizzle: multi-component swizzle of a bare global (the Phase-8
// out-of-scope note). A single-component global swizzle stays an lvalue (AccessChain); a multi-component
// one loads the whole global and OpVectorShuffle's it. Covers a builtin global (gl_FragCoord.xy), an @in
// global (contiguous .xyz + reordered .yx), single-component global (.w, still the pointer path), and a
// swizzle of a local value (regression). No new opcodes vs Phase 4b (VectorShuffle/CompositeExtract). =====
var @in @location = 0 sw_in : float4
var @out @location = 0 sw_out : float4
[fragment_shader(name="gswizzle_spv"), marker(no_coverage)]
def gswizzle {
    let fc = gl_FragCoord.xy         // multi-component swizzle of a builtin global -> OpVectorShuffle
    let rgb = sw_in.xyz              // multi-component swizzle of an @in global -> OpVectorShuffle
    let yx = sw_in.yx                // reordered multi-component swizzle -> OpVectorShuffle
    let a = sw_in.w                  // single-component global -> AccessChain (pointer), loaded here
    let lx = rgb.xy                  // swizzle of a LOCAL value (regression) -> OpVectorShuffle
    sw_out = float4(rgb, fc.x + yx.x + a + lx.y)
}

def public gswizzle_words : array<uint> => clone_to_move(gswizzle_spv)

// ===== Phase-10.3 fragment realism: discard (OpKill), screen-space derivatives (OpDPdx/OpDPdy/
// OpFwidth), textureSize (OpImageQuerySizeLod + the ImageQuery capability), and a gl_FragDepth write
// (BuiltIn FragDepth Output -> the DepthReplacing execution mode). discard/derivatives/gl_FragDepth are
// fragment-only; textureSize is stage-agnostic (exercised here in a fragment shader for convenience).
// discard() sits in an if-branch (it is a block terminator); dFdx/dFdy take the whole float2 global,
// fwidth a scalar. =====
var @binding = 0 fx_tex : sampler2D
var @in @location = 0 fx_uv : float2
var @out @location = 0 fx_color : float4
[fragment_shader(name="fragx_spv"), marker(no_coverage)]
def fragx {
    if (fx_uv.x < 0.0f) {
        discard()                       // OpKill (fragment-only terminator)
    }
    let dx = dFdx(fx_uv)                 // OpDPdx (float2)
    let dy = dFdy(fx_uv)                 // OpDPdy (float2)
    let w = fwidth(fx_uv.x)              // OpFwidth (scalar)
    let sz = textureSize(fx_tex, 0)      // OpImageQuerySizeLod -> int2 (ImageQuery capability)
    gl_FragDepth = fx_uv.x               // BuiltIn FragDepth write -> DepthReplacing execution mode
    fx_color = float4(dx.x + dy.y + w, float(sz.x), float(sz.y), 1.0f)
}

def public fragx_words : array<uint> => clone_to_move(fragx_spv)

// ===== early_fragment_tests: [fragment_shader(early_fragment_tests=true)] -> the EarlyFragmentTests
// execution mode. Depth/stencil run BEFORE the shader, so an occluded / stencil-killed fragment skips
// the body (and its discard / side effects). GLSL layout(early_fragment_tests). =====
var @out @location = 0 ef_color : float4
[fragment_shader(name="early_frag_spv", early_fragment_tests=true), marker(no_coverage)]
def early_frag {
    ef_color = float4(1.0f, 0.0f, 0.0f, 1.0f)
}

def public early_frag_words : array<uint> => clone_to_move(early_frag_spv)

// ===== Phase-10.4 depth-compare (shadow) sampling: a sampler2DShadow sampled via textureCompare
// (OpImageSampleDrefImplicitLod). The sampler's OpTypeImage carries Depth=1 and the descriptor reflects
// as a comparison_sampler (not a plain combined_image_sampler). The reference value is the fragment's
// light-space depth (a runtime @in); the scalar result is the comparison (1 = lit, 0 = shadowed).
// Implicit LOD -> fragment-only. =====
var @binding = 0 sh_shadow : sampler2DShadow
var @in @location = 0 sh_uv : float2
var @in @location = 1 sh_ref : float
var @out @location = 0 sh_color : float4
[fragment_shader(name="fragshadow_spv"), marker(no_coverage)]
def fragshadow {
    let lit = textureCompare(sh_shadow, sh_uv, sh_ref)   // OpImageSampleDrefImplicitLod -> scalar in [0,1]
    sh_color = float4(lit, lit, lit, 1.0f)
}

def public fragshadow_words : array<uint> => clone_to_move(fragshadow_spv)

// ===== MRT: multiple @location outputs in a fragment shader (G-buffer prep for tutorial 10's
// deferred rendering). Each `var @out @location = N` global is its own Output OpVariable with a
// distinct Location decoration; the entry-point interface lists all of them. This locks in the
// per-global Location model so a future MRT-breaking change in spirv_emit.das gets caught here
// instead of in a downstream tutorial. =====
var @in @location = 0 mrt_uv : float2
var @out @location = 0 mrt_position : float4
var @out @location = 1 mrt_normal   : float4
var @out @location = 2 mrt_albedo   : float4
[fragment_shader(name="mrt_spv"), marker(no_coverage)]
def mrt {
    mrt_position = float4(mrt_uv.x, mrt_uv.y, 0.0f, 1.0f)   // OpStore -> mrt_position (location 0)
    mrt_normal   = float4(0.0f, 1.0f, 0.0f, 0.0f)            // OpStore -> mrt_normal   (location 1)
    mrt_albedo   = float4(0.8f, 0.2f, 0.4f, 1.0f)            // OpStore -> mrt_albedo   (location 2)
}

def public mrt_words : array<uint> => clone_to_move(mrt_spv)

// ===== Subpass input attachment: a Vulkan deferred-rendering rail (tutorial 10 lighting subpass).
// Reads a previous subpass's color/depth at the SAME fragment coordinate via subpassLoad. The
// opaque type subpassInput lowers to OpTypeImage Dim=SubpassData (Sampled=2, no format) decorated
// with InputAttachmentIndex (from @input_attachment_index); subpassLoad emits OpImageRead with an
// internal int2(0,0) coord. Requires the InputAttachment capability. =====
var @set = 0 @binding = 0 @input_attachment_index = 0 sp_color : subpassInput
var @out @location = 0 sp_out : float4
[fragment_shader(name="subpass_spv"), marker(no_coverage)]
def subpass_load_frag {
    let sample = subpassLoad(sp_color)         // OpImageRead -> read color from prev subpass
    sp_out = float4(sample.x, sample.y, sample.z, 1.0f)
}

def public subpass_words : array<uint> => clone_to_move(subpass_spv)

// ===== named layout-index constants: @set / @binding taking a module-scope `let` int constant
// rather than a literal. The identifier is stored as a STRING annotation arg, so the emitter resolves
// it to the constant's value in the DescriptorSet/Binding decorations. Guards that resolution -- the
// pre-fix emitter silently bound 0 (the `?as tInt ?? 0` fallback swallowed the string). =====
let BIND_CONST_SET  = 2
let BIND_CONST_SLOT = 7
// local_size_x takes a constant NAME too, so a shader can spell a platform-configured workgroup size.
// The annotation stores the identifier as a string arg, which the pre-fix macro read with `?as tInt`
// and silently turned into 1 -- a wrong LocalSize that still compiles and still passes spirv-val.
let BIND_CONST_LOCAL_SIZE = 32
var @ssbo @set = BIND_CONST_SET @binding = BIND_CONST_SLOT bindconst_data : array<uint>
[compute_shader(local_size_x=BIND_CONST_LOCAL_SIZE, name="bindconst_spv"), marker(no_coverage)]
def bindconst {
    let i = gl_GlobalInvocationID.x
    bindconst_data[i] = i
}

def public bindconst_words : array<uint> => clone_to_move(bindconst_spv)

// ===== Phase-10.5 compute-tier fixtures: shared memory + barriers + atomics =====
// cshared: a workgroup-shared scratch array (`@workgroup`, GLSL `shared` -> Workgroup OpVariable),
// the control + shared-memory sync (barrier() -> OpControlBarrier, memoryBarrierShared() ->
// OpMemoryBarrier), and an atomicAdd onto an SSBO element (OpAtomicIAdd at Device scope, since the
// target lives in buffer memory). The canonical tiled-reduction skeleton.
var @ssbo @binding = 0 rin : array<uint>
var @ssbo @binding = 1 rout : array<uint>
var @workgroup rtile : uint[64]

[compute_shader(local_size_x=64, name="cshared_spv"), marker(no_coverage)]
def cshared {
    let lid = gl_LocalInvocationID.x
    let gid = gl_GlobalInvocationID.x
    rtile[lid] = rin[gid]       // store into shared memory (Workgroup OpAccessChain + OpStore)
    barrier()                   // OpControlBarrier (execution + shared-memory rendezvous)
    memoryBarrierShared()       // OpMemoryBarrier (shared-memory ordering)
    let _o = atomicAdd(rout[0], rtile[lid])   // OpAtomicIAdd onto an SSBO element (Device scope)
}

// cbufbar: the cross-invocation SSBO handoff sync — memoryBarrierBuffer() (OpMemoryBarrier at
// Device scope, UniformMemory|AcquireRelease semantics, glslang's lowering) paired with
// barrier(). The buffer twin of the shared-memory sync above: barrier() alone carries only
// WorkgroupMemory semantics, which does not order buffer writes for other invocations.
var @ssbo @binding = 0 bb_io : array<uint>

[compute_shader(local_size_x=64, name="cbufbar_spv"), marker(no_coverage)]
def cbufbar {
    let lid = gl_LocalInvocationID.x
    let gid = gl_GlobalInvocationID.x
    bb_io[gid] = gid * 3u
    memoryBarrierBuffer()
    barrier()
    bb_io[gid] = bb_io[gid ^ 1u] + lid
}

def public cbufbar_words : array<uint> => clone_to_move(cbufbar_spv)

// cossbo: @coherent -> Coherent on the SSBO OpVariable (not the block member); the last-arriving-workgroup hand-off is a body that needs the decoration
var @ssbo @coherent @binding = 0 co_rows : array<uint>
var @ssbo @binding = 1 co_arrived : array<uint>
var @ssbo @binding = 2 co_out : array<uint>
var @workgroup co_arrival : uint[1]

[compute_shader(local_size_x=64, name="cossbo_spv"), marker(no_coverage)]
def cossbo {
    let lid = gl_LocalInvocationID.x
    let wg = gl_WorkGroupID.x
    co_rows[wg * 64u + lid] = wg + lid
    memoryBarrierBuffer()
    barrier()
    if (lid == 0u) {
        co_arrival[0] = atomicAdd(co_arrived[0], 1u)
    }
    barrier()
    if (co_arrival[0] + 1u == gl_NumWorkGroups.x) {
        memoryBarrierBuffer()
        var s = 0u
        var w = 0u
        while (w < gl_NumWorkGroups.x) {
            s += co_rows[w * 64u + lid]
            w++
        }
        co_out[lid] = s
        if (lid == 0u) {
            co_arrived[0] = 0u
        }
    }
}

def public cossbo_words : array<uint> => clone_to_move(cossbo_spv)

// catomics: the rest of the atomic family on @workgroup int + uint scalar counters (Workgroup
// scope). Both signednesses are present so atomicMin/Max emit BOTH the signed (SMin/SMax) and
// unsigned (UMin/UMax) opcodes; atomicCompSwap is the OpAtomicCompareExchange CAS. The results feed
// an SSBO write so they stay live.
var @workgroup acnt_i : int
var @workgroup acnt_u : uint
var @ssbo @binding = 0 aout : array<int>

[compute_shader(local_size_x=64, name="catomics_spv"), marker(no_coverage)]
def catomics {
    let gid = gl_GlobalInvocationID.x
    let v = int(gid)
    let u = gid
    let a = atomicMin(acnt_i, v)            // OpAtomicSMin
    let b = atomicMax(acnt_i, v)            // OpAtomicSMax
    let c = atomicMin(acnt_u, u)            // OpAtomicUMin
    let d = atomicMax(acnt_u, u)            // OpAtomicUMax
    let e = atomicAnd(acnt_i, v)            // OpAtomicAnd
    let f = atomicOr(acnt_i, v)             // OpAtomicOr
    let g = atomicXor(acnt_i, v)            // OpAtomicXor
    let h = atomicExchange(acnt_i, v)       // OpAtomicExchange
    let kk = atomicCompSwap(acnt_i, 0, v)   // OpAtomicCompareExchange
    aout[gid] = a + b + e + f + g + h + kk + int(c) + int(d)
}

def public cshared_words : array<uint> => clone_to_move(cshared_spv)

def public catomics_words : array<uint> => clone_to_move(catomics_spv)

// ===== float atomicAdd + the single-component swizzle lvalue =====
// cfatomic: atomicAdd onto ONE COMPONENT of an SSBO vector element (fout[i].x), the shape a scatter
// pass accumulating an RGB radiance uses. Two features meet here:
//   - the component of an addressable vector is an lvalue: OpAccessChain chains the component index
//     off the element pointer, so the atomic target is a StorageBuffer float (NOT a loaded vector).
//     The same pointer is what makes the plain component store below (fout[i].w = ...) work.
//   - a float target picks OpAtomicFAddEXT and pulls in OpCapability AtomicFloat32AddEXT +
//     OpExtension "SPV_EXT_shader_atomic_float_add".
// Device scope, since the target lives in buffer memory. A READ of a component (fin[gid].y) stays a
// CompositeExtract off the loaded vector -- the pointer path is taken only by a pointer consumer.
var @ssbo @binding = 0 fin : array<float4>
var @ssbo @binding = 1 fout : array<float4>

[compute_shader(local_size_x=64, name="cfatomic_spv"), marker(no_coverage)]
def cfatomic {
    let gid = int(gl_GlobalInvocationID.x)
    let v = fin[gid].y                  // component READ -> OpCompositeExtract off the loaded vector
    let a = atomicAdd(fout[0].x, v)     // OpAtomicFAddEXT on a StorageBuffer float
    let b = atomicAdd(fout[0].z, v * 2.0f)
    fout[gid].w = a + b                 // component STORE through the same OpAccessChain
}

def public cfatomic_words : array<uint> => clone_to_move(cfatomic_spv)

// ===== Phase-10.6 storage-image size query + module-scope shader constants =====
// imgquery: imageSize(img) -> OpImageQuerySize (the storage image's dimensions in texels, NO LOD --
// a storage image is Sampled=2 so the no-LOD query is legal, unlike textureSize which needs a LOD).
// Pulls in the ImageQuery capability. Lets a compute shader size its pixel<->coordinate mapping off
// the bound image instead of a hardcoded extent (the Mandelbrot-tutorial rail).
var @binding = 0 qimg : image2D
[compute_shader(local_size_x=8, local_size_y=8, name="imgquery_spv"), marker(no_coverage)]
def imgquery {
    let gid = gl_GlobalInvocationID
    let dim = imageSize(qimg)                            // OpImageQuerySize -> int2
    let coord = int2(int(gid.x), int(gid.y))
    let u = float(gid.x) / float(dim.x)                  // the queried size feeds the mapping
    let v = float(gid.y) / float(dim.y)
    imageStore(qimg, coord, float4(u, v, 0.0f, 1.0f))
}

// modconst: module-scope shader constants. An immutable `let X = <const-expr>` at module scope folds to
// an OpConstant and references resolve straight to it (no OpVariable / OpLoad) -- so a shader can hoist
// iteration counts, view rectangles, etc. to module scope and share them with the host. Scalar (float +
// int) and a folded const-vector module const are all exercised. Counterpart fail-closed case (a mutable
// `var` global must still be rejected) lives in test_fail_closed.das.
let MC_LO = -2.0f
let MC_HI = 1.0f
let MC_ITER = 16
let MC_BASE = float2(0.5, 0.5)
[compute_shader(local_size_x=64, name="modconst_spv"), marker(no_coverage)]
def modconst {
    let i = gl_GlobalInvocationID.x
    var acc = MC_LO + float(MC_ITER)        // module-scope float + int consts as rvalues
    for (_k in range(MC_ITER)) {            // int const as a loop bound (counter unused)
        acc += MC_HI
    }
    let b = MC_BASE                          // folded const-vector module const
    fdata[i] = acc + b.x
}

def public imgquery_words : array<uint> => clone_to_move(imgquery_spv)

def public modconst_words : array<uint> => clone_to_move(modconst_spv)

// ===== Phase-11 user-defined shader functions: OpFunction / OpFunctionCall + ref-param copy-in/out =====
// Each user function called (transitively) from a shader is emitted as its own OpFunction. A value
// parameter binds an SSA OpFunctionParameter; a by-reference parameter binds a Function pointer and the
// caller wraps the argument in a copy-in / copy-out temp (Logical addressing forbids passing an
// access-chain pointer straight to a call). The only NEW opcodes are OpFunctionCall / OpFunctionParameter
// / OpReturnValue; everything else reuses already-declared opcodes.

def private uf_add1(x : int) : int => x + 1  // scalar value param, scalar return
def private uf_muladd(a, b, c : int) : int => a * b + c  // multiple value params
def private uf_double(x : int) : int {              // transitive: calls the shared uf_add1 twice
    return uf_add1(uf_add1(x))
}
def private uf_grade(uv : float2) : float3 {        // vector value param + vector return
    return float3(uv.x, uv.y, uv.x + uv.y)
}

// userfn: value-param surface. uf_add1 is shared (called directly AND inside uf_double) -> ONE OpFunction
// but several OpFunctionCall; uf_grade is the vector-in/vector-out showcase.
[compute_shader(local_size_x=64, name="userfn_spv"), marker(no_coverage)]
def userfn {
    let i = int(gl_GlobalInvocationID.x)
    let a = uf_add1(idata[i])                       // scalar value call
    let b = uf_muladd(a, 2, 3)                      // multi-arg value call
    let c = uf_double(b)                            // transitive (uf_double -> uf_add1 x2)
    let g = uf_grade(float2(float(a), float(b)))    // vector param + vector return
    idata[i] = a + b + c + int(g.x + g.y + g.z)
}

def private uf_accumulate(var acc : float&; x : float) {   // by-reference param (read-modify-write), void
    acc = acc + x * x
}
def private uf_scale_inplace(var v : float&; s : float) {  // a second ref helper (mixed with a value arg)
    v = v * s
}

// userfn_ref: by-reference parameter copy-in/copy-out. `acc` is a local var; each call copies its current
// value into a Function temp, runs the helper through the temp pointer, then copies the temp back into acc.
[compute_shader(local_size_x=64, name="userfn_ref_spv"), marker(no_coverage)]
def userfn_ref {
    let i = int(gl_GlobalInvocationID.x)
    var acc = 0.0f
    uf_accumulate(acc, fdata[i])    // ref arg + value arg
    uf_accumulate(acc, 1.0f)        // shared ref helper, second call site
    uf_scale_inplace(acc, 0.5f)     // a different ref helper
    fdata[i] = acc
}

def private uf_lane_seed() : uint {     // a no-arg helper that READS a builtin global (gl_GlobalInvocationID)
    return gl_GlobalInvocationID.x * 747796405u + 2891336453u
}

// userfn_global: a helper with no parameters that reads a module global directly (the global is collected
// transitively through the helper and classified once for the whole module).
[compute_shader(local_size_x=64, name="userfn_global_spv"), marker(no_coverage)]
def userfn_global {
    let i = gl_GlobalInvocationID.x
    data[i] = uf_lane_seed()
}

[spirv_inline]
def uf_inl_scaled(x : float; k : int) : float {   // a value helper: a branch, then one tail return
    var s = x
    if (k > 1) {
        s = s * float(k)
    }
    return s + 1.0f
}
// a ref helper over an array element, its loop and a nested inline
// call
[spirv_inline]
def private uf_inl_acc(var acc : float&; x : float) {
    var j = 0
    while (j < 2) {
        acc += uf_inl_scaled(x, j)
        j++
    }
}
// a plain helper an inlined body calls: still its own OpFunction
def private uf_inl_called(x : float) : float => x * 0.5f
[spirv_inline]
def private uf_inl_outer(x : float) : float => (uf_inl_called(x) + uf_inl_scaled(x, 3) +
    uf_inl_static(x))
// a static_if per arm return: the dead arm is gone, one tail return
// left
[spirv_inline]
def private uf_inl_static(x : float) : float {
    static_if (typeinfo sizeof(x) == 4) {
        return x * 2.0f
    } else {
        return x
    }
}

// userfn_inline: [spirv_inline] helpers visited in place - no
// OpFunction and no OpFunctionCall for them, a by-reference
// parameter bound to the caller's lvalue (an element of a local
// array), a tail value, a nested inline, and a plain helper called
// from an inlined body
[compute_shader(local_size_x=64, name="userfn_inline_spv"), marker(no_coverage)]
def userfn_inline {
    let i = int(gl_GlobalInvocationID.x)
    var acc : float[2]
    acc[0] = 0.0f
    acc[1] = 0.0f
    uf_inl_acc(acc[i & 1], fdata[i])
    fdata[i] = acc[0] + acc[1] + uf_inl_outer(fdata[i])
}

struct UfTagHalf {}
struct UfTagTwice {}
[template(tag), spirv_inline, unused_argument(tag)]
def private uf_tagged(tag : UfTagHalf; x : float) : float => x * 0.5f
[template(tag), spirv_inline, unused_argument(tag)]
def private uf_tagged(tag : UfTagTwice; x : auto(NT)) : NT => x * 2.0f

// The static_if waits for a generic call, so the clone's body still
// names the tag, or its alias, when [template] makes it.
def private uf_positive(x : auto) => x > 0.0f
[template(tag), spirv_inline, unused_argument(tag)]
def private uf_sized(tag : auto; x : float) : float {
    static_if (!typeinfo is_pointer(uf_positive(x))) {
        return x * float(typeinfo sizeof(tag))
    }
}
[template(tag), spirv_inline, unused_argument(tag)]
def private uf_sized_exact(tag : float3; x : float) : float {
    static_if (!typeinfo is_pointer(uf_positive(x))) {
        return x * float(typeinfo sizeof(tag))
    }
}
[template(tag), spirv_inline, unused_argument(tag)]
def private uf_sized_alias(tag : auto(TT); x : float) : float {
    static_if (!typeinfo is_pointer(uf_positive(x))) {
        return x * float(typeinfo sizeof(type<TT>))
    }
}

[compute_shader(local_size_x=64, name="userfn_template_spv"), marker(no_coverage)]
def userfn_template {
    let i = int(gl_GlobalInvocationID.x)
    fdata[i] = uf_tagged(type<UfTagHalf>, fdata[i]) + uf_tagged(type<UfTagTwice>, fdata[i])
}

[compute_shader(local_size_x=64, name="userfn_template_named_spv"), marker(no_coverage)]
def userfn_template_named {
    let i = int(gl_GlobalInvocationID.x)
    let by_generic = uf_sized(type<double>, fdata[i])
    let by_exact = uf_sized_exact(type<float3>, fdata[i])
    let by_alias = uf_sized_alias(type<float4>, fdata[i])
    fdata[i] = by_generic + by_exact + by_alias
}

struct UfInlArgs {
    n : uint
    gain : float
}

// userfn_inline_method: [spirv_inline] kernel-class methods - a
// self-method chain reading members and the push block, and a
// by-reference method over an element of a local array, all visited
// in the kernel body
class UfInlKern {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @push_constant pa : UfInlArgs

    [spirv_inline]
    def gained(v : float) : float => v * pa.gain

    [spirv_inline]
    def add_gained(var acc : float&; i : uint) {
        acc += gained(xs[i])
    }

    [spirv_kernel(local_size_x=64, name="userfn_inline_method_spv"), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        if (i < pa.n) {
            var acc : float[2]
            acc[0] = 1.0f
            acc[1] = 0.0f
            add_gained(acc[i & 1u], i)
            ys[i] = acc[0] + acc[1]
        }
    }
}

def public userfn_inline_method_words : array<uint> => <- clone_to_move(userfn_inline_method_spv)

// userfn_private_method: a private kernel class family beside its
// public twin - the compiler replaces a closed family's self-method
// invoke with a direct call of the method's function, and both forms
// lower to the same words: an inlined value method and a called void
// method
class private SpPvBase {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>

    [spirv_inline]
    def pick(i : uint) : float => xs[i] * 2.0

    def store(i : uint; v : float) {
        ys[i] = v
    }
}

class private SpPvKid : SpPvBase {
    [spirv_kernel(local_size_x=64, name="userfn_private_method_spv"), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
    }
}

def public userfn_private_method_words : array<uint> => <- clone_to_move(userfn_private_method_spv)

class SpPbBase {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>

    [spirv_inline]
    def pick(i : uint) : float => xs[i] * 2.0

    def store(i : uint; v : float) {
        ys[i] = v
    }
}

class SpPbKid : SpPbBase {
    [spirv_kernel(local_size_x=64, name="userfn_public_method_spv"), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        store(i, pick(i))
    }
}

def public userfn_public_method_words : array<uint> => <- clone_to_move(userfn_public_method_spv)

class UfInlLazyKern {
    @ssbo @binding = 0 xs : array<float>
    @ssbo @binding = 1 ys : array<float>
    @push_constant pa : UfInlArgs

    [spirv_inline]
    def guarded(i : uint) : float => i < pa.n ? xs[i] : 0.0

    [spirv_kernel(local_size_x=64, name="userfn_inline_lazy_spv"), marker(no_coverage)]
    def run {
        let i = gl_GlobalInvocationID.x
        ys[i] = guarded(i)
    }
}

def public userfn_inline_lazy_words : array<uint> => <- clone_to_move(userfn_inline_lazy_spv)

def public userfn_words : array<uint> => clone_to_move(userfn_spv)

def public userfn_inline_words : array<uint> => <- clone_to_move(userfn_inline_spv)

def public userfn_template_words : array<uint> => <- clone_to_move(userfn_template_spv)

def public userfn_template_named_words : array<uint> => <- clone_to_move(userfn_template_named_spv)

def public userfn_ref_words : array<uint> => clone_to_move(userfn_ref_spv)

def public userfn_global_words : array<uint> => clone_to_move(userfn_global_spv)

// ===== gl_WorkGroupSize fixture: the workgroup size is a compile-time CONSTANT, not a dispatch
// input. wgs_flat_index reads it from a helper, the way a shared module does: the helper names no
// local_size of its own and still lowers to the size of the shader that compiled it. =====
def private wgs_flat_index() : uint =>
    gl_WorkGroupID.x * gl_WorkGroupSize.x + gl_LocalInvocationID.x

[compute_shader(local_size_x=64, name="wgsize_spv"), marker(no_coverage)]
def wgsize {
    data[wgs_flat_index()] = gl_WorkGroupSize.x
}

def public wgsize_words : array<uint> => clone_to_move(wgsize_spv)

//! The id of the OpTypeInt `width` `signedness` the module declares,
//! 0 when it has none.
def public int_type_id(words : array<uint>; width, signedness : uint) : uint {
    var id = 0u
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.TypeInt) && n >= 3 && w[s + 1] == width && w[s + 2] == signedness) {
            id = w[s]
        }
    }
    return id
}

// ===== spirv-val gate =====
struct SpirvValResult {
    ran : bool      // false => tool not found (soft-skip locally; CI provides it)
    ok  : bool
    msg : string
}

def public validate_spirv(words : array<uint>; target_env : string = "vulkan1.1") : SpirvValResult {
    let tool = vulkan_sdk_tool("spirv-val")
    if (empty(tool.exe)) return SpirvValResult(ran = false, ok = false, msg = "spirv-val not found")
    let key = hash("{tool.stamp}|{target_env}|{hash(words)}")
    if (check_passed("spirv-val", key)) return SpirvValResult(ran = true, ok = true)
    let path = path_join(test_temp_dir(), "spirv_val_{key}.spv")
    var wrote = false
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, words)
            wrote = true
        }
    }
    if (!wrote) {
        remove_result(path)
        return SpirvValResult(ran = true, ok = false, msg = "write failed: {path}")
    }
    var out : string
    let rc = run_and_capture([tool.exe, "--target-env", target_env, path], out, 30.0)
    remove_result(path)
    if (rc == 0) {
        record_check_passed("spirv-val", key)
    }
    return SpirvValResult(ran = true, ok = rc == 0, msg = out)
}

// ===== opcode census: the EXACT set generate_spirv emits for the Phase-1 square =====
// Gate B (stronger than LCOV): a meta-test asserts the emitted set equals this declared set in
// BOTH directions — catches an opcode emitted but never asserted, and a declared opcode that
// silently stopped being emitted.
def public phase1_emitter_opcodes : table<uint> {
    var s : table<uint>
    for (op in [
        SpvOp.Capability, SpvOp.MemoryModel, SpvOp.EntryPoint, SpvOp.ExecutionMode,
        SpvOp.Decorate, SpvOp.MemberDecorate,
        SpvOp.TypeInt, SpvOp.TypeVector, SpvOp.TypeVoid, SpvOp.TypeFunction,
        SpvOp.TypeRuntimeArray, SpvOp.TypeStruct, SpvOp.TypePointer,
        SpvOp.Constant, SpvOp.Variable,
        SpvOp.Function, SpvOp.Label, SpvOp.AccessChain, SpvOp.Load, SpvOp.IMul, SpvOp.Store,
        SpvOp.Return, SpvOp.FunctionEnd
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// The EXACT set generate_spirv emits across ALL Phase-2 fixtures (square + arith + control + loops).
// The census meta-test unions opcode_set over every fixture and asserts equality with this set in
// BOTH directions — so a newly-emitted-but-unasserted opcode, or a declared opcode that stopped
// firing, fails the gate. Phase-1 set + the Phase-2 additions:
def public phase2_emitter_opcodes : table<uint> {
    var s <- phase1_emitter_opcodes()
    for (op in [
        // types newly needed by Phase 2
        SpvOp.TypeBool, SpvOp.TypeFloat,
        // arithmetic breadth
        SpvOp.IAdd, SpvOp.ISub, SpvOp.UDiv, SpvOp.UMod, SpvOp.SDiv, SpvOp.SRem, SpvOp.SNegate, SpvOp.Not,
        SpvOp.FAdd, SpvOp.FSub, SpvOp.FMul, SpvOp.FDiv, SpvOp.FRem, SpvOp.FMod, SpvOp.FNegate,   // FMod: the precise fixture's mod()
        // comparisons (only the flavors the fixtures actually exercise)
        SpvOp.IEqual, SpvOp.INotEqual, SpvOp.UGreaterThan, SpvOp.ULessThan,
        SpvOp.SGreaterThan, SpvOp.SLessThan, SpvOp.SGreaterThanEqual, SpvOp.SLessThanEqual,
        SpvOp.FOrdEqual, SpvOp.FOrdNotEqual, SpvOp.FOrdGreaterThan, SpvOp.FOrdLessThan,
        SpvOp.FOrdGreaterThanEqual, SpvOp.FOrdLessThanEqual,
        // logical
        SpvOp.LogicalAnd, SpvOp.LogicalOr, SpvOp.LogicalNot,
        // structured control flow
        SpvOp.SelectionMerge, SpvOp.BranchConditional, SpvOp.Branch, SpvOp.LoopMerge
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-3 adds vertex/fragment: stage I/O + rasterizer builtins reuse Decorate/Variable/EntryPoint/
// ExecutionMode (already declared), so the only NEW opcodes are vector construction, dot, and the
// GLSL.std.450 ext-inst pair. Phase-2 set + these:
def public phase3_emitter_opcodes : table<uint> {
    var s <- phase2_emitter_opcodes()
    for (op in [
        SpvOp.CompositeConstruct,           // vector constructors float4(...)/float3(...)
        SpvOp.Dot,                          // dot(a, b)
        SpvOp.ExtInstImport, SpvOp.ExtInst  // GLSL.std.450 math (sqrt/clamp/...)
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Const arrays + dynamic indexing add OpTypeArray + OpConstantComposite (the array/vector constants).
// Phase-3 set + these:
def public const_array_emitter_opcodes : table<uint> {
    var s <- phase3_emitter_opcodes()
    for (op in [SpvOp.TypeArray, SpvOp.ConstantComposite]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-4a UBOs add NO new opcodes: @uniform member access is OpAccessChain/OpLoad over a Block-
// decorated OpTypeStruct, all already in the set (Uniform storage + DescriptorSet/Binding are
// operands, not opcodes). The declared set is unchanged — the UBO fixture must still stay within it.
def public phase4a_emitter_opcodes : table<uint> => <- const_array_emitter_opcodes()

// Phase-4b adds matrices + matrix/vector arithmetic + local-value swizzles. Phase-4a set + these:
def public phase4b_emitter_opcodes : table<uint> {
    var s <- phase4a_emitter_opcodes()
    for (op in [
        SpvOp.TypeMatrix,                                   // float4x4 -> OpTypeMatrix
        SpvOp.MatrixTimesMatrix, SpvOp.MatrixTimesVector,   // proj*view, mvp*world
        SpvOp.VectorTimesScalar,                            // clip * 0.5
        SpvOp.VectorShuffle, SpvOp.CompositeExtract         // clip.xy / clip.w (local swizzle)
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-4c push constants add NO new opcodes: a @push_constant block is the same Block-decorated
// OpTypeStruct read via OpAccessChain/OpLoad — only the storage class (PushConstant) differs, and
// that is an operand, not an opcode. The declared set is unchanged.
def public phase4c_emitter_opcodes : table<uint> => <- phase4b_emitter_opcodes()

// Phase-4d combined image samplers add the image type pair + the sample op. Phase-4c set + these:
def public phase4d_emitter_opcodes : table<uint> {
    var s <- phase4c_emitter_opcodes()
    for (op in [
        SpvOp.TypeImage, SpvOp.TypeSampledImage,    // sampler2D -> OpTypeImage + OpTypeSampledImage
        SpvOp.ImageSampleImplicitLod                // texture(tex, uv)
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-7.1 adds scalar conversions + storage images. Phase-4d set + these:
def public phase7a_emitter_opcodes : table<uint> {
    var s <- phase4d_emitter_opcodes()
    for (op in [
        // scalar conversions
        SpvOp.ConvertSToF, SpvOp.ConvertUToF, SpvOp.ConvertFToS, SpvOp.ConvertFToU, SpvOp.Bitcast,
        // storage image read/write (OpTypeImage already declared by Phase-4d samplers)
        SpvOp.ImageRead, SpvOp.ImageWrite
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-7.2 adds explicit-LOD sampling + texel fetch. Phase-7.1 set + these:
def public phase7b_emitter_opcodes : table<uint> {
    var s <- phase7a_emitter_opcodes()
    for (op in [
        SpvOp.ImageSampleExplicitLod,   // textureLod(s, uv, lod)
        SpvOp.Image, SpvOp.ImageFetch   // texelFetch(s, coord, lod)
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-7.3 (sampler3D / samplerCube / sampler2DArray) adds NO new opcodes -- only different
// OpTypeImage Dim/Arrayed operands. The declared set is unchanged; the dims fixture must stay within it.
def public phase7c_emitter_opcodes : table<uint> => <- phase7b_emitter_opcodes()

// Phase-7.4 separate image + sampler adds the standalone sampler type + the call-site combine. 7.3 + these:
def public phase7d_emitter_opcodes : table<uint> {
    var s <- phase7c_emitter_opcodes()
    for (op in [
        SpvOp.TypeSampler,      // a standalone sampler global
        SpvOp.SampledImage      // sampleTexture combines image + sampler at the call
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-8.1 adds the ternary -> OpSelect (the bvecN splat reuses OpCompositeConstruct, already declared
// by Phase 3). Phase-8.2 (vector arithmetic + folded const-vector operands) and Phase-8.3 (broader
// GLSL.std.450 math, all via the already-declared OpExtInst) add NO new opcodes. So the Phase-8 declared
// set is 7.4 + OpSelect. 7.4 set + this:
def public phase8_emitter_opcodes : table<uint> {
    var s <- phase7d_emitter_opcodes()
    s |> insert(uint(SpvOp.Select))     // cond ? a : b
    return <- s
}

// Phase-10.1 SSBO std430 vector/struct elements add NO new opcodes: a vector element is the same
// OpTypeRuntimeArray (different ArrayStride operand); a struct element is an extra OpTypeStruct
// (non-Block) read via a chained OpAccessChain/OpLoad — all already declared. The set is unchanged;
// the new fixtures must still stay within it.
def public phase10_1_emitter_opcodes : table<uint> => <- phase8_emitter_opcodes()

// Phase-10.2 multi-component global swizzle adds NO new opcodes: it routes a bare global through the
// existing load + OpVectorShuffle / OpCompositeExtract path (both declared by Phase 4b). The set is
// unchanged; the gswizzle fixture must still stay within it.
def public phase10_2_emitter_opcodes : table<uint> => <- phase10_1_emitter_opcodes()

// Phase-10.3 fragment realism adds five opcodes: OpKill (discard), OpDPdx/OpDPdy/OpFwidth (derivatives),
// and OpImageQuerySizeLod (textureSize). gl_FragDepth reuses the existing builtin Variable/Decorate path
// (DepthReplacing is an ExecutionMode operand, not an opcode), and OpImage was declared by Phase-7.2
// texelFetch. Phase-10.2 set + these:
def public phase10_3_emitter_opcodes : table<uint> {
    var s <- phase10_2_emitter_opcodes()
    for (op in [
        SpvOp.Kill,                         // discard()
        SpvOp.DPdx, SpvOp.DPdy, SpvOp.Fwidth,   // dFdx/dFdy/fwidth
        SpvOp.ImageQuerySizeLod             // textureSize(s, lod)
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-10.4 depth-compare sampling adds one opcode: OpImageSampleDrefImplicitLod (textureCompare on a
// sampler2DShadow). The Depth=1 image flag is an OpTypeImage operand and the comparison_sampler kind is
// reflection-only — neither is a new opcode. Phase-10.3 set + this:
def public phase10_4_emitter_opcodes : table<uint> {
    var s <- phase10_3_emitter_opcodes()
    s |> insert(uint(SpvOp.ImageSampleDrefImplicitLod))
    return <- s
}

// Phase-10.5 compute tier adds twelve opcodes: the two barriers (OpControlBarrier / OpMemoryBarrier)
// and the atomic family (IAdd, signed+unsigned Min/Max, And/Or/Xor, Exchange, CompareExchange). The
// @workgroup shared global reuses the existing OpVariable / OpTypeArray / OpAccessChain path (a
// Workgroup storage class, not a new opcode). Phase-10.4 set + these:
def public phase10_5_emitter_opcodes : table<uint> {
    var s <- phase10_4_emitter_opcodes()
    for (op in [
        SpvOp.ControlBarrier, SpvOp.MemoryBarrier,                  // barrier() / memoryBarrierShared()
        SpvOp.AtomicIAdd,                                           // atomicAdd
        SpvOp.AtomicSMin, SpvOp.AtomicUMin,                         // atomicMin (int / uint)
        SpvOp.AtomicSMax, SpvOp.AtomicUMax,                         // atomicMax (int / uint)
        SpvOp.AtomicAnd, SpvOp.AtomicOr, SpvOp.AtomicXor,           // atomicAnd / atomicOr / atomicXor
        SpvOp.AtomicExchange, SpvOp.AtomicCompareExchange           // atomicExchange / atomicCompSwap
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// Phase-10.6 adds the storage-image size query (imageSize -> OpImageQuerySize, the no-LOD sibling of
// Phase-10.3's OpImageQuerySizeLod). Module-scope shader constants add NO new opcodes: a folded `let`
// global resolves straight to its already-declared OpConstant/OpConstantComposite. Phase-10.5 set + this:
def public phase10_6_emitter_opcodes : table<uint> {
    var s <- phase10_5_emitter_opcodes()
    s |> insert(uint(SpvOp.ImageQuerySize))     // imageSize(img)
    return <- s
}

// Phase-11 user-defined shader functions add three opcodes: OpFunctionCall (the call), OpFunctionParameter
// (each parameter of an emitted helper), and OpReturnValue (a value return; void helpers keep OpReturn,
// already declared). OpFunction / OpLabel / OpFunctionEnd were declared back in Phase 1. Phase-10.6 + these:
def public phase11_fn_emitter_opcodes : table<uint> {
    var s <- phase10_6_emitter_opcodes()
    //! CopyLogical: the spdirect fixture's direct decode call
    for (op in [SpvOp.FunctionCall, SpvOp.FunctionParameter, SpvOp.ReturnValue, SpvOp.CopyLogical]) {
        s |> insert(uint(op))
    }
    return <- s
}

// PR-B (bindless prereq: nonuniformEXT + NonUniform decoration) adds two opcodes: OpExtension (the
// SPV_EXT_descriptor_indexing declaration; the first non-cap module-prologue extension we emit) and
// OpCopyObject (the fresh-id alias the marker decorates so NonUniform doesn't leak onto every other
// consumer of the same input SSA value). NonUniform itself rides on the existing OpDecorate.
def public bindless_nu_emitter_opcodes : table<uint> {
    var s <- phase11_fn_emitter_opcodes()
    for (op in [SpvOp.Extension, SpvOp.CopyObject]) {
        s |> insert(uint(op))
    }
    return <- s
}

// ===== PR-D minimal mesh + task fixtures (VK_EXT_mesh_shader scaffolding) =====
// PR-D ships just enough to land the cap + extension + execution-model + execution-modes per stage
// and the two prologue intrinsics (SetMeshOutputsEXT / EmitMeshTasksEXT). The actual per-vertex /
// per-primitive output array surface arrives in PR-E together with the array-of-builtin classifier
// and annotation args for OutputVertices / OutputPrimitivesEXT / output_topology. PR-D hardcodes
// the counts at 64 + triangles topology — enough for a 0-vertex / 0-primitive mesh shader to
// spirv-val cleanly. SetMeshOutputsEXT(0u, 0u) lets the mesh fixture produce ZERO geometry but stay
// valid; EmitMeshTasksEXT(1u, 1u, 1u) dispatches one downstream mesh workgroup (the minimum that
// exercises the terminator semantics).

[mesh_shader(local_size_x=1, name="mesh_empty_spv"), marker(no_coverage)]
def mesh_empty {
    SetMeshOutputsEXT(0u, 0u)            // mesh-shader prologue — required before any output access
}

[task_shader(local_size_x=1, name="task_empty_spv"), marker(no_coverage)]
def task_empty {
    EmitMeshTasksEXT(1u, 1u, 1u)         // dispatch one mesh workgroup + terminate THIS task workgroup
}

def public mesh_empty_words : array<uint> => clone_to_move(mesh_empty_spv)

def public task_empty_words : array<uint> => clone_to_move(task_empty_spv)

// ===== PR-E mesh output configuration fixtures (max_vertices / max_primitives / output_topology) =====
// The [mesh_shader] output args drive the OutputVertices / OutputPrimitivesEXT counts and the topology
// execution mode (the PR-D fixtures above take the 64 / 64 / triangles defaults). mesh_lines exercises
// non-default counts (96 / 32) + OutputLinesEXT; mesh_points exercises OutputPoints (48 / 16). The body
// stays the zero-output prologue so both spirv-val cleanly. No NEW opcodes — the topology / counts are
// OpExecutionMode operands, so the declared census set is unchanged.
[mesh_shader(local_size_x=1, max_vertices=96, max_primitives=32, output_topology="lines", name="mesh_lines_spv"), marker(no_coverage)]
def mesh_lines {
    SetMeshOutputsEXT(0u, 0u)
}

[mesh_shader(local_size_x=1, max_vertices=48, max_primitives=16, output_topology="points", name="mesh_points_spv"), marker(no_coverage)]
def mesh_points {
    SetMeshOutputsEXT(0u, 0u)
}

def public mesh_lines_words : array<uint> => clone_to_move(mesh_lines_spv)

def public mesh_points_words : array<uint> => clone_to_move(mesh_points_spv)

// ===== PR-E2 per-vertex / per-primitive output arrays (the array-of-builtin classifier) =====
// mesh_tri emits ONE triangle: three per-vertex gl_Position writes through gl_MeshVerticesEXT[i] (an
// Output array of a Block { vec4 } whose member 0 is BuiltIn Position) + one per-primitive connectivity
// write through gl_PrimitiveTriangleIndicesEXT[i] (an Output uvec3 array, BuiltIn-decorated). This is
// the first array-of-builtin / Block-of-builtin path in classify_global; the two-level access chain
// (array index, then member 0 for the vertex block) is the new ground. No NEW opcodes — TypeStruct /
// TypeArray / Decorate / MemberDecorate / AccessChain / Store are all already declared — so the census
// set is unchanged. spirv-val (vulkan1.3) proves the per-vertex Block + index-array shape is valid.
[mesh_shader(local_size_x=1, max_vertices=3, max_primitives=1, name="mesh_tri_spv"), marker(no_coverage)]
def mesh_tri {
    SetMeshOutputsEXT(3u, 1u)                                          // 3 vertices, 1 primitive
    gl_MeshVerticesEXT[0].gl_Position = float4(-0.5, -0.5, 0.0, 1.0)   // per-vertex Block member 0 (Position)
    gl_MeshVerticesEXT[1].gl_Position = float4(0.5, -0.5, 0.0, 1.0)
    gl_MeshVerticesEXT[2].gl_Position = float4(0.0, 0.5, 0.0, 1.0)
    gl_PrimitiveTriangleIndicesEXT[0] = uint3(0u, 1u, 2u)             // per-primitive triangle connectivity
}

def public mesh_tri_words : array<uint> => clone_to_move(mesh_tri_spv)

// ===== mesh shader reading a UBO: SPIR-V >= 1.4 requires EVERY global the entry point references in
// the OpEntryPoint interface -- not only Input/Output but also the Uniform/Block descriptor. A mesh
// shader that read a @uniform used to emit the UBO variable yet omit it from the interface -> invalid
// blob (the first mesh-shader-with-a-descriptor, surfaced by the teapot tutorial). No NEW opcodes
// (Uniform variable + AccessChain + Load are already declared by ubo_frag); the guard is the interface
// count + spirv-val. =====
struct MeshScale {
    s : float4
}
var @uniform @binding = 0 mesh_ubo_u : MeshScale
var @out @location = 0 mu_col : array<float3>
[mesh_shader(local_size_x=1, max_vertices=3, max_primitives=1, name="mesh_ubo_spv"), marker(no_coverage)]
def mesh_ubo {
    SetMeshOutputsEXT(3u, 1u)
    let k = mesh_ubo_u.s.x
    gl_MeshVerticesEXT[0].gl_Position = float4(k, 0.0, 0.0, 1.0)
    gl_MeshVerticesEXT[1].gl_Position = float4(0.0, k, 0.0, 1.0)
    gl_MeshVerticesEXT[2].gl_Position = float4(0.0, 0.0, k, 1.0)
    mu_col[0] = mesh_ubo_u.s.xyz
    mu_col[1] = mesh_ubo_u.s.xyz
    mu_col[2] = mesh_ubo_u.s.xyz
    gl_PrimitiveTriangleIndicesEXT[0] = uint3(0u, 1u, 2u)
}

def public mesh_ubo_words : array<uint> => clone_to_move(mesh_ubo_spv)

// ===== PR-F mesh user + per-primitive-builtin outputs (the three Tutorial-13 color rails) =====
// mesh_outs writes all three mesh->fragment color paths: a per-vertex @out varying (mo_vcolor[i],
// smooth/interpolated), a @per_primitive @out user output (mo_pcolor[i], flat, PerPrimitiveEXT-decorated
// on the variable), and the per-primitive builtin gl_MeshPrimitivesEXT[i].gl_PrimitiveID (a Block whose
// member 0 is BuiltIn PrimitiveId + PerPrimitiveEXT). prim_frag reads that id back as a fragment Input
// builtin (MeshShadingEXT cap -> SPIR-V 1.4, Flat-decorated since it is an int input). No NEW opcodes --
// Output arrays + Block + Decorate / MemberDecorate / AccessChain / Store are all already declared.
var @out @location = 0 mo_vcolor : array<float3>                 // per-vertex varying (smooth)
var @per_primitive @out @location = 1 mo_pcolor : array<float3>  // per-primitive (flat, PerPrimitiveEXT)
var @out @location = 2 mo_id : array<int>                       // per-vertex int varying -> auto-Flat
[mesh_shader(local_size_x=1, max_vertices=3, max_primitives=1, name="mesh_outs_spv"), marker(no_coverage)]
def mesh_outs {
    SetMeshOutputsEXT(3u, 1u)
    gl_MeshVerticesEXT[0].gl_Position = float4(-0.5, -0.5, 0.0, 1.0)
    gl_MeshVerticesEXT[1].gl_Position = float4(0.5, -0.5, 0.0, 1.0)
    gl_MeshVerticesEXT[2].gl_Position = float4(0.0, 0.5, 0.0, 1.0)
    gl_PrimitiveTriangleIndicesEXT[0] = uint3(0u, 1u, 2u)
    mo_vcolor[0] = float3(1.0, 0.0, 0.0)                         // per-vertex smooth color
    mo_vcolor[1] = float3(0.0, 1.0, 0.0)
    mo_vcolor[2] = float3(0.0, 0.0, 1.0)
    mo_pcolor[0] = float3(1.0, 1.0, 0.0)                         // per-primitive flat color
    mo_id[0] = 0; mo_id[1] = 1; mo_id[2] = 2                     // per-vertex int (must be Flat)
    gl_MeshPrimitivesEXT[0].gl_PrimitiveID = 7                   // per-primitive builtin id
}

def public mesh_outs_words : array<uint> => clone_to_move(mesh_outs_spv)

var @out @location = 0 pf_color : float4
[fragment_shader(name="prim_frag_spv"), marker(no_coverage)]
def prim_frag {
    let id = float(gl_PrimitiveID)                              // read the per-primitive id (Flat int Input)
    pf_color = float4(id * 0.1, 0.0, 0.0, 1.0)
}

def public prim_frag_words : array<uint> => clone_to_move(prim_frag_spv)

// pp_frag reads a @per_primitive @in varying WITHOUT gl_PrimitiveID: the PerPrimitiveEXT decoration
// alone must still pull in the MeshShadingEXT capability (-> SPIR-V 1.4), or the blob is invalid.
var @per_primitive @in @location = 1 pp_in : float3
var @out @location = 0 pp_out : float4
[fragment_shader(name="pp_frag_spv"), marker(no_coverage)]
def pp_frag {
    pp_out = float4(pp_in, 1.0)
}

def public pp_frag_words : array<uint> => clone_to_move(pp_frag_spv)

// ===== PR-G task -> mesh payload (TaskPayloadWorkgroupEXT) =====
// The cluster-cull task half of a meshlet pipeline. The task workgroup decides which meshlets survive
// (a count + a survivor-index list) plus a shared per-cluster tint, writes them into a @task_payload
// struct, and EmitMeshTasksEXT dispatches `count` mesh workgroups -- the payload variable id rides
// along as EmitMeshTasksEXT's optional 4th operand (the 3-operand form when there is no payload). The
// mesh shader declares the SAME struct (a separate global -- each shader is its own SPIR-V module;
// Vulkan matches them by layout, not name) and reads its slice indexed by gl_LocalInvocationIndex, a
// workgroup-grid builtin now valid in the mesh stage. The payload is a PLAIN logical struct:
// TaskPayloadWorkgroupEXT storage (5402), NO Block / Offset / ArrayStride -- scalar / vector / fixed-array
// members all lower via emit_type. No NEW opcodes: TypeStruct / Variable / AccessChain / Store / Load are
// already declared and EmitMeshTasksEXT entered the census in PR-D, so the declared census set is unchanged.
struct MeshletPayload {
    count      : uint           // surviving meshlet count -- drives the mesh dispatch (EmitMeshTasksEXT x)
    base_color : float3         // shared per-cluster tint (a vector payload field)
    survivors  : uint[8]        // surviving meshlet indices (the fixed-array survivor list)
}

var @task_payload mp_task : MeshletPayload
[task_shader(local_size_x=1, name="task_payload_spv"), marker(no_coverage)]
def task_payload {
    mp_task.count = 3u                          // scalar payload write
    mp_task.base_color = float3(0.2, 0.4, 0.8)  // vector payload write
    mp_task.survivors[0] = 5u                   // fixed-array payload writes
    mp_task.survivors[1] = 9u
    mp_task.survivors[2] = 14u
    EmitMeshTasksEXT(mp_task.count, 1u, 1u)     // dispatch `count` mesh workgroups + carry the payload id
}

var @task_payload mp_mesh : MeshletPayload
[mesh_shader(local_size_x=1, max_vertices=3, max_primitives=1, name="mesh_payload_spv"), marker(no_coverage)]
def mesh_payload {
    SetMeshOutputsEXT(3u, 1u)
    let slot = gl_LocalInvocationIndex          // workgroup-grid builtin -- now valid in the mesh stage
    let meshlet = mp_mesh.survivors[slot]       // read the payload survivor list, indexed by the builtin
    let tint = mp_mesh.base_color               // read the payload vector
    let n = mp_mesh.count                       // read the payload scalar
    gl_MeshVerticesEXT[0].gl_Position = float4(float(meshlet) * 0.1, float(n) * 0.1, tint.x, 1.0)
    gl_MeshVerticesEXT[1].gl_Position = float4(0.5, -0.5, tint.y, 1.0)
    gl_MeshVerticesEXT[2].gl_Position = float4(0.0, 0.5, tint.z, 1.0)
    gl_PrimitiveTriangleIndicesEXT[0] = uint3(0u, 1u, 2u)
}

def public task_payload_words : array<uint> => clone_to_move(task_payload_spv)

def public mesh_payload_words : array<uint> => clone_to_move(mesh_payload_spv)

// ===== mesh / task stages with @workgroup memory + barrier() =====
// Mesh and task workgroups are dispatched like compute (LocalSize),
// so shared memory and the workgroup barrier are legal there.
// mesh_shared: each invocation computes one vertex value once, the
// barrier publishes it, then every invocation reads a neighbour's.
// task_shared: invocations publish their index, the barrier syncs,
// and the last slot drives the mesh dispatch.
var @workgroup msh_val : float[4]
[mesh_shader(local_size_x=4, max_vertices=4, max_primitives=2, name="mesh_shared_spv"),
    marker(no_coverage)]
def mesh_shared {
    SetMeshOutputsEXT(4u, 2u)
    let t = int(gl_LocalInvocationIndex)
    msh_val[t] = float(t) * 0.25
    barrier()
    gl_MeshVerticesEXT[t].gl_Position = float4(msh_val[(t + 1) % 4], msh_val[t], 0.0, 1.0)
    if (t < 2) {
        gl_PrimitiveTriangleIndicesEXT[t] = uint3(uint(t), uint(t + 1), uint(t + 2))
    }
}

var @workgroup tsh_val : uint[4]
[task_shader(local_size_x=4, name="task_shared_spv"), marker(no_coverage)]
def task_shared {
    let t = gl_LocalInvocationIndex
    tsh_val[t] = t
    barrier()
    EmitMeshTasksEXT(tsh_val[3], 1u, 1u)
}

def public mesh_shared_words : array<uint> => clone_to_move(mesh_shared_spv)

def public task_shared_words : array<uint> => clone_to_move(task_shared_spv)

// PR-D mesh + task scaffolding adds two opcodes: OpSetMeshOutputsEXT (the mesh prologue) and
// OpEmitMeshTasksEXT (the task terminator). The MeshShadingEXT capability + the SPV_EXT_mesh_shader
// extension ride on the already-declared OpCapability / OpExtension; OutputVertices /
// OutputPrimitivesEXT / OutputTrianglesEXT / LocalSize all ride on the already-declared
// OpExecutionMode.
def public mesh_stage_emitter_opcodes : table<uint> {
    var s <- bindless_nu_emitter_opcodes()
    for (op in [SpvOp.SetMeshOutputsEXT, SpvOp.EmitMeshTasksEXT]) {
        s |> insert(uint(op))
    }
    return <- s
}

// ===== ray-tracing stage fixtures (VK_KHR_ray_tracing_pipeline) =====
// The RT-pipeline minimum: raygen traces a ray into the TLAS carrying a @ray_payload; miss writes the
// @incoming_ray_payload from the world-ray direction; closest-hit reads the triangle @hit_attribute +
// the hit-state builtins, traces a second (shadow-style) ray with its OWN @ray_payload at @location=1
// -- the multi-payload case that forces the payload-by-argument traceRayEXT surface -- and writes the
// incoming payload. All three share the rt_tlas descriptor (classified independently per blob).

var @set = 0 @binding = 0 rt_tlas : accelerationStructureEXT
var @ray_payload rt_payload : float3

[raygen_shader(name="rt_raygen_spv"), marker(no_coverage)]
def rt_raygen {
    let px = float(gl_LaunchIDEXT.x)
    let sx = float(gl_LaunchSizeEXT.x)
    rt_payload = float3(0.0, 0.0, 0.0)
    traceRayEXT(rt_tlas, 0x01u, 0xFFu, 0u, 0u, 0u,
        float3(px / sx, 0.0, -1.0), 0.001, float3(0.0, 0.0, 1.0), 100.0, rt_payload)
}

var @incoming_ray_payload rt_miss_prd : float3

[miss_shader(name="rt_miss_spv"), marker(no_coverage)]
def rt_miss {
    rt_miss_prd = float3(0.2, 0.3, 0.7) * (0.5 + 0.5 * gl_WorldRayDirectionEXT.y)
}

var @incoming_ray_payload rt_chit_prd : float3
var @hit_attribute rt_bary : float2
var @ray_payload @location = 1 rt_shadow : float3

[closest_hit_shader(name="rt_chit_spv"), marker(no_coverage)]
def rt_chit {
    let w = 1.0 - rt_bary.x - rt_bary.y
    // shadow-style secondary ray from the hit point: terminate-on-first-hit + skip-closest-hit
    // (0x04 | 0x08 + opaque 0x01), miss index 1; the miss shader flips the "lit" payload
    rt_shadow = float3(0.0, 0.0, 0.0)
    traceRayEXT(rt_tlas, 0x0Du, 0xFFu, 0u, 0u, 1u,
        gl_WorldRayOriginEXT + gl_WorldRayDirectionEXT * gl_HitTEXT, 0.001,
        float3(0.0, 1.0, 0.0), 100.0, rt_shadow)
    let ids = float(gl_PrimitiveID + gl_InstanceCustomIndexEXT)
    rt_chit_prd = float3(w, rt_bary.x, rt_bary.y) * (rt_shadow.x + ids * 0.0)
}

def public rt_raygen_words : array<uint> => clone_to_move(rt_raygen_spv)

def public rt_miss_words : array<uint> => clone_to_move(rt_miss_spv)

def public rt_chit_words : array<uint> => clone_to_move(rt_chit_spv)

def public rt_raygen_reflect_words : array<uint> => clone_to_move(rt_raygen_spv_reflect)

struct RtPoolPush {
    slot : uint
}

var @push_constant rt_pool_push : RtPoolPush
var @set = 0 @binding = 1 rt_tlas_pool : array<accelerationStructureEXT>

[raygen_shader(name="rt_raygen_pool_spv"), marker(no_coverage)]
def rt_raygen_pool {
    rt_payload = float3(0.0, 0.0, 0.0)
    traceRayEXT(rt_tlas_pool[rt_pool_push.slot], 0x01u, 0xFFu, 0u, 0u, 0u,
        float3(0.0, 0.0, -1.0), 0.001, float3(0.0, 0.0, 1.0), 100.0, rt_payload)
}

def public rt_raygen_pool_words : array<uint> => clone_to_move(rt_raygen_pool_spv)

def public rt_raygen_pool_reflect_words : array<uint> => clone_to_move(rt_raygen_pool_spv_reflect)

// The RT stages add two opcodes: OpTypeAccelerationStructureKHR (the TLAS descriptor type) and
// OpTraceRayKHR. The RayTracingKHR capability + the SPV_KHR_ray_tracing extension ride on the
// already-declared OpCapability / OpExtension; the RT storage classes ride on OpTypePointer /
// OpVariable operands.
def public rt_stage_emitter_opcodes : table<uint> {
    var s <- mesh_stage_emitter_opcodes()
    for (op in [SpvOp.TypeAccelerationStructureKHR, SpvOp.TraceRayKHR]) {
        s |> insert(uint(op))
    }
    return <- s
}

// ===== 16/8-bit lattice: width converts (half<->float FConvert, short<-int SConvert,
// ushort<-uint UConvert) — the only genuinely new opcodes of the lattice arc (fp16
// arithmetic reuses FAdd/FMul/...; the Float16/Int16/Int8 capabilities are pulled by
// the type factories and don't enter the opcode census). =====
def public lattice_emitter_opcodes : table<uint> {
    var s <- rt_stage_emitter_opcodes()
    for (op in [SpvOp.FConvert, SpvOp.SConvert, SpvOp.UConvert]) {
        s |> insert(uint(op))
    }
    return <- s
}

var @ssbo @binding = 0 lat_data : array<float>

[compute_shader(local_size_x=64, name="lattice_spv"), marker(no_coverage)]
def lattice_kernel {
    let gi = gl_GlobalInvocationID.x
    var h = half4(1h, 2h, 3h, 4h)                // const composite (f16 lanes)
    let s = half4(lat_data[gi])                   // splat-with-convert: FConvert f32->f16 + construct
    h = h * s                                     // FMul on f16 lanes
    h = h + half4(0.25h)                          // FAdd on f16 lanes
    let n = short4(-3, 7, 100, -100)              // per-lane SConvert i32->i16 (runtime shape)
    let un = ushort2(1u, 65535u)                  // per-lane UConvert u32->u16
    let w = int4(n)                               // widen SConvert i16->i32
    let uw = uint2(un)                            // widen UConvert u16->u32
    let f = float4(h)                             // FConvert f16->f32
    lat_data[gi] = f.x + f.w + float(w.y) + float(uw.x) + float(1.5h)
}

def public lattice_words : array<uint> => clone_to_move(lattice_spv)

// ===== subgroup ops: the GroupNonUniform reduce family (8 opcodes — IAdd serves both int
// classes), shuffle-xor, broadcast-first, elect, + the four subgroup builtins. The
// GroupNonUniform* capabilities ride the declared OpCapability. =====
def public subgroup_emitter_opcodes : table<uint> {
    var s <- lattice_emitter_opcodes()
    for (op in [
        SpvOp.GroupNonUniformIAdd, SpvOp.GroupNonUniformFAdd,
        SpvOp.GroupNonUniformSMin, SpvOp.GroupNonUniformUMin, SpvOp.GroupNonUniformFMin,
        SpvOp.GroupNonUniformSMax, SpvOp.GroupNonUniformUMax, SpvOp.GroupNonUniformFMax,
        SpvOp.GroupNonUniformShuffleXor, SpvOp.GroupNonUniformBroadcastFirst, SpvOp.GroupNonUniformElect
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

var @ssbo @binding = 0 sg_f : array<float>
var @ssbo @binding = 1 sg_u : array<uint>
var @ssbo @binding = 2 sg_i : array<int>

[compute_shader(local_size_x=64, name="subgroup_spv"), marker(no_coverage)]
def subgroup_kernel {
    let gi = gl_GlobalInvocationID.x
    let fs = subgroupAdd(sg_f[gi]) + subgroupMin(sg_f[gi]) + subgroupMax(sg_f[gi])
    let us = (subgroupAdd(sg_u[gi]) + subgroupMin(sg_u[gi]) + subgroupMax(sg_u[gi])
        + subgroupShuffleXor(sg_u[gi], 2u) + subgroupBroadcastFirst(sg_u[gi]))
    let si = (subgroupAdd(sg_i[gi]) + subgroupMin(sg_i[gi]) + subgroupMax(sg_i[gi])
        + subgroupShuffleXor(sg_i[gi], 4u) + subgroupBroadcastFirst(sg_i[gi]))
    let bf = subgroupBroadcastFirst(sg_f[gi]) + subgroupShuffleXor(sg_f[gi], 1u)
    let lane = gl_SubgroupSize + gl_SubgroupInvocationID + gl_NumSubgroups
    if (subgroupElect()) {
        sg_f[gl_SubgroupID] = fs + bf + float(us + uint(si)) + float(lane)
    }
}

def public subgroup_words : array<uint> => clone_to_move(subgroup_spv)

// ===== spec constants: @constant_id scalars (uint / int / float / both bool defaults — the census
// needs SpecConstantTrue AND SpecConstantFalse) + a local_size_x_id workgroup axis (per-axis
// OpSpecConstant folded into an OpSpecConstantComposite decorated BuiltIn WorkgroupSize). The
// SpecId decorations ride the declared OpDecorate. =====
def public spec_emitter_opcodes : table<uint> {
    var s <- subgroup_emitter_opcodes()
    for (op in [SpvOp.SpecConstant, SpvOp.SpecConstantTrue, SpvOp.SpecConstantFalse, SpvOp.SpecConstantComposite]) {
        s |> insert(uint(op))
    }
    return <- s
}

var @constant_id = 1 spc_scale_u : uint = 8u
var @constant_id = 2 spc_bias_i : int = -3
var @constant_id = 3 spc_gain_f : float = 1.5
var @constant_id = 4 spc_on_b : bool = true
var @constant_id = 5 spc_off_b : bool = false

var @ssbo @binding = 0 spc_data : array<float>

[compute_shader(local_size_x=64, local_size_x_id=0, name="specc_spv"), marker(no_coverage)]
def specc_kernel {
    let gi = gl_GlobalInvocationID.x
    var acc = float(spc_scale_u) * spc_gain_f + float(spc_bias_i)
    if (spc_on_b || spc_off_b) {
        acc++
    }
    spc_data[gi] = acc
}

def public specc_words : array<uint> => clone_to_move(specc_spv)

// ===== 8/16-bit SSBO storage: the llama.cpp block_q8_0 mirror (f16 scale + int8[32] quants —
// ArrayStride 34, member Offsets 0/2, qs element stride 1 under std430), a half4 element array
// (stride 8), and the unpack8/pack32 OpBitcast pack intrinsics with OpSConvert sign-extended
// widening. Zero NEW opcodes — the StorageBuffer8/16BitAccess capabilities + the
// SPV_KHR_8bit_storage extension ride the declared Capability/Extension opcodes. =====
def public storage816_emitter_opcodes : table<uint> => <- spec_emitter_opcodes()

struct BlockQ8 {
    d  : float16
    qs : int8[32]
}

var @ssbo @binding = 0 q8_blocks : array<BlockQ8>
var @ssbo @binding = 1 q8_packed : array<uint>
var @ssbo @binding = 2 q8_y : array<float>
var @ssbo @binding = 3 q8_h4 : array<half4>

[compute_shader(local_size_x=64, name="q8blk_spv"), marker(no_coverage)]
def q8blk_kernel {
    let gi = gl_GlobalInvocationID.x
    var acc = 0.0
    var i = 0u
    while (i < 32u) {
        acc += float(int(q8_blocks[gi].qs[i]))
        i++
    }
    let b4 = unpack8(int(q8_packed[gi]))
    let w = int4(b4)
    let hp = q8_h4[gi]
    q8_y[gi] = (acc * float(q8_blocks[gi].d) + float(w.x + w.y + w.z + w.w)
        + float(hp.x) + float(pack32(b4)))
}

def public q8blk_words : array<uint> => clone_to_move(q8blk_spv)

// ===== the 8/16-bit STORE half: narrowing casts (OpSConvert/OpUConvert) and stores through
// 8/16-bit access chains — the requant-writer shapes (a quantizer writing int8 quants and an
// f16 scale directly instead of hand-packing words). Zero NEW opcodes. =====
var @ssbo @binding = 0 st_blocks : array<BlockQ8>
var @ssbo @binding = 1 st_i8 : array<int8>
var @ssbo @binding = 2 st_i16 : array<int16>
var @ssbo @binding = 3 st_u16 : array<uint16>
var @ssbo @binding = 4 st_src : array<int>

[compute_shader(local_size_x=64, name="q8store_spv"), marker(no_coverage)]
def q8store_kernel {
    let gi = gl_GlobalInvocationID.x
    let v = st_src[gi]
    st_i8[gi] = int8(v)
    st_i16[gi] = int16(v)
    st_u16[gi] = uint16(uint(v))
    st_blocks[gi].qs[int(gi & 31u)] = int8(v)
    st_blocks[gi].d = float16(0.5)
}

def public q8store_words : array<uint> => clone_to_move(q8store_spv)

// ===== unpack8 on 16-bit lanes: an int16/uint16 SSBO element bitcast to byte2/ubyte2 and a runtime
// lane select (the cm2 decode callbacks' 16-bit quant read). Zero NEW opcodes. =====
var @ssbo @binding = 0 up16_i16 : array<int16>
var @ssbo @binding = 1 up16_u16 : array<uint16>
var @ssbo @binding = 2 up16_i8 : array<int8>
var @ssbo @binding = 3 up16_u8 : array<uint8>

[compute_shader(local_size_x=64, name="unpack16_spv"), marker(no_coverage)]
def unpack16_kernel {
    let gi = gl_GlobalInvocationID.x
    up16_i8[gi] = unpack8(up16_i16[gi >> 1u])[int(gi & 1u)]
    up16_u8[gi] = unpack8(up16_u16[gi >> 1u])[int(gi & 1u)]
}

def public unpack16_words : array<uint> => clone_to_move(unpack16_spv)

// ===== spdirect: a [spirv_decode] method called DIRECTLY over a block the kernel body copied out of its plane =====
struct SpBlk {
    qs : int16[16]   // 32 int8 quants as 16-bit lanes (the q8 block shape)
}

struct SpArgs {
    n : uint
}

class SpDirectCls {
    @ssbo @binding = 0 wq : array<SpBlk>
    @ssbo @binding = 1 ws : array<float16>
    @ssbo @binding = 2 y : array<float>
    @push_constant pa : SpArgs

    [spirv_decode]
    def decode(blk : SpBlk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return ws[bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 64, name = "spdirect_spv"), marker(no_coverage)]
    def run {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.n) {
            let blk = wq[gid >> 5u]
            y[gid] = float(decode(blk, uint2(0u, gid >> 5u), uint2(0u, gid & 31u)))
        }
    }
}

def public spdirect_words : array<uint> => clone_to_move(spdirect_spv)

// ===== spelem: the same call on the plane element itself - the block argument is the SSBO element =====
class SpElemCls {
    @ssbo @binding = 0 wq : array<SpBlk>
    @ssbo @binding = 1 ws : array<float16>
    @ssbo @binding = 2 y : array<float>
    @push_constant pa : SpArgs

    [spirv_decode]
    def decode(blk : SpBlk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return ws[bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 64, name = "spelem_spv"), marker(no_coverage)]
    def run {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.n) {
            y[gid] = float(decode(wq[gid >> 5u], uint2(0u, gid >> 5u), uint2(0u, gid & 31u)))
        }
    }
}

def public spelem_words : array<uint> => clone_to_move(spelem_spv)

// ===== spelemi: the plane-element call with an int index - the index bitcasts to uint on the way in =====
class SpElemIntCls {
    @ssbo @binding = 0 wq : array<SpBlk>
    @ssbo @binding = 1 ws : array<float16>
    @ssbo @binding = 2 y : array<float>
    @push_constant pa : SpArgs

    [spirv_decode]
    def decode(blk : SpBlk; bc, cib : uint2) : float16 {
        let q = unpack8(blk.qs[int((cib.y & 30u) >> 1u)])[int(cib.y & 1u)]
        return ws[bc.y] * float16(float(int(q)))
    }

    [spirv_kernel(local_size_x = 64, name = "spelemi_spv"), marker(no_coverage)]
    def run {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.n) {
            let i = int(gid >> 5u)
            y[gid] = float(decode(wq[i], uint2(0u, gid >> 5u), uint2(0u, gid & 31u)))
        }
    }
}

def public spelemi_words : array<uint> => clone_to_move(spelemi_spv)

// ===== cooperative matrix (SPV_KHR_cooperative_matrix): an f16 x f16 -> f32 GEMM tile. Loads a 16x16 A
// (row-major) and B (column-major) from f16 SSBOs into subgroup tiles, one MulAdd into a zero-initialized
// (OpConstantNull) f32 accumulator, stores the 16x16 result column-major. Exercises
// OpTypeCooperativeMatrixKHR + CooperativeMatrix{Load,Store,MulAdd}KHR + the CooperativeMatrixKHR
// capability + SPV_KHR_cooperative_matrix extension + the SPIR-V 1.6 version floor. =====
var @ssbo @binding = 0 cm_a : array<float16>
var @ssbo @binding = 1 cm_b : array<float16>
var @ssbo @binding = 2 cm_c : array<float>

[compute_shader(local_size_x=32, name="coopmat_spv"), marker(no_coverage)]
def coopmat_kernel {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f32_16x16
    coopmatLoad(a, cm_a, 0, 16, 0)   // A: 16x16 row-major, stride 16
    coopmatLoad(b, cm_b, 0, 16, 1)   // B: 16x16 column-major, stride 16
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, cm_c, 0, 16, 1)   // C: 16x16 column-major, stride 16
}

def public coopmat_words : array<uint> => clone_to_move(coopmat_spv)

// ===== cooperative matrix INT8 path (SPV_KHR_cooperative_matrix): the native s8 x s8 -> s32 tile
// (16x16x32 — the Q8-weight path, no dequant). A is 16x32 (row-major) and B is 32x16 (column-major),
// both int8 SSBOs; an s32 accumulator (16x16). The integer MulAdd carries a CooperativeMatrixOperands
// mask declaring A/B/C/Result signed (0xF). Reuses the four coopmat opcodes + the StorageBuffer8BitAccess
// capability (from the 8/16-bit storage wave) — no NEW opcodes over the f16 coopmat fixture. =====
var @ssbo @binding = 0 cmi_a : array<int8>
var @ssbo @binding = 1 cmi_b : array<int8>
var @ssbo @binding = 2 cmi_c : array<int>

[compute_shader(local_size_x=32, name="coopmat_i8_spv"), marker(no_coverage)]
def coopmat_i8_kernel {
    var a : coopmatA_s8_16x32
    var b : coopmatB_s8_32x16
    var acc : coopmatAcc_s32_16x16
    coopmatLoad(a, cmi_a, 0, 32, 0)   // A: 16x32 row-major, stride 32
    coopmatLoad(b, cmi_b, 0, 32, 1)   // B: 32x16 column-major, stride 32
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, cmi_c, 0, 16, 1)   // C: 16x16 column-major, stride 16
}

def public coopmat_i8_words : array<uint> => clone_to_move(coopmat_i8_spv)

var @ssbo @binding = 0 cmk_a : array<int8>
var @ssbo @binding = 1 cmk_b : array<int8>
var @ssbo @binding = 2 cmk_c : array<int>

[compute_shader(local_size_x=32, name="coopmat_i8k16_spv"), marker(no_coverage)]
def coopmat_i8k16_kernel {
    var a : coopmatA_s8_16x16
    var b : coopmatB_s8_16x16
    var acc : coopmatAcc_s32_16x16
    coopmatLoad(a, cmk_a, 0, 16, 0)
    coopmatLoad(b, cmk_b, 0, 16, 1)
    acc = coopmatMulAdd(a, b, acc)
    acc = coopmatMulAdd(a, b, acc)
    let lane = gl_LocalInvocationID.x
    for [unroll_full] (e in range(2)) {
        cmk_c[lane * 4u + uint(e)] = coopmatElem(acc, uint(e))
    }
    cmk_c[lane * 4u + 2u] = coopmatElem(acc, 3u)
    cmk_c[lane * 4u + 3u] = coopmatElem(acc, lane & 7u)
}

def public coopmat_i8k16_words : array<uint> => clone_to_move(coopmat_i8k16_spv)

// ===== coopmat from @workgroup SHARED memory: the real-GEMM prerequisite. A tiled GEMM stages a block of
// A/B into shared, then coopMatLoads the tiles from SHARED (coalesced, reused) rather than straight from
// the @ssbo global (memory-bound). This fixture stages an f16 tile into @workgroup and coopMatLoads it
// from there — exercising the Workgroup-storage OpAccessChain path in coop_buf_ptr. No new opcodes. =====
var @ssbo @binding = 0 sm_a : array<float16>
var @ssbo @binding = 1 sm_c : array<float>
var @workgroup sm_tile_a : float16[256]
var @workgroup sm_tile_b : float16[256]

[compute_shader(local_size_x=32, name="coopmat_sm_spv"), marker(no_coverage)]
def coopmat_sm_kernel {
    var i = int(gl_LocalInvocationID.x)
    while (i < 256) {
        sm_tile_a[i] = sm_a[i]
        sm_tile_b[i] = sm_a[i]
        i += 32
    }
    barrier()
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f32_16x16
    coopmatLoad(a, sm_tile_a, 0, 16, 0)   // load the tile from SHARED memory (not the @ssbo)
    coopmatLoad(b, sm_tile_b, 0, 16, 1)
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, sm_c, 0, 16, 1)
}

def public coopmat_sm_words : array<uint> => clone_to_move(coopmat_sm_spv)

// ===== the two accumulator widths in one tile (the KHR arms' form):
// MulAdd accumulates in f32 - an f16 accumulator rounds toward zero
// on RDNA3's matrix cores - then coopmatConvert, a componentwise
// OpFConvert over the tile, rounds it once to f16 for the f16 store.
var @ssbo @binding = 0 cmh_a : array<float16>
var @ssbo @binding = 1 cmh_b : array<float16>
var @ssbo @binding = 2 cmh_c : array<float16>

[compute_shader(local_size_x=32, name="coopmat_f16acc_spv"), marker(no_coverage)]
def coopmat_f16acc_kernel {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f32_16x16
    let tile0 = gl_WorkGroupID.x * 256u   //! a uint element index, as the engine's f16 K/V mirrors past 2 GB address their tiles
    coopmatLoad(a, cmh_a, tile0, 16, 0)   // A: 16x16 row-major, stride 16
    coopmatLoad(b, cmh_b, tile0, 16, 1)   // B: 16x16 column-major, stride 16
    acc = coopmatMulAdd(a, b, acc)
    var acch : coopmatAcc_f16_16x16
    coopmatConvert(acch, acc)
    coopmatStore(acch, cmh_c, 0, 16, 1)   // C: the NARROWED f16 tile, column-major
}

def public coopmat_f16acc_words : array<uint> => clone_to_move(coopmat_f16acc_spv)

var @ssbo @binding = 0 cma_a : array<float16>
var @ssbo @binding = 1 cma_b : array<float16>
var @ssbo @binding = 2 cma_c : array<float>

[compute_shader(local_size_x=32, name="coopmat_arr_spv"), marker(no_coverage)]
def coopmat_arr_kernel {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f16_16x16[4]
    coopmatLoad(a, cma_a, 0, 16, 0)
    for [unroll_full] (c in range(4)) {
        coopmatLoad(b, cma_b, c * 256, 16, 1)
        acc[c] = coopmatMulAdd(a, b, acc[c])
    }
    var accw : coopmatAcc_f32_16x16
    for [unroll_full] (c in range(4)) {
        coopmatConvert(accw, acc[c])
        coopmatStore(accw, cma_c, c * 256, 16, 1)
    }
}

def public coopmat_arr_words : array<uint> => clone_to_move(coopmat_arr_spv)

// ===== every workgroup-scope K and V shape a flash tile stages,
// loaded off words the kernel left in the workgroup's memory, the
// head-512 tile's 16-key step through both products, and a subgroup
// accumulator stored to that memory and loaded back. =====
class Cm2StagedCls {
    @ssbo @binding = 0 src : array<uint>
    @ssbo @binding = 1 yc : array<float>
    @workgroup fk : uint[4096]
    @workgroup fs : float[256]

    [spirv_kernel(local_size_x = 256, name = "cm2_staged_spv")]
    def run {
        fk[gl_LocalInvocationID.x] = src[gl_LocalInvocationID.x]
        barrier()
        var k64 : coopmatWgB_f16_64x64
        coopmatLoad(k64, fk, 0, 32, 1)
        var k96 : coopmatWgB_f16_96x32
        coopmatLoad(k96, fk, 0, 48, 1)
        var v96 : coopmatWgB_f16_32x96
        coopmatLoad(v96, fk, 0, 48, 0)
        var k128 : coopmatWgB_f16_128x32
        coopmatLoad(k128, fk, 0, 64, 1)
        var v128 : coopmatWgB_f16_32x128
        coopmatLoad(v128, fk, 0, 64, 0)
        var k256 : coopmatWgB_f16_256x32
        coopmatLoad(k256, fk, 0, 128, 1)
        var v256 : coopmatWgB_f16_32x256
        coopmatLoad(v256, fk, 0, 128, 0)
        var k512 : coopmatWgB_f16_512x16
        coopmatLoad(k512, fk, 0, 256, 1)
        var q : coopmatWgA_f16_64x512
        coopmatFill(q, 1.0)
        var s : coopmatWgAcc_f32_64x16
        coopmatFill(s, 0.0)
        s = coopmatMulAdd(q, k512, s)
        var p : coopmatWgA_f16_64x16
        coopmatConvert(p, s)
        var v512 : coopmatWgB_f16_16x512
        coopmatLoad(v512, fk, 0, 256, 0)
        var o : coopmatWgAcc_f16_64x512
        coopmatFill(o, 0.0)
        o = coopmatMulAdd(p, v512, o)
        var acc : coopmatAcc_f32_16x16
        coopmatFill(acc, 2.0)
        coopmatStore(acc, fs, 0, 16, 0)
        barrier()
        var back : coopmatAcc_f32_16x16
        coopmatLoad(back, fs, 0, 16, 0)
        coopmatStore(back, yc, 0, 16, 0)
    }
}

def public cm2_staged_words : array<uint> => clone_to_move(cm2_staged_spv)

typedef public CoopmatAccess = tuple<wg_loads : int; loads : int; wg_stores : int; stores : int>

//! the cooperative-matrix loads and stores of `words` whose pointer
//! is into the workgroup's memory, and all of them
def public coopmat_workgroup_access(words : array<uint>) : CoopmatAccess {
    var wg_types, wg_ptrs : table<uint>
    var out : CoopmatAccess
    foreach_inst(words) $(op : uint; w : array<uint>; s, _n : int) {
        if (op == uint(SpvOp.TypePointer) && w[s + 1] == uint(SpvStorageClass.Workgroup)) {
            wg_types |> insert(w[s])
        } elif (op == uint(SpvOp.Variable) || op == uint(SpvOp.AccessChain)
                || op == uint(SpvOp.InBoundsAccessChain)) {
            if (key_exists(wg_types, w[s])) {
                wg_ptrs |> insert(w[s + 1])
            }
        } elif (op == uint(SpvOp.CooperativeMatrixLoadKHR)) {
            out.loads++
            out.wg_loads += key_exists(wg_ptrs, w[s + 2]) ? 1 : 0
        } elif (op == uint(SpvOp.CooperativeMatrixStoreKHR)) {
            out.stores++
            out.wg_stores += key_exists(wg_ptrs, w[s]) ? 1 : 0
        }
    }
    return out
}

//! the cooperative-matrix loads whose pointer chains through a uint-typed index: the ids of every value typed as the
//! module's 32-bit unsigned int, then every OpAccessChain whose last index is one of them, then the loads on those chains
def public count_uint_indexed_coopmat_loads(words : array<uint>) : int {
    // `s` is the first operand's word, `n` the operand count: OpTypeInt is [id, width, signedness], a typed
    // instruction [type, id, ...], OpAccessChain [type, id, base, indices...], the load [type, id, pointer, layout, ...]
    var uint_type = 0u
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.TypeInt) && n >= 3 && w[s + 1] == 32u && w[s + 2] == 0u) {
            uint_type = w[s]
        }
    }
    var uints : table<uint>
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (n >= 2 && w[s] == uint_type && opcode != uint(SpvOp.TypeInt)) {
            uints |> insert(w[s + 1])
        }
    }
    var chains : table<uint>
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.AccessChain) && n >= 4 && key_exists(uints, w[s + n - 1])) {
            chains |> insert(w[s + 1])
        }
    }
    var loads = 0
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.CooperativeMatrixLoadKHR) && n >= 4 && key_exists(chains, w[s + 2])) {
            loads++
        }
    }
    return loads
}

def public count_function_storage_chains(words : array<uint>) : tuple<chains : int; dynamic_indices : int> {
    var consts, fvars : table<uint>
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.Constant) && n >= 2) {
            consts |> insert(w[s + 1])
        } elif (opcode == uint(SpvOp.Variable) && n >= 3 && w[s + 2] == uint(SpvStorageClass.Function)) {
            fvars |> insert(w[s + 1])
        }
    }
    var chains = 0
    var dynamic_indices = 0
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, n : int) {
        if (opcode == uint(SpvOp.AccessChain) && n >= 4 && key_exists(fvars, w[s + 2])) {
            chains++
            for (i in range(3, n)) {
                if (!key_exists(consts, w[s + i])) {
                    dynamic_indices++
                }
            }
        }
    }
    return (chains = chains, dynamic_indices = dynamic_indices)
}

// ===== packed integer dot product: sdot4 -> OpSDot with the PackedVectorFormat4x8Bit literal.
// The DotProduct / DotProductInput4x8BitPacked caps + SPV_KHR_integer_dot_product ride the
// declared Capability/Extension opcodes. =====
def public sdot_emitter_opcodes : table<uint> {
    var s <- storage816_emitter_opcodes()
    s |> insert(uint(SpvOp.SDot))
    s |> insert(uint(SpvOp.SUDot))
    return <- s
}

// The coopmat GEMM-tile fixture adds the four KHR cooperative-matrix opcodes plus OpConstantNull (every
// bare `var` coopmat local — A, B and the accumulator — zero-inits with one; no earlier fixture zero-inits
// a value type). The CooperativeMatrixKHR / VulkanMemoryModel capabilities + SPV_KHR_cooperative_matrix
// extension ride the already-declared Capability / Extension opcodes; the Vulkan memory model rides the
// already-declared MemoryModel opcode.
def public coopmat_emitter_opcodes : table<uint> {
    var s <- sdot_emitter_opcodes()
    for (op in [
        SpvOp.ConstantNull,
        SpvOp.TypeCooperativeMatrixKHR,
        SpvOp.CooperativeMatrixLoadKHR,
        SpvOp.CooperativeMatrixStoreKHR,
        SpvOp.CooperativeMatrixMulAddKHR
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// ===== cooperative matrix v2 (SPV_NV_cooperative_matrix2 + SPV_NV_tensor_addressing): the q8_0
// decode-in-load GEMM shape llama.cpp's cm2 mul_mm runs. WORKGROUP-scope tiles (A f16 64x16 from
// gguf-native 34-byte blocks through a [spirv_decode] function, B f16 16x32 through the (1,0)
// transpose view, f16 accumulator), per-K-tile OpTensorLayoutSliceNV, a clamp Constant (zero-pad)
// layout for the inputs + a clamp Undefined layout for the store, coopmatClamp's ±65504 f16 overflow
// guard (OpCooperativeMatrixLengthKHR + a hand-emitted OpPhi loop), and the PhysicalStorageBuffer64
// addressing model with Aligned loads inside the decode function. =====
struct Cm2BlockQ8 {
    d : float16
    qs : uint16[16]     // 16 u16 lanes = 32 packed int8 quants; 34 bytes total, gguf-native
}

var @ssbo @binding = 0 cm2_a : array<Cm2BlockQ8>
var @ssbo @binding = 1 cm2_b : array<float16>
var @ssbo @binding = 2 cm2_c : array<float>
var @ssbo @binding = 3 cm2_meta : array<uint>

[spirv_decode, unused_argument(bc)]
def cm2_decode_q8(blk : Cm2BlockQ8; bc, cib : uint2) : float16 {
    // cib.y = the element's position inside the 1x32 block; each u16 lane packs two signed bytes
    let s = uint(blk.qs[int((cib.y & 30u) >> 1u)])
    let sh = 24 - int(cib.y & 1u) * 8
    let q = (int(s) << sh) >> 24
    return blk.d * float16(float(q))
}

[compute_shader(local_size_x=128, name="coopmat2_spv"), marker(no_coverage)]
def coopmat2_kernel {
    let m = cm2_meta[0u]
    let n = cm2_meta[1u]
    let kk = cm2_meta[2u]
    let ti = gl_WorkGroupID.x
    let tj = gl_WorkGroupID.y
    var tla : tensorLayout2DPad
    tensorLayoutCreate(tla)
    tensorLayoutSetBlockSize(tla, 1u, 32u)          // the q8_0 block; dims stay in ELEMENTS, strides in BLOCKS
    tensorLayoutSetDimension(tla, m, kk)
    tensorLayoutSetStride(tla, kk / 32u, 1u)
    var tlb : tensorLayout2DPad
    tensorLayoutCreate(tlb)
    tensorLayoutSetDimension(tlb, n, kk)
    tensorLayoutSetStride(tlb, kk, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, m, n)
    tensorLayoutSetStride(tlo, n, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var a : coopmatWgA_f16_64x16
    var b : coopmatWgB_f16_16x32
    var acc : coopmatWgAcc_f16_64x32
    var k = 0u
    while (k < kk) {
        coopmatLoadTensorDecode(a, cm2_a, 0u, tla, ti * 64u, 64u, k, 16u, @@cm2_decode_q8)
        coopmatLoadTensor(b, cm2_b, 0u, tlb, tj * 32u, 32u, k, 16u, tv)
        acc = coopmatMulAdd(a, b, acc)
        k += 16u
    }
    coopmatClamp(acc, -65504.0, 65504.0)
    var accw : coopmatWgAcc_f32_64x32
    coopmatConvert(accw, acc)
    coopmatStoreTensor(accw, cm2_c, 0u, tlo, ti * 64u, 64u, tj * 32u, 32u)
}

def public coopmat2_words : array<uint> => clone_to_move(coopmat2_spv)

//! the MoE expert-bucket s stamp at the 32-deep k step: the shapes dasLLAMA's Cm2SBatch classes declare for the grid-codebook formats (iq2xxs, iq2xs, iq2s, iq3xxs, iq3s)
[compute_shader(local_size_x=128, name="coopmat2s_spv"), marker(no_coverage)]
def coopmat2s_kernel {
    let m = cm2_meta[0u]
    let n = cm2_meta[1u]
    let kk = cm2_meta[2u]
    let ti = gl_WorkGroupID.x
    let tj = gl_WorkGroupID.y
    var tla : tensorLayout2DPad
    tensorLayoutCreate(tla)
    tensorLayoutSetBlockSize(tla, 1u, 32u)
    tensorLayoutSetDimension(tla, m, kk)
    tensorLayoutSetStride(tla, kk / 32u, 1u)
    var tlb : tensorLayout2DPad
    tensorLayoutCreate(tlb)
    tensorLayoutSetDimension(tlb, n, kk)
    tensorLayoutSetStride(tlb, kk, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, m, n)
    tensorLayoutSetStride(tlo, n, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var a : coopmatWgA_f16_128x32
    var b : coopmatWgB_f16_32x32
    var acc : coopmatWgAcc_f16_128x32
    var k = 0u
    while (k < kk) {
        coopmatLoadTensorDecode(a, cm2_a, 0u, tla, ti * 128u, 128u, k, 32u, @@cm2_decode_q8)
        coopmatLoadTensor(b, cm2_b, 0u, tlb, tj * 32u, 32u, k, 32u, tv)
        acc = coopmatMulAdd(a, b, acc)
        k += 32u
    }
    coopmatClamp(acc, -65504.0, 65504.0)
    var accw : coopmatWgAcc_f32_128x32
    coopmatConvert(accw, acc)
    coopmatStoreTensor(accw, cm2_c, 0u, tlo, ti * 128u, 128u, tj * 32u, 32u)
}

def public coopmat2s_words : array<uint> => clone_to_move(coopmat2s_spv)

//! the s stamp at the 64-deep k step: the shapes dasLLAMA's Cm2SBatch classes declare for every format whose decode is step-bound - the K-quants, q4_0, q8 and the 4-bit LUT formats
[compute_shader(local_size_x=128, name="coopmat2s64_spv"), marker(no_coverage)]
def coopmat2s64_kernel {
    let m = cm2_meta[0u]
    let n = cm2_meta[1u]
    let kk = cm2_meta[2u]
    let ti = gl_WorkGroupID.x
    let tj = gl_WorkGroupID.y
    var tla : tensorLayout2DPad
    tensorLayoutCreate(tla)
    tensorLayoutSetBlockSize(tla, 1u, 32u)
    tensorLayoutSetDimension(tla, m, kk)
    tensorLayoutSetStride(tla, kk / 32u, 1u)
    var tlb : tensorLayout2DPad
    tensorLayoutCreate(tlb)
    tensorLayoutSetDimension(tlb, n, kk)
    tensorLayoutSetStride(tlb, kk, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, m, n)
    tensorLayoutSetStride(tlo, n, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var a : coopmatWgA_f16_128x64
    var b : coopmatWgB_f16_64x32
    var acc : coopmatWgAcc_f16_128x32
    var k = 0u
    while (k < kk) {
        coopmatLoadTensorDecode(a, cm2_a, 0u, tla, ti * 128u, 128u, k, 64u, @@cm2_decode_q8)
        coopmatLoadTensor(b, cm2_b, 0u, tlb, tj * 32u, 32u, k, 64u, tv)
        acc = coopmatMulAdd(a, b, acc)
        k += 64u
    }
    coopmatClamp(acc, -65504.0, 65504.0)
    var accw : coopmatWgAcc_f32_128x32
    coopmatConvert(accw, acc)
    coopmatStoreTensor(accw, cm2_c, 0u, tlo, ti * 128u, 128u, tj * 32u, 32u)
}

def public coopmat2s64_words : array<uint> => clone_to_move(coopmat2s64_spv)

var @ssbo @binding = 0 i8_a : array<int8>
var @ssbo @binding = 1 i8_b : array<int8>
var @ssbo @binding = 2 i8_rs : array<float>
var @ssbo @binding = 3 i8_cs : array<float>
var @ssbo @binding = 4 i8_c : array<float>
var @workgroup i8_srs : float[128]
var @workgroup i8_scs : float[128]

[compute_shader(local_size_x=128, name="coopmat2i8_spv"), marker(no_coverage)]
def coopmat2i8_kernel {
    let tid = gl_LocalInvocationID.x
    i8_srs[tid] = i8_rs[tid]
    i8_scs[tid] = i8_cs[tid]
    barrier()
    var tl : tensorLayout2D
    tensorLayoutCreate(tl)
    tensorLayoutSetDimension(tl, 64u, 64u)
    tensorLayoutSetStride(tl, 64u, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var facc : coopmatWgAcc_f32_64x64
    var k = 0u
    while (k < 64u) {
        var at : coopmatWgA_s8_64x32
        var bt : coopmatWgB_s8_32x64
        var sacc : coopmatWgAcc_s32_64x64
        coopmatLoadTensor(at, i8_a, 0u, tl, 0u, 64u, k, 32u)
        coopmatLoadTensor(bt, i8_b, 0u, tl, 0u, 64u, k, 32u, tv)
        sacc = coopmatMulAdd(at, bt, sacc)
        coopmatScaleAcc(facc, sacc, i8_srs, (k / 32u) * 64u, i8_scs, (k / 32u) * 64u)
        k += 32u
    }
    coopmatStoreTensor(facc, i8_c, 0u, tl, 0u, 64u, 0u, 64u)
}

def public coopmat2i8_words : array<uint> => clone_to_move(coopmat2i8_spv)

//! the e stamp at the 32-deep k step: the shapes dasLLAMA's Cm2EBatch classes declare for the grid-codebook formats; every other format's e stamp runs the m stamp's 64-deep shapes
[compute_shader(local_size_x=128, name="coopmat2e_spv"), marker(no_coverage)]
def coopmat2e_kernel {
    let m = cm2_meta[0u]
    let n = cm2_meta[1u]
    let kk = cm2_meta[2u]
    let ti = gl_WorkGroupID.x
    let tj = gl_WorkGroupID.y
    var tla : tensorLayout2DPad
    tensorLayoutCreate(tla)
    tensorLayoutSetBlockSize(tla, 1u, 32u)
    tensorLayoutSetDimension(tla, m, kk)
    tensorLayoutSetStride(tla, kk / 32u, 1u)
    var tlb : tensorLayout2DPad
    tensorLayoutCreate(tlb)
    tensorLayoutSetDimension(tlb, n, kk)
    tensorLayoutSetStride(tlb, kk, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, m, n)
    tensorLayoutSetStride(tlo, n, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var a : coopmatWgA_f16_128x32
    var b : coopmatWgB_f16_32x128
    var acc : coopmatWgAcc_f16_128x128
    var k = 0u
    while (k < kk) {
        coopmatLoadTensorDecode(a, cm2_a, 0u, tla, ti * 128u, 128u, k, 32u, @@cm2_decode_q8)
        coopmatLoadTensor(b, cm2_b, 0u, tlb, tj * 128u, 128u, k, 32u, tv)
        acc = coopmatMulAdd(a, b, acc)
        k += 32u
    }
    coopmatClamp(acc, -65504.0, 65504.0)
    var accw : coopmatWgAcc_f32_128x128
    coopmatConvert(accw, acc)
    coopmatStoreTensor(accw, cm2_c, 0u, tlo, ti * 128u, 128u, tj * 128u, 128u)
}

def public coopmat2e_words : array<uint> => clone_to_move(coopmat2e_spv)

// ===== The cm2 flash-attention fixture: llama.cpp's flash_attn_cm2 inner loop at Br=Bc=64,
// HSK=64, HSV=128 — online softmax over KV tiles. Exercises every reduce/per-element rail shape:
// row reduce (same-shape rowmax + the COLUMN-RESIZING smear 64x64 -> 64x128), per-element with no
// extras (exp), a MATRIX extra (running max), and scalar extras (on-the-fly causal mask), the
// use-changing OpFConvert (f32 accumulator -> f16 A for Q and P), componentwise tile add/sub/mul,
// OpMatrixTimesScalar (Q pre-scale), scalar fill (One / -inf), and the tile copy (Mold = M). =====
var @ssbo @binding = 0 fa_q : array<float>
var @ssbo @binding = 1 fa_k : array<float16>
var @ssbo @binding = 2 fa_v : array<float16>
var @ssbo @binding = 3 fa_o : array<float>
var @ssbo @binding = 4 fa_meta : array<uint>

[spirv_combine]
def fa_max(a, b : float) : float => max(a, b)

[spirv_combine, unused_argument(b)]
def fa_smear(a, b : float) : float => a

[spirv_per_element, unused_argument(r, c)]
def fa_exp(r, c : uint; v : float) : float => exp(v)

[spirv_per_element, unused_argument(r, c)]
def fa_pick_max(r, c : uint; v, o : float) : float => max(v, o)

[spirv_per_element]
def fa_mask(r, c : uint; v : float; rbase, cbase : uint) : float => cbase + c > rbase + r ? -1.7e38 : v

[spirv_per_element, unused_argument(r, c)]
def fa_recip(r, c : uint; v : float) : float => v == 0.0 ? 0.0 : 1.0 / v

[compute_shader(local_size_x=128, name="coopmat2fa_spv"), marker(no_coverage)]
def coopmat2fa_kernel {
    let n = fa_meta[0u]
    let kv = fa_meta[1u]
    let ti = gl_WorkGroupID.x
    var tlq : tensorLayout2DPad
    tensorLayoutCreate(tlq)
    tensorLayoutSetDimension(tlq, n, 64u)
    tensorLayoutSetStride(tlq, 64u, 1u)
    var tlk : tensorLayout2DPad
    tensorLayoutCreate(tlk)
    tensorLayoutSetDimension(tlk, kv, 64u)
    tensorLayoutSetStride(tlk, 64u, 1u)
    var tlv : tensorLayout2DPad
    tensorLayoutCreate(tlv)
    tensorLayoutSetDimension(tlv, kv, 128u)
    tensorLayoutSetStride(tlv, 128u, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, n, 128u)
    tensorLayoutSetStride(tlo, 128u, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    // Q: an f32 ACC tensor load, pre-scaled, then use-converted to the f16 A the MMA wants
    var q : coopmatWgAcc_f32_64x64
    coopmatLoadTensor(q, fa_q, 0u, tlq, ti * 64u, 64u, 0u, 64u)
    coopmatScale(q, 0.125)
    var qf : coopmatWgA_f16_64x64
    coopmatConvert(qf, q)
    // online-softmax state: running max starts at -FLT_MAX-ish, running sum and O at zero
    var mrow : coopmatWgAcc_f32_64x64
    coopmatFill(mrow, -1.7e38)
    var lrow : coopmatWgAcc_f32_64x64
    var o : coopmatWgAcc_f32_64x128
    var j = 0u
    while (j < kv) {
        var s : coopmatWgAcc_f32_64x64
        var kt : coopmatWgB_f16_64x64
        coopmatLoadTensor(kt, fa_k, 0u, tlk, j, 64u, 0u, 64u, tv)
        s = coopmatMulAdd(qf, kt, s)
        coopmatPerElement(s, s, @@fa_mask, ti * 64u, j)
        var rmax : coopmatWgAcc_f32_64x64
        coopmatReduce(rmax, s, COOPMAT_REDUCE_ROW, @@fa_max)
        var mold : coopmatWgAcc_f32_64x64
        coopmatCopy(mold, mrow)
        coopmatPerElement(mrow, rmax, @@fa_pick_max, mold)
        coopmatSub(s, s, mrow)
        coopmatPerElement(s, s, @@fa_exp)                       // P = e^(S - M), in place
        var em : coopmatWgAcc_f32_64x64
        coopmatSub(em, mold, mrow)
        coopmatPerElement(em, em, @@fa_exp)                     // eM = e^(Mold - M)
        var pa : coopmatWgA_f16_64x64
        coopmatConvert(pa, s)
        var rsum : coopmatWgAcc_f32_64x64
        var one : coopmatWgB_f16_64x64
        coopmatFill(one, 1.0)
        rsum = coopmatMulAdd(pa, one, rsum)                     // rowsum by ones-matrix multiply
        coopmatMulElem(lrow, em, lrow)
        coopmatAdd(lrow, lrow, rsum)                            // L = eM*L + rowsum
        var emd : coopmatWgAcc_f32_64x128
        coopmatReduce(emd, em, COOPMAT_REDUCE_ROW, @@fa_smear)  // smear eM across HSV columns
        coopmatMulElem(o, emd, o)
        var vt : coopmatWgB_f16_64x128
        coopmatLoadTensor(vt, fa_v, 0u, tlv, j, 64u, 0u, 128u)
        o = coopmatMulAdd(pa, vt, o)                            // O = eMdiag*O + P @ V
        j += 64u
    }
    var ld : coopmatWgAcc_f32_64x128
    coopmatReduce(ld, lrow, COOPMAT_REDUCE_ROW, @@fa_smear)
    coopmatPerElement(ld, ld, @@fa_recip)
    coopmatMulElem(o, ld, o)                                    // O /= L
    coopmatStoreTensor(o, fa_o, 0u, tlo, ti * 64u, 64u, 0u, 128u)
}

def public coopmat2fa_words : array<uint> => clone_to_move(coopmat2fa_spv)

// ===== The h256 flash tiles: the flash-attention inner loop at head size 256 (Br=64, Bc=32) - the shape dasLLAMA's attention runs =====
[compute_shader(local_size_x=128, name="coopmat2fa256_spv"), marker(no_coverage)]
def coopmat2fa256_kernel {
    let n = fa_meta[0u]
    let kv = fa_meta[1u]
    let ti = gl_WorkGroupID.x
    var tlq : tensorLayout2DPad
    tensorLayoutCreate(tlq)
    tensorLayoutSetDimension(tlq, n, 256u)
    tensorLayoutSetStride(tlq, 256u, 1u)
    var tlk : tensorLayout2DPad
    tensorLayoutCreate(tlk)
    tensorLayoutSetDimension(tlk, kv, 256u)
    tensorLayoutSetStride(tlk, 256u, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, n, 256u)
    tensorLayoutSetStride(tlo, 256u, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var q : coopmatWgAcc_f32_64x256
    coopmatLoadTensor(q, fa_q, 0u, tlq, ti * 64u, 64u, 0u, 256u)
    coopmatScale(q, 0.0625)
    var qf : coopmatWgA_f16_64x256
    coopmatConvert(qf, q)
    var mrow : coopmatWgAcc_f32_64x32
    coopmatFill(mrow, -1.7e38)
    var lrow : coopmatWgAcc_f32_64x32
    var o : coopmatWgAcc_f32_64x256
    var j = 0u
    while (j < kv) {
        var s : coopmatWgAcc_f32_64x32
        var kt : coopmatWgB_f16_256x32
        coopmatLoadTensor(kt, fa_k, 0u, tlk, j, 32u, 0u, 256u, tv)
        s = coopmatMulAdd(qf, kt, s)
        coopmatPerElement(s, s, @@fa_mask, ti * 64u, j)
        var rmax : coopmatWgAcc_f32_64x32
        coopmatReduce(rmax, s, COOPMAT_REDUCE_ROW, @@fa_max)
        var mold : coopmatWgAcc_f32_64x32
        coopmatCopy(mold, mrow)
        coopmatPerElement(mrow, rmax, @@fa_pick_max, mold)
        coopmatSub(s, s, mrow)
        coopmatPerElement(s, s, @@fa_exp)
        var em : coopmatWgAcc_f32_64x32
        coopmatSub(em, mold, mrow)
        coopmatPerElement(em, em, @@fa_exp)
        var pa : coopmatWgA_f16_64x32
        coopmatConvert(pa, s)
        var rsum : coopmatWgAcc_f32_64x32
        var one : coopmatWgB_f16_32x32
        coopmatFill(one, 1.0)
        rsum = coopmatMulAdd(pa, one, rsum)
        coopmatMulElem(lrow, em, lrow)
        coopmatAdd(lrow, lrow, rsum)
        var emd : coopmatWgAcc_f32_64x256
        coopmatReduce(emd, em, COOPMAT_REDUCE_ROW, @@fa_smear)
        coopmatMulElem(o, emd, o)
        var vt : coopmatWgB_f16_32x256
        coopmatLoadTensor(vt, fa_v, 0u, tlk, j, 32u, 0u, 256u)
        o = coopmatMulAdd(pa, vt, o)
        j += 32u
    }
    var ld : coopmatWgAcc_f32_64x256
    coopmatReduce(ld, lrow, COOPMAT_REDUCE_ROW, @@fa_smear)
    coopmatPerElement(ld, ld, @@fa_recip)
    coopmatMulElem(o, ld, o)
    coopmatStoreTensor(o, fa_o, 0u, tlo, ti * 64u, 64u, 0u, 256u)
}

def public coopmat2fa256_words : array<uint> => clone_to_move(coopmat2fa256_spv)

// ===== The wide h256 flash tile: the h256 loop at 128 query rows a
// workgroup (Br=128, Bc=32), its O accumulated in f16 - the shapes
// dasLLAMA's `FaH256WT` stamps declare =====
[compute_shader(local_size_x=256, name="coopmat2fa256w_spv"), marker(no_coverage)]
def coopmat2fa256w_kernel {
    let n = fa_meta[0u]
    let kv = fa_meta[1u]
    let ti = gl_WorkGroupID.x
    var tlq : tensorLayout2DPad
    tensorLayoutCreate(tlq)
    tensorLayoutSetDimension(tlq, n, 256u)
    tensorLayoutSetStride(tlq, 256u, 1u)
    var tlk : tensorLayout2DPad
    tensorLayoutCreate(tlk)
    tensorLayoutSetDimension(tlk, kv, 256u)
    tensorLayoutSetStride(tlk, 256u, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, n, 256u)
    tensorLayoutSetStride(tlo, 256u, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var q : coopmatWgAcc_f32_128x256
    coopmatLoadTensor(q, fa_q, 0u, tlq, ti * 128u, 128u, 0u, 256u)
    coopmatScale(q, 0.0625)
    var qf : coopmatWgA_f16_128x256
    coopmatConvert(qf, q)
    var mrow : coopmatWgAcc_f32_128x32
    coopmatFill(mrow, -1.7e38)
    var lrow : coopmatWgAcc_f32_128x32
    var o : coopmatWgAcc_f16_128x256
    var j = 0u
    while (j < kv) {
        var s : coopmatWgAcc_f32_128x32
        var kt : coopmatWgB_f16_256x32
        coopmatLoadTensor(kt, fa_k, 0u, tlk, j, 32u, 0u, 256u, tv)
        s = coopmatMulAdd(qf, kt, s)
        coopmatPerElement(s, s, @@fa_mask, ti * 128u, j)
        var rmax : coopmatWgAcc_f32_128x32
        coopmatReduce(rmax, s, COOPMAT_REDUCE_ROW, @@fa_max)
        var mold : coopmatWgAcc_f32_128x32
        coopmatCopy(mold, mrow)
        coopmatPerElement(mrow, rmax, @@fa_pick_max, mold)
        coopmatSub(s, s, mrow)
        coopmatPerElement(s, s, @@fa_exp)
        var em : coopmatWgAcc_f32_128x32
        coopmatSub(em, mold, mrow)
        coopmatPerElement(em, em, @@fa_exp)
        var pa : coopmatWgA_f16_128x32
        coopmatConvert(pa, s)
        var rsum : coopmatWgAcc_f32_128x32
        var one : coopmatWgB_f16_32x32
        coopmatFill(one, 1.0)
        rsum = coopmatMulAdd(pa, one, rsum)
        coopmatMulElem(lrow, em, lrow)
        coopmatAdd(lrow, lrow, rsum)
        var emd : coopmatWgAcc_f32_128x256
        coopmatReduce(emd, em, COOPMAT_REDUCE_ROW, @@fa_smear)
        var emf : coopmatWgAcc_f16_128x256
        coopmatConvert(emf, emd)
        coopmatMulElem(o, emf, o)
        var vt : coopmatWgB_f16_32x256
        coopmatLoadTensor(vt, fa_v, 0u, tlk, j, 32u, 0u, 256u)
        o = coopmatMulAdd(pa, vt, o)
        j += 32u
    }
    var o32 : coopmatWgAcc_f32_128x256
    coopmatConvert(o32, o)
    var ld : coopmatWgAcc_f32_128x256
    coopmatReduce(ld, lrow, COOPMAT_REDUCE_ROW, @@fa_smear)
    coopmatPerElement(ld, ld, @@fa_recip)
    coopmatMulElem(o32, ld, o32)
    coopmatStoreTensor(o32, fa_o, 0u, tlo, ti * 128u, 128u, 0u, 256u)
}

def public coopmat2fa256w_words : array<uint> => clone_to_move(coopmat2fa256w_spv)

// ===== The h512 flash tiles (Br=64, Bc=32): the loop at head size 512 with the O accumulated in f16 beside f32 =====
[compute_shader(local_size_x=128, name="coopmat2fa512_spv"), marker(no_coverage)]
def coopmat2fa512_kernel {
    let n = fa_meta[0u]
    let kv = fa_meta[1u]
    let ti = gl_WorkGroupID.x
    var tlq : tensorLayout2DPad
    tensorLayoutCreate(tlq)
    tensorLayoutSetDimension(tlq, n, 512u)
    tensorLayoutSetStride(tlq, 512u, 1u)
    var tlk : tensorLayout2DPad
    tensorLayoutCreate(tlk)
    tensorLayoutSetDimension(tlk, kv, 512u)
    tensorLayoutSetStride(tlk, 512u, 1u)
    var tlo : tensorLayout2D
    tensorLayoutCreate(tlo)
    tensorLayoutSetDimension(tlo, n, 512u)
    tensorLayoutSetStride(tlo, 512u, 1u)
    var tv : tensorView2Dt
    tensorViewCreate(tv)
    var q : coopmatWgAcc_f32_64x512
    coopmatLoadTensor(q, fa_q, 0u, tlq, ti * 64u, 64u, 0u, 512u)
    coopmatScale(q, 0.044194173)
    var qf : coopmatWgA_f16_64x512
    coopmatConvert(qf, q)
    var mrow : coopmatWgAcc_f32_64x32
    coopmatFill(mrow, -1.7e38)
    var lrow : coopmatWgAcc_f32_64x32
    var o : coopmatWgAcc_f32_64x512
    var o16 : coopmatWgAcc_f16_64x512
    var j = 0u
    while (j < kv) {
        var s : coopmatWgAcc_f32_64x32
        var kt : coopmatWgB_f16_512x32
        coopmatLoadTensor(kt, fa_k, 0u, tlk, j, 32u, 0u, 512u, tv)
        s = coopmatMulAdd(qf, kt, s)
        coopmatPerElement(s, s, @@fa_mask, ti * 64u, j)
        var rmax : coopmatWgAcc_f32_64x32
        coopmatReduce(rmax, s, COOPMAT_REDUCE_ROW, @@fa_max)
        var mold : coopmatWgAcc_f32_64x32
        coopmatCopy(mold, mrow)
        coopmatPerElement(mrow, rmax, @@fa_pick_max, mold)
        coopmatSub(s, s, mrow)
        coopmatPerElement(s, s, @@fa_exp)
        var em : coopmatWgAcc_f32_64x32
        coopmatSub(em, mold, mrow)
        coopmatPerElement(em, em, @@fa_exp)
        var pa : coopmatWgA_f16_64x32
        coopmatConvert(pa, s)
        var rsum : coopmatWgAcc_f32_64x32
        var one : coopmatWgB_f16_32x32
        coopmatFill(one, 1.0)
        rsum = coopmatMulAdd(pa, one, rsum)
        coopmatMulElem(lrow, em, lrow)
        coopmatAdd(lrow, lrow, rsum)
        var emd : coopmatWgAcc_f32_64x512
        coopmatReduce(emd, em, COOPMAT_REDUCE_ROW, @@fa_smear)
        coopmatMulElem(o, emd, o)
        var vt : coopmatWgB_f16_32x512
        coopmatLoadTensor(vt, fa_v, 0u, tlk, j, 32u, 0u, 512u)
        o = coopmatMulAdd(pa, vt, o)
        o16 = coopmatMulAdd(pa, vt, o16)
        j += 32u
    }
    var o16w : coopmatWgAcc_f32_64x512
    coopmatConvert(o16w, o16)
    coopmatAdd(o, o, o16w)
    var ld : coopmatWgAcc_f32_64x512
    coopmatReduce(ld, lrow, COOPMAT_REDUCE_ROW, @@fa_smear)
    coopmatPerElement(ld, ld, @@fa_recip)
    coopmatMulElem(o, ld, o)
    coopmatStoreTensor(o, fa_o, 0u, tlo, ti * 64u, 64u, 0u, 512u)
}

def public coopmat2fa512_words : array<uint> => clone_to_move(coopmat2fa512_spv)

// The cm2 fixture adds the tensor-addressing type/builder opcodes, the tensor-addressed coopmat
// load/store, OpCooperativeMatrixLengthKHR, and OpPhi (coopmatClamp's hand-emitted element loop is
// the emitter's ONLY OpPhi — das loops lower through Function-storage locals). The decode function's
// bit unpacking makes the shift/mask family census-visible for the first time (test_bitwise exercises
// them but is not a census fixture), and the tensor-view type's HasDimensions operand is the first
// censused OpConstantFalse. The NV capabilities + the two extensions + the PhysicalStorageBuffer64
// addressing model all ride already-declared opcodes.
def public coopmat2_emitter_opcodes : table<uint> {
    var s <- coopmat_emitter_opcodes()
    for (op in [
        SpvOp.TypeTensorLayoutNV,
        SpvOp.TypeTensorViewNV,
        SpvOp.CreateTensorLayoutNV,
        SpvOp.CreateTensorViewNV,
        SpvOp.TensorLayoutSetDimensionNV,
        SpvOp.TensorLayoutSetStrideNV,
        SpvOp.TensorLayoutSetBlockSizeNV,
        SpvOp.TensorLayoutSliceNV,
        SpvOp.CooperativeMatrixLoadTensorNV,
        SpvOp.CooperativeMatrixStoreTensorNV,
        SpvOp.CooperativeMatrixLengthKHR,
        SpvOp.Phi,
        SpvOp.BitwiseAnd,
        SpvOp.ShiftLeftLogical,
        SpvOp.ShiftRightArithmetic,
        SpvOp.ShiftRightLogical,
        SpvOp.ConstantFalse,
        SpvOp.ConstantTrue   // the lazy `||` stores its short-circuit answer before the branch
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

// The flash-attention fixture adds the two cm2 callback opcodes (reduce with a combine function,
// per-element with extras) and the tile OpMatrixTimesScalar; everything else it emits (componentwise
// F-arithmetic, CompositeConstruct fills, FConvert) rides opcodes earlier fixtures already declare.
def public coopmat2fa_emitter_opcodes : table<uint> {
    var s <- coopmat2_emitter_opcodes()
    for (op in [
        SpvOp.CooperativeMatrixReduceNV,
        SpvOp.CooperativeMatrixPerElementOpNV,
        SpvOp.MatrixTimesScalar,
        SpvOp.VectorExtractDynamic,      // unpack8's runtime lane select (the cm2 quant read)
        SpvOp.UMulExtended,              // umulhi's product, its high word extracted
        SpvOp.BitwiseOr,                 // umod64's hi:lo join
        SpvOp.BitwiseXor                 // the wide-integer fixture's combine of its two results
    ]) {
        s |> insert(uint(op))
    }
    return <- s
}

var @ssbo @binding = 0 sd_a : array<uint>
var @ssbo @binding = 1 sd_b : array<uint>
var @ssbo @binding = 2 sd_y : array<int>

[compute_shader(local_size_x=64, name="sdot_spv"), marker(no_coverage)]
def sdot_kernel {
    let gi = gl_GlobalInvocationID.x
    // usdot4's second (SIGNED) arg is a unique constant so the test can pin the operand swap
    sd_y[gi] = sdot4(sd_a[gi], sd_b[gi]) + sdot4(sd_a[gi], 0x01010101u) + usdot4(sd_a[gi], 0x02020202u)
}

def public sdot_words : array<uint> => clone_to_move(sdot_spv)

// ===== wide integer words: umulhi -> OpUMulExtended +
// OpCompositeExtract 1, umod64 -> the hi:lo value widened to a
// 64-bit int, OpUMod, narrowed back (the Int64 capability). =====
var @ssbo @binding = 0 wm_x : array<uint>
var @ssbo @binding = 1 wm_y : array<uint>

[compute_shader(local_size_x=64, name="wmul_spv"), marker(no_coverage)]
def wmul_kernel {
    let gi = gl_GlobalInvocationID.x
    wm_y[gi] = umulhi(wm_x[gi], 0x9E3779B1u) ^ umod64(wm_x[gi], wm_x[gi + 1u], 1000003u)
}

def public wmul_words : array<uint> => clone_to_move(wmul_spv)

[compute_shader(local_size_x=64, name="wmul_twice_spv"), marker(no_coverage)]
def wmul_twice_kernel {
    let gi = gl_GlobalInvocationID.x
    wm_y[gi] = umulhi(wm_x[gi], 0x9E3779B1u) ^ umulhi(wm_x[gi + 1u], 0x85EBCA77u)
}

def public wmul_twice_words : array<uint> => clone_to_move(wmul_twice_spv)

var @ssbo @binding = 0 i64h_ids : array<uint>

[compute_shader(local_size_x=64, name="i64_hash_spv"), marker(no_coverage)]
def i64_hash_shader {
    let i = int(gl_GlobalInvocationID.x)
    let a = uint64(i64h_ids[i]) * 0x9E3779B97F4A7C15ul
    let b = uint64(i64h_ids[i + 1]) * 0xC2B2AE3D27D4EB4Ful
    let h = a ^ b   // nolint:LINT021 - the 64-bit words are under test
    i64h_ids[i] = uint(h % uint64(i64h_ids[i + 2]))
}

def public i64_hash_words : array<uint> => clone_to_move(i64_hash_spv)

// ===== inline ray query (VK_KHR_ray_query) =====
// A COMPUTE shader driving one inline ray query against a single TLAS descriptor: declare the opaque
// rayQueryEXT local, initialize it, step it to completion, then read the committed intersection.
// Exercises OpTypeRayQueryKHR (a Function-storage local, never zero-initialized), OpRayQueryInitializeKHR
// / ProceedKHR and the four GetIntersection* accessors, plus the RayQueryKHR capability +
// SPV_KHR_ray_query extension a compute stage must declare on its own (no RT-pipeline stage does it).

var @set = 0 @binding = 0 rq_tlas : accelerationStructureEXT
var @ssbo @binding = 1 rq_out : array<float>

[compute_shader(local_size_x=64, name="ray_query_spv"), marker(no_coverage)]
def ray_query {
    let i = gl_GlobalInvocationID.x
    var rq : rayQueryEXT
    // ray flags 0x01 = opaque; the committed accessors below pass `true`
    rayQueryInitializeEXT(rq, rq_tlas, 0x01u, 0xFFu,
        float3(0.0, 0.0, 0.0), 0.001, float3(0.0, 0.0, 1.0), 100.0)
    while (rayQueryProceedEXT(rq)) {}
    var hit = 0.0
    if (rayQueryGetIntersectionTypeEXT(rq, true) != 0u) {
        let gpool = rayQueryGetIntersectionInstanceCustomIndexEXT(rq, true)
        let tri = rayQueryGetIntersectionPrimitiveIndexEXT(rq, true)
        let ba = rayQueryGetIntersectionBarycentricsEXT(rq, true)
        let ht = rayQueryGetIntersectionTEXT(rq, true)
        hit = float(gpool + tri) + ba.x + ba.y + ht
    }
    rq_out[i] = hit
}

def public ray_query_words : array<uint> => clone_to_move(ray_query_spv)

//! a module's OpConstant value by result id (the instruction's second operand after the type; the value is its third); 0 when no such constant
def public spv_const_uint(words : array<uint>; id : uint) : uint {
    var v = 0u
    foreach_inst(words) $(opcode : uint; w : array<uint>; opStart : int; opCount : int) {
        if (opcode == uint(SpvOp.Constant) && opCount >= 3 && w[opStart + 1] == id) {
            v = w[opStart + 2]
        }
    }
    return v
}

//! the memory scope of every OpMemoryBarrier in a module, in order, resolved through its OpConstant (SpvScope values); empty when none is emitted
def public spv_memory_barrier_scopes(words : array<uint>) : array<uint> {
    var scopes : array<uint>
    foreach_inst(words) $(opcode : uint; w : array<uint>; opStart : int; opCount : int) {
        if (opcode == uint(SpvOp.MemoryBarrier) && opCount >= 2) {
            scopes |> push(spv_const_uint(words, w[opStart]))
        }
    }
    return <- scopes
}

//! every OpTypeCooperativeMatrixKHR of a module as "rows x cols", sorted - the shape set a fixture declares, whatever the declaration order
def public spv_coopmat_shapes(words : array<uint>) : array<string> {
    var shapes : array<string>
    foreach_inst(words) $(opcode : uint; w : array<uint>; opStart : int; opCount : int) {
        if (opcode == uint(SpvOp.TypeCooperativeMatrixKHR) && opCount >= 5) {
            shapes |> push("{int(spv_const_uint(words, w[opStart + 3]))}x{int(spv_const_uint(words, w[opStart + 4]))}")
        }
    }
    shapes |> sort()
    return <- shapes
}

//! the number of OpAccessChain instructions based on a
//! descriptor array, one per pool[idx]; component reads of a
//! builtin don't count
def public count_pool_access_chains(words : array<uint>) : int {
    var runtime_arrays, pool_ptrs, pool_vars : table<uint>
    var n = 0
    foreach_inst(words) $(opcode : uint; w : array<uint>; s, cnt : int) {
        if (opcode == uint(SpvOp.TypeRuntimeArray) && cnt >= 1) {
            runtime_arrays |> insert(w[s])                       // result id
        } elif (opcode == uint(SpvOp.TypePointer) && cnt >= 3) {
            // result(0), storage class(1), pointee(2)
            if (w[s + 1] == uint(SpvStorageClass.UniformConstant) && key_exists(runtime_arrays, w[s + 2])) {
                pool_ptrs |> insert(w[s])
            }
        } elif (opcode == uint(SpvOp.Variable) && cnt >= 2) {
            // result type(0), result id(1)
            if (key_exists(pool_ptrs, w[s])) {
                pool_vars |> insert(w[s + 1])
            }
        } elif (opcode == uint(SpvOp.AccessChain) && cnt >= 3) {
            // result type(0), result id(1), base(2)
            if (key_exists(pool_vars, w[s + 2])) {
                n++
            }
        }
    }
    delete runtime_arrays
    delete pool_ptrs
    delete pool_vars
    return n
}
