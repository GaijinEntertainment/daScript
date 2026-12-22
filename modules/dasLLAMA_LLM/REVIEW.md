# dasLLAMA_LLM Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc: `ARCHITECTURE.md`.

**A family folder never requires another family's folder, and code two families run never takes a model, a session or a
config: it takes buffers, shapes, formats and tokens.** A driver repeated in two families is not a finding.

**A family allocates everything a served model needs at load, and nothing grows while it serves.**

**A family that cannot serve a model on the asked device refuses at load with the reason: it never falls back to another
device or driver, and never refuses a stream mid-reply for a limit it knew at load.**

**A kernel's test loads no model file.**

**A diff that adds a member to `LlmModel` or `LlmFamily` names the server request that reaches it.**
