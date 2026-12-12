# dasLLAMA GPU Kernel Body Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_GPU.md`, `ARCHITECTURE_GPU_RACE_SHAPES.md`, `ARCHITECTURE_GPU_PREFILL_WINDOW.md`. Planned work:
the `followup_<theme>.md` files beside this file.

**A kernel body that emits a function pointer or a vtable into the shader is a defect - splice
the choice at compile time instead.** A `class template` / `def abstract` / `def override`
splice is compile-time and conforms - check the emission, not the das spelling.

**A host-fixed branch inside a main loop whose deciding value is not a per-call extent
takes that value from a `@template_constant`, a literal or a module `let` - never a module `var`,
push constant, uniform or kargs (kernel-argument struct) field.** A host-fixed branch is a bound or
branch inside a main loop whose deciding value the host fixes before it records the dispatch: a
bounds guard, a tail guard, a nested loop's own bound, or an `[unroll]` count whose live iterations
run different bodies - not a main loop's own trip count. A per-call extent is a count, base or
stride the builder takes per dispatch - a `params=` name or a kargs field - that neither the
kernel's `requires=` contract nor a `@template_constant` fixes to one value. A main loop is any loop
whose trip count grows with the work one thread does.

**A host-fixed main-loop branch whose deciding value is a per-call extent is never stamped (baked
into the kernel as a `@template_constant` or literal): peel it (the full chunks run under the
stamped chunk bound, then one tail pass carries the guard), or, outside an `[unroll]` loop,
replace it with an index clamp that runs the guarded work on an index inside the extent and never
stores that iteration's result.** In an `[unroll]` loop a clamp costs what the branch saves.

**A diff that adds or changes, inside a `for [unroll_full]` loop of a Metal kernel, a read of a
kernel buffer argument whose effective index - through a local, or through the argument of an
accessor method - is a run-time base plus a constant offset of the loop variable takes the address
once outside the loop (`let p = unsafe(addr(buf[<base>]))`) and reads `unsafe(p[<offset>])`.**
`REVIEW.das` flags the same sum written directly in the index of a kernel in a
`dasllama/dasllama_metal_*.das` file, and weakening that check is a defect. The Metal compiler does
not fold a `uint` index sum into one address, so adjacent loads do not merge
(`ARCHITECTURE_GPU_PREFILL_WINDOW.md#kernel-load-addressing`).

**A diff that adds or changes a `[metal_dispatch]` kernel whose addressing assumes an alignment
of a value the builder receives - a `params=` name or a kargs field - declares each such
alignment as one `<lhs> % N` item in `requires =`, comma-separated.** An assumed alignment
includes a main loop stepping fixed-size chunks with no partial-last-chunk check, a vector-typed
view of a row (a float4 index of a stride) and a fixed-size run a lane loads; the generated
builder then trips on the first misaligned dispatch instead of silently reading into the next
row's bytes.

**A diff that adds or changes host code that declines misaligned shapes before dispatching a
kernel whose addressing assumes an alignment of a value the host binds - a `params=` name, a
kargs field or a `@uniform` field - gates each dispatch
site of that kernel on that site's own K - the extent the kernel's fixed-size chunk steps along, in
a loop or across invocations; one gate shared by several sites conforms only when it tests every one
of those sites' K.** Routing a misaligned shape to another kernel form (a kernel class or a template instance) that
serves it counts as declining it for the kernel this gate protects.

**A site's alignment gate on a value that site uses only as its K divides by the chunk its
kernel steps along K, or by the multiple of that chunk the site's split of K across dispatches
forces.** A gate that checks less than the kernel's chunk silently drops a tail; a gate that
checks more than the site's own split forces never sees a shape the kernel could serve. A divisor
the source weight format forces is a check that the weights are well-formed, not an alignment
gate; where it differs from the kernel chunk the site keeps it as a separate check next to the
kernel-chunk gate.

**A value that dispatch sites read in more than one role - K at one, the output extent at another -
is gated, at every one of those sites, on the least common multiple of the divisors each role
requires.** A gate at one role's divisor
admits a shape that misaligns the other role's kernel, which then drops that site's tail.

**A diff that annotates a kernel class with `[metal_kernel(float_a_ok=true)]` names in the PR
description the `ARCHITECTURE_GPU_RACE_SHAPES.md#tensor-gemm-shapes-that-measured-out-m5` line
whose stated property covers the class, or adds that line in the same change.** A float
`matmul2d` A operand keeps the op off its native fast path; the section is the ledger of the
shapes that accept the slower path deliberately.

**Never threadgroup-stage a `matmul2d` operand whose staged form matches its stored form -
stream it from device instead.** A dequant, a transpose, or a layout or element-type change
makes the forms differ. A staged pass-through costs the op more than the reads it saves.

