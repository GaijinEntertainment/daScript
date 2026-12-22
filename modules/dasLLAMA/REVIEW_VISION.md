# dasLLAMA Vision Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_MEDIA.md`, `ARCHITECTURE_MEDIA_VISION.md`. Planned work: the `followup_<theme>.md` files beside
this file.

A vision family file is one `dasllama/dasllama_<family>.das` holding a single vision projector
family.

Span markers are the template text that opens and closes the media rows - the `image_pre` /
`image_post` or `audio_pre` / `audio_post` fields of a `ChatTemplate`.

**A GEMM in a vision family file that does not go through an `mm_*` or `*_mm*` function of
`dasllama/dasllama_tower.das` or `matmul_q8q8_batch` (`dasllama/dasllama_math.das`) is a defect, a
hand-written dot-product loop included.**

**A per-encode buffer in `dasllama/dasllama_vision_embedder.das` or a vision family file whose
size follows the input - patch count, pixel count, clip frames - is a defect without
`@exact_size` on its declaration.**

**A buffer in `dasllama/dasllama_vision_embedder.das` or a vision family file that outlives one
encode and is reused by the next (a state field, a module global) is a defect unless `@scratch`,
or `@pool` when the next encode reads what this one left, sits on its declaration or on the
parameter of every callee that grows it.**

**A debug or profiling code path in `dasllama/dasllama_vision_embedder.das` or a vision family
file that is not `[cold_path]` is a defect.**

**A vision family file takes every clamp bound from `read_clamp`, never from a literal.**

**A vision family file whose forward applies no clamp at all, and whose opening `//!` doc block
does not say so, is a defect.**

**A diff that puts a vision family's `set_*` runtime knob, or the module global it writes,
anywhere but that family's file is a defect.**

**A decoder family (`dasllama/dasllama_arch_<family>.das`) gaining support for a media kind through
an encoder that takes span markers (for audio, one whose `audio_span_bare` is false) adds that kind's
span markers to that family's chat template, never to another family's; a diff whose test, tutorial,
document or PR text states that a family serves a media kind through such an encoder while that
family's chat template or vocab lacks the kind's markers is a defect.**

**A media splice's rows reaching the layer stack as more than one `forward_prefill_embd` call, or as
row chunks inside one call, is a defect** - the span bounds are counted from the start of the call,
so a boundary inside the span changes the mask. The call stays one when a driver hands all of it
to the CPU loop or splits its command buffers per layer, and when the call carries the text tokens
around the span.

**A diff that adds or changes a session kind or an admission mode of the in-process scheduler
(`modules/dasLLAMA_LLM/dasllama_llm/dasllama_scheduler.das`) that a stream carrying decoded media can reach either serves
that stream on it or refuses it at admission - a path that admits such a stream and then
panics, or drops its rows, is a defect.**

**A media splice written, where the media rows join the prompt's tokens, as anything other than
two token spans plus a row block is a defect, everywhere the splice appears** - the two-span form
is what keeps BPE merges from crossing the media.

**A diff that changes the media row-block shape - the encoder's embedding rows a scheduler
request carries in `media_embd` - also updates, in the same change, every file that fills or
reads a `media_embd`.**

**A diff that adds, in any `dasllama/` file, code that feeds a media kind's rows into the layer
stack other than through `forward_prefill_embd` is a defect, a second copy of the prefill layer
loop included** - write a new `eval_embd_span*` function that calls `forward_prefill_embd` instead.
