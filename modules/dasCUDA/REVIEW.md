# dasCUDA Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE.md`, `ARCHITECTURE_EMIT.md`, `ARCHITECTURE_EMIT_TILES.md`. Planned work: `LEDGER.md`.

**A diff that changes a `[cuda_kernel]` body, a function a `[cuda_kernel]` body calls, what
`cuda/cuda_emit.das` writes, a launch of an emitted kernel or the size of a buffer it reads, or adds
a comment, document line or assert claiming what emitted CUDA C holds, applies
`modules/REVIEW_SHADER_EMITTERS.md` too.**

**A new or changed extern in `cuda/cuda_driver.das`, or a new public symbol, or a public function
whose behaviour changes, in `cuda/das_cuda_boost.das`, ships a host-side test under `tests/cuda/`
(repo root) in the same change.**

**A diff that adds an extern to `cuda/cuda_driver.das` sets its `name=` to the `_v2` export where
the driver API header's `#define` maps the API to one; the das name stays unsuffixed.** The
unsuffixed export is an older entry point the library may stop exporting.

**A diff that adds an extern to `cuda/cuda_driver.das` gives it the same `windows_library` and
`linux_library` candidate lists as the other externs of the same library.**

**Never add a C++ source under this module beside `src/dasCUDA.cpp`
(`ARCHITECTURE.md#cuda-witness-module`), and never bind a function in `src/dasCUDA.cpp` - bind a
driver or toolkit entry point through a dasbind `[extern(late)]` instead.**

**Never bind managed memory (`cuMemAllocManaged`) and never return a device address as a host
pointer - bytes move through `cuda_memcpy_*` and `cuda_memset_d8`, and a host-visible block is
the mapped pair `cuda_mem_alloc_host_mapped` hands back.**

**A diff that changes how `cuda_launch` hands the parameter space to the driver keeps the bytes
of the struct passed as `params` - its fields in the kernel's parameter order at natural
alignment - as the kernel's whole parameter space.** The emitter writes the kernel signature to
that layout.

**A diff that changes what a `cubin_cache_key` overload hashes - the `|`-separated string it passes
to `sha256_hex` (a field added, dropped, reordered or re-spelled) or a value it supplies to the
overload that builds it - names in the PR body that change and why a cubin compiled before the
change cannot be served after it.**

**A diff that makes `cuda/cuda_emit.das` write a new text form - a construct, an operand type, or
a new spelling of an existing construct - records that form through `census_kind` under a kind no
other form records.** Two forms sharing one kind let either go untested.

**A diff that adds or changes a `census_kind` call in `cuda/cuda_emit.das` adds every kind that
call can produce for a kernel the emitter accepts to `declared_cuda_census`
(`tests/cuda/_cuda_common.das`, repo root) in the same change.** The census test fails a declared
kind no fixture emits, so declaring every reachable kind forces a fixture for each one.

**A diff that adds an emitter rejection a `[cuda_kernel]` body can reach, or changes a
rejection's text, adds a case to `tests/cuda/test_cuda_reject.das` (repo root) asserting a
substring of that text, in the same change.**

**A diff that changes the arithmetic, indexing or synchronization `cuda/cuda_emit.das` writes, or
makes it write a new such form, adds a case to `tests/cuda/test_cuda_oracle.das` (repo root)
comparing the device run of a kernel using the form with its CPU run - or, when a name the kernel
calls has an empty daslang body, with a reference the test computes.**

**Never hand-write a `__global__` entry point under this module, in a string or a `.cu` file - emit
it from a `[cuda_kernel]` body instead.**

**A diff that adds a name a `[cuda_kernel]` body can call whose daslang body the CUDA emitter never
compiles puts it, when SPIR-V has an op or GLSL builtin computing it for the name's operand types, in
`modules/dasSpirv/spirv/spirv_builtins.das` with its dasSpirv lowering, and otherwise in
`cuda/cuda_intrinsics.das` with a row at `ARCHITECTURE_EMIT.md#cuda-kernel-vocabulary-tiers`.** A kernel that calls a
`cuda_intrinsics` name compiles only for CUDA.

**A diff that changes the order of a device function's hidden parameters - the builtins and
members it takes after its own parameters - changes `hidden_params` and `hidden_args` in
`cuda/cuda_emit.das` together.** A change to only one of them still compiles on the das side and
fails only in NVRTC, which CI does not run.

**Weakening the descriptor census in `REVIEW.das` - the check that every `cuda/*.das` is
registered in `.das_module` and every name registered there exists on disk - is a defect.**