**A diff that adds or changes a loop filling a `@workgroup` tile computes each lane's tile
address (where the lane writes in the tile) from the lane's slot index, compile-time values and the
workgroup size, as a consecutive run of elements per lane or a stride whose every step advances
every lane by the same constant or by the workgroup size - never from a div or mod whose dividend
and divisor are both run-time values.** The slot index steps by one from lane to lane. The
workgroup size is a run-time value; an `[unroll_full]` loop's counter is a compile-time value.

**Never decide a row's validity or owner in the bucket-ordered buffer (the routed rows sorted so
each expert's rows form one contiguous run, a bucket) by scanning the per-bucket base and count
arrays, nor by testing the row against the pad sentinel `0xFFFFFFFF` - read the row's per-row
bucket entry, the one the bucket-building kernel writes, and for validity compare that entry with
the live entry count (positions x experts per token, `npos * nk`) - or, in a tile whose workgroup
id names its expert, compare the row's index within its bucket with that expert's count.** The
scan repeats
on every thread of every row's threadgroup and grows with the bucket count; rows past the last
expert's written tail hold stale pool bytes, not the sentinel, and an equality test sends their
token index out of bounds.

**A kernel body that folds one plain float sum or max (no compensation term, no index carried
alongside) over every lane of its workgroup by hand - a shuffle loop that halves the lane distance
each step, a lane-0 loop over a `@workgroup` array, one `@workgroup` value that one lane writes and
every lane reads - is a defect: a Metal kernel class that derives no `GkWgReduce` calls
`tg_sum_all` / `tg_max_all` over its own `@workgroup` array, and every other kernel class or class
template derives `GkWgReduce`, through any chain of bases, and calls the fold methods its bases
carry (`GkWgReduce`'s `wg_sum_into`, `wg_max_into`, `wg_rms_inv_into`; `MetalTgReduceBase`'s
`tg_sum`, `tg_max`, `tg_rms_inv`; `WgReduceBase`'s `wg_sum`, `wg_max`, `wg_rms_inv`).** A fold
into more than one result - separate sums over parts of the workgroup - is not one value;
`ARCHITECTURE_GPU.md#gpu-backends` names the bodies that fold that way.

**A kernel body that runs two folds in a row - two calls among `tg_sum_all`, `tg_max_all` and the
fold methods of `MetalTgReduceBase`, `WgReduceBase` and `GkWgReduce`, or one such call inside a
loop - whose writes land in the same `@workgroup` elements (the same array, or the same slot of an
array a slot argument indexes) puts a `barrier()` between them - or passes the other slot.** A fold
carries one barrier, so a thread still summing the first fold's partials reads the second's writes.

**Never put an op every lane of its exchange set must reach together - a `barrier()`, a cooperative
matrix op (a Metal simdgroup matrix op, a KHR or NV cooperative-matrix load, store, multiply-add or
convert), a subgroup shuffle, vote, ballot or reduction, or a call to a function that runs one,
directly or through its callees - behind an early `return`, a loop or a branch decided by a value
that can differ between lanes of the op's exchange set - gate or bound it with a value equal across that set, or
hoist the op out.** The exchange set is the lanes the op reads: the workgroup for a barrier, the
op's declared scope for a cooperative matrix op (the simdgroup, the subgroup, the workgroup for NV
cm2), the subgroup for a vote, ballot or reduction, the partner lanes a shuffle reads, and for a
call the widest set among the ops it reaches. Whether a value differs between lanes is judged at
every subgroup width the kernel's pipeline can run at - a Vulkan pipeline runs pinned or at the
device's own width. A lane that exits early, or reaches the op a
different number of times, leaves the set unable to complete it.

**An encoder that dispatches a kernel form (a kernel class or a template instance) indexing a
device buffer by a host-chosen count or base offset, in a walk with no bounds or tail guard or a
walk bounded by a `@template_constant` or literal, sizes that buffer to the walk's last address.**
A dimension the class's `requires =` contract names needs no padded buffer, because the builder
rejects the misaligned shape; an unchecked claim that an extent divides evenly does not remove the
padding duty. A walk that rounds the extent up to whole chunks reads past the
live extent, and one read of stale bytes in a shared tile corrupts real rows.

**An encoder that dispatches a kernel form whose `@workgroup` stage is sized by a literal, and
indexed by a host-chosen count or base offset that can reach past the literal - no guard in the
body clamps the index under it - declines a shape larger than that literal in the dispatching code
before the dispatch is recorded.** Workgroup memory has no bounds check, so an
index past the literal reads or writes another stage's bytes.

**Never let a pad - an element the dispatch producing the buffer did not write, at a position the
reduction walks: a row past the buffer's live count when the reduction runs down rows, or a column
past a row's live width when it runs along a row - reach a `matmul2d` operand, a staged cooperative
tile, or a cooperative-matrix load that reads straight from a device buffer (any `coopmatLoad*`
call, on every backend that emits it); stage it as zero, or bound the walk at the live extent of
that axis.** A pad holds recycled pool bytes, so it multiplies stale values (NaN included) into every
live output row.
