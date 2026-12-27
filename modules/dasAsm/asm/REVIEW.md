# dasAsm asm Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`../ARCHITECTURE.md`. Planned work: `../LEDGER.md`.

**A diff that adds or changes a handler - a function that lowers the call of one builtin and takes
registers of the pool through `own`, `pool_reg` or `pool_own` - never leaves it holding more than
four float registers of the pool at once, counted through every helper it calls - keep a value in
xmm0 or xmm1, or reuse a register whose value is spent.** Windows leaves a float four registers
of the pool, and the fifth take fails the function there.

**A diff that adds a handler, or a branch to one, adds in the same change an exported function to
`../tests/test_jit_x64_intrin.das` or `../tests/test_jit_x64_lanes.das` whose run reaches it.**
Those two files compile every exported function for Windows on any host, the one run that shows
an author on Linux or a Mac what the Windows registers allow.

**A diff that adds or changes a handler, or a helper that handlers call such as `times_plus` and
`polynomial`, emits an FMA instruction for a `mad` or a `v_madd`, `v_nmsub` or `v_msub` step only
where the frame is `fused`, and a separate product and sum where it is not.** Strict code gives
one answer on each PC (`../ARCHITECTURE.md#strict-math`).
