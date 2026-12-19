# Dead code - follow-up work

Planned removal of kernel shapes, constants and fields that no serving path needs any more.

Rules: `REVIEW_FOLLOWUP.md`.

# CUDA

## Replaced CUDA shapes stay behind alt bits

**Code:** `DASLLAMA_CUDA_ALT` and the `CUD_ALT_*` bits (`dasllama/dasllama_cuda_decode.das`,
`dasllama/dasllama_cuda_classes.das`); `moe_rail_staged`, `moe_rail_expert_jobs` (`dasllama/dasllama_env.das`).
**Problem:** Each alt bit puts back a kernel shape a default replaced, and the host rail's three partitionings (staged,
expert jobs, the pass pair) stay as arms that no race has ranked.
**Done when:** each replaced shape is raced in one process against its default and deleted with its bit, and each rail
partitioning is raced, the winner the default and the losers deleted.

# Shared GPU kernels

## Kernel constants every stamp sets alike

**Code:** `GkQknRopeKv` (`LANES`, `EPT`), `GkPostAddLnArgs` (`rows`) in `dasllama/dasllama_gpu_kernels_common.das`;
`KqCm2BatchT` (`DECVEC`), `gemv_grid_fmt` in `dasllama/dasllama_gpu_kernels_discrete.das`.
**Problem:** Every `GkQknRopeKv` stamp keeps one lane count and one pair a thread, no kernel reads the `rows` field of
`GkPostAddLnArgs`, no stamp sets `DECVEC` off, and `gemv_grid_fmt` leaves out the iq3s the CPU grid list carries.
**Done when:** each constant and field is deleted with its branches, and the iq3s lane rule is changed only after a
race on it.

## The act code rides as a push constant

**Code:** `ActArgs` (`act`), `ActRqT`, `ActF16T` (`dasllama/dasllama_gpu_kernels_discrete.das`);
`REVIEW_GPU_KERNEL_CLASSES.md`.
**Problem:** The activation code is fixed per stamp, yet the act kernels read it from a push-constant field in their
main loop.
**Done when:** the act code is a template constant of each act stamp and the `act` field of `ActArgs` is gone.

# Vulkan

## Flash KHR stamps inherit an unread step

**Code:** `FaT` (`BC`) in `dasllama/dasllama_gpu_kernels_discrete.das`, the `fa_khr_*` stamps.
**Problem:** `FaT` declares the cm2 arm's K/V step `BC`, and every KHR stamp inherits it though its arm never reads it;
the arms share one `run` because the SPIR-V emitter does not inline a device-side method call.
**Done when:** the emitter inlines device-side calls, each arm is a method on its own template, and `BC` lives on the
cm2 arm alone.

# Metal

## Unreached Metal stamps stay compiled

**Code:** the `[metal_dispatch]` builders of `dasllama/dasllama_metal_kernels.das`, `KERNEL_CENSUS.das`.
**Problem:** The census proves a stamp is referenced, not that a serving path reaches it, so stamps behind a gate, a
knob or a model shape no stocked carrier takes stay compiled, tested and maintained.
**Done when:** each stamp's dispatch predicate is audited, and each stamp either has a carrier that reaches it or is
deleted with its kernel cell and its builder.

# CPU kernels

## The k-group-8 Q8 plane has no perm that asks for it

**Code:** the `colw == 8` arm of `repack_columns` (`dasllama/dasllama_repack.das`), the `kgv == 8` arm of the MXFP4
expand (`dasllama/dasllama_blocks.das`), the `kgroup == 8` arm of `put_grp_levels8`
(`dasllama/dasllama_math_gen_b32.das`) and the k-group-8 read of `q8q8_token_grp_generic`
(`dasllama/dasllama_math_gen_q8.das`), and the k-group-8 cases of `tests/test_repack.das`.
**Problem:** `q8q8_kgroup_template` answers 4 on every perm, so no stamp mints or reads a plane with eight K bytes a
group, and the arms stay compiled and tested.
**Done when:** no stored serving image is shown to carry a k-group-8 plane, and the arms and their cases are deleted.

