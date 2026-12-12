# dasLLAMA image rail Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_IMAGE.md`, `ARCHITECTURE_IMAGE_SERVING.md`, `ARCHITECTURE_IMAGE_LEDGER.md`. Planned work: the
`followup_<theme>.md` files beside this file.

A mint is the step that builds a `.dlim` image from a source file; a flavor is the
backend-and-layout variant an image is baked for, one part of its identity.

**A diff that moves or re-means the `.dlim` header's first two words - the magic number and the
version - or changes their byte layout, updates `examples/dasLLAMA/wasm/mint_models.py` in the
same change.** That script reads both words at their offsets to gate a browser deploy, and no
compile catches it when they move; a bump of the version's value needs nothing there.

A home is one of the four serving backends - the CPU, Vulkan, CUDA, Metal. Each home has its own
image, in the layout that home's kernels read; the host half of a discrete home reads that home's
image through the row-major CPU kernels.

**A `.dlim` is served as stored: code that runs at load, arm, re-arm or serve never repacks,
re-interleaves, requantizes, widens, narrows, folds, permutes or gathers an image's weight bytes
into another layout - copying them onto a device or into a pool is the only move.** Going live is
`parse_image` pointing a live carrier's planes into the mapped `.dlim`
(`ARCHITECTURE_IMAGE_SERVING.md#serving-image-copy-only`).

**A home's weight bytes are built from the source file only: a diff never builds one home's bytes
out of another home's planes or image.** Loading the CPU's planes and then gathering them for a
device, or packing them into the Metal blob, is that defect.

**Code that reads one home's layout and writes another's is a defect by existing, whoever calls
it: a diff never adds such a function, an arm of one, or a caller of one, and a diff that removes
the last caller removes the function.** The mint's writers read the source file's own block
order.

**A function that writes weight bytes from one layout into another carries
`[mint_only(description = "this converts <what> into <what>")]`, and a function that is a mint -
it writes one home's image or lane off the source file - carries
`[mint_only(root = true, description = ...)]`; a diff never puts either on a function that runs
when an existing image is loaded, attached, re-armed or served.** A root that runs only where the
source file is read and no image is mapped is a mint. A root is callable and addressable from
anywhere; the compiler refuses a call of a non-root `[mint_only]` function, or its address taken,
from any function without the annotation, except from code that runs on no load path: this
module's `tests/`, `harness/` and `benchmarks/`, and the test files and `tests/` folders of
`utils/dasllama-server` and `utils/dasllama-convert`
(`ARCHITECTURE_IMAGE_SERVING.md#serving-image-mint-only`). **A dasLLAMA engine file
never sets `options lint = false`:** the address-take half of that check runs in the lint pass.

**A weight is converted once, in the mint: source tensor to the home's layout.** A mint pass that
writes a form a later pass of the same mint undoes - a scale widened and then narrowed, an
interleave applied and then removed - is a defect, and so is a requantization anywhere but the
mint.

**A load with no image on disk mints into memory and then serves that image.**

**A load asked for a home serves that home or fails naming the reason: serving another home in
its place - the CPU where a GPU home was asked, a CPU image where a GPU image was asked, one GPU
home's driver where another GPU home was asked - is a defect, and so is a source format the mint
has no reader for.** The reader is written in the change that meets the format.

**A device seat is registered under its home and serves only when that home is the one asked: a
diff never registers a driver as "the GPU" with no home named, and a carrier whose asked home has
no driver fails the load naming the home asked and the home that has one.**

**An image is opened by its own home alone: every loader checks the image's lane against the home
asked before it reads a plane, and refuses any other image naming both - a diff never adds a load,
an attach or a flavor pick that takes another home's image and converts, gathers or serves it.**

**With a GPU home asked for, every product of activations with a weight plane - a decode step, a
prefill of any length, a tower encode, a decoder step - runs on that home or fails naming the
reason, at the load where the reason is knowable there: a diff never adds a path, a mode, a
decline or a rail that runs one on the CPU instead.** Work that multiplies no weight plane -
sampling, token selection, the tokenizer, strings - runs wherever it is faster, and so do the two
pre-processing models that sit outside a carrier's bulk: the streaming VAD and the stress-marking
BERT are CPU carriers whatever home is asked. A discrete home's host half computing the MoE
experts it holds is that home serving. An env knob or setter that asks
for a CPU arm by name is not this defect while its arm reads the same image.

**One loaded model holds a weight in one layout: a diff never keeps a second layout of a weight
beside the one its home serves.**

**A diff that adds a weight carrier - anything that reads weights from a file and serves
inference from them - serves it from its `.dlim`, minted first where it is missing, or records it
in `ARCHITECTURE_IMAGE_LEDGER.md` as a carrier served without an image, in the same change.** The ledger's place among the image's readers:
`ARCHITECTURE_IMAGE_SERVING.md#serving-image-carriers`.

**A weight carrier the image rail serves becomes live only through `build_image` and
`parse_image` in `dasllama/dasllama_image.das`, and releases its image backing only through
`image_backing_release` in the carrier's `finalize`.**

**A struct an image stores as its bytes - the element of an array field the image walk writes as
a plane, or a record a device-block piece carries - declares every byte: each alignment gap is a
field its constructor zeroes, never padding the compiler leaves.** Undeclared padding carries what
the building stack held, so one input mints different bytes from run to run and the file holds
process memory.

**A second mint path - per family, per format, or per backend - is a defect even where its
output is identical - add the family, format or backend to the existing mint instead.**

**A decoder mint never materializes the whole image in memory: it sizes the image before
writing the first byte and writes each plane as it is produced.** A decoder mint is the mint of
an LLM decoder model, not of a tower or embedder carrier. A mint that is slower in exchange for
a lower peak is correct.

**A decoder mint never holds two copies of the carrier: the planar model it streamed from is
released before the written image is mapped, and a save declined before it consumed a plane
serves the streamed build from memory instead of reloading.**

**A diff that adds or changes a plane hook - a block passed to `cache_via_image_staged_hooked`,
`save_image_to_file` or `chunk_rail` - passes as `extra` the `section_bytes` of each section the
hook writes for a field the carrier holds empty, minus the `section_bytes` of each carrier plane
the hook declines to write, minus, for each carrier plane the hook writes smaller than the carrier
holds it, the bytes by which it is smaller - each count computed by the function that decides what
the writer appends; an estimate or a bound there is a defect.** The memory sink allocates the reserve, and
`build_image` asserts it against what the walk wrote.

**A staged carrier mint (`cache_via_image_staged`) meeting a source file at or past 1 GiB
either refuses it or streams it the way a decoder mint does.** A refusal names that file. The
staged form holds source and image at once, and this rule caps that doubled peak.

**A path that reinterprets a mismatched image, or widens an identity so that an image matches a
load whose plane bytes would differ from the image's, is a defect.** Anything that changes what
an image contains - the box profile, the knobs, the flavor - goes into `image_identity`, the string
the header bakes, not only into the image path, and a head that rides the load goes into the
header's head record, which the load re-checks (`ARCHITECTURE_IMAGE.md#image-identity-head-fold`);
a mismatch declines loudly.

**An image save at the `image_path_for` path deletes its own lane's images whose identity no longer
matches, and any image
the verdicts prove garbage in any lane - BROKEN, version-stale, or a stale layout of a family
this process registered.** A lane is the last dot-separated segment of the file name before
`.dlim`; a hash-named legacy image's lane is its identity's (quant, tag) pair.

**A deletion an image save makes of any other image - a current image of another flavor or another
family, another lane's image whatever its identity, or one whose family this process cannot
recompute - is a defect.** The explicit GC (`dlim_clean_`, the converter's `--clean`, the server's
boot) deletes the same garbage, a hash-named legacy image of another identity, and every image whose
source file, or the split head its header records, was replaced (verdict `STALE source`, whatever
its lane or identity), and never a lane-named image of another identity whose source still matches
and whose recorded head, when it records one, still matches; a save's GC keeps a `STALE source`
image because the original file may be restored to that path.

**A diff that adds a segment to `image_lane_name` or a field to the identity records in
`ARCHITECTURE_IMAGE.md#image-lane-name` whether the knob coexists (a lane segment AND an identity
element) or supersedes (the identity alone), and a lane segment lands only on the flavors whose
identity carries the same knob.** A lane segment for a superseding knob leaves dead images no
save reaps; an identity-only spelling of a coexisting knob re-mints on every switch; a segment on
a flavor whose identity lacks the knob mints the same bytes twice.

**A plane split that follows the source FILE rather than a runtime knob takes ONE image tag**,
with the meta flags describing the layout - a per-tensor type split is not a second flavor.

**A plane the target platform or config never reads is not written into the image - the mint
decides that, not the load.**

**The path a load looks up a flavor's image at comes only from `image_path_for`, and every flavor
tag is registered through `register_image_family_tag` or `register_image_flavor_tag`; building that
path any other way, or using an unregistered tag, is a defect.**

**A family registers its tag config-free - `register_image_family_tag(tag, config_free = true)`,
or `register_image_flavor_tag(tag, lane)`, whose default is config-free - when every box property
(a backend pin, a tune state, a lane width, the target's row form) that shapes its plane bytes is
spelled in the config-free identity (`image_config_for`), and passes `config_free = false` to either
otherwise.** A config-bound identity on a family that no unspelled property
shapes bakes one image per tune state and reaps the others on every switch; a config-free identity
on a family an unspelled property shapes serves the wrong bytes once that property changes.

**A diff that changes what an image at an UNCHANGED path contains - a moved byte, a re-meaning of a
serialized field, a serializer body change - and adds or drops no field of the struct THAT image's
meta serializes, or of one that struct nests, bumps `IMAGE_VERSION` (`dasllama/dasllama_image.das`)
in the same change.** An added or dropped field moves `layout_fingerprint()` and the load
refuses that image; any other change leaves a stale image valid and serving a different model.

**A diff that adds or drops a field of a struct an image's meta serializes, or of one that struct
nests, and whose every other image change is that field's own serializer line, leaves
`IMAGE_VERSION` unbumped.** The layout fingerprint already refuses that family's stale images; a
bump re-mints every family's.

**A diff that adds or changes a function a closure member calls to set the order, offset or size
of a piece's or a plane's bytes, or whether a piece is written - not their values - adds it to
`REVIEW.das`'s `LAYOUT_HELPERS` in the same change, unless the layout-stamp closure holds it.** The
closure is every top-level definition under `dasllama/` that is a `serialize*` taking an `Archive`,
`build_image`, `parse_image`, a `*_bake` or `*_bake_into`, a `*_prepare` of
`dasllama/dasllama_tts_blocks.das`, a
`LAYOUT_HELPERS` entry, or a `LAYOUT_CONSTANTS` declaration line.

**A diff that takes a function out of the layout-stamp closure - deleting it, renaming it, or
changing it so it no longer qualifies - names it in the PR body with the closure member its bytes
moved to, or as one that places no image bytes; a function it names neither way owes, for each
family and lane it reached, the `IMAGE_VERSION` bump or the byte compare.**

**A diff that re-stamps `REVIEW.das`'s `IMAGE_LAYOUT_STAMP_HASH` without bumping `IMAGE_VERSION`
carries in the PR body a byte compare of the `.dlim` minted before and after the change for each
family and lane a changed closure member reaches at an unchanged path, where the struct that
family's image meta serializes, and every struct it nests, gains or loses no field.**

**A diff that adds a family or a flavor whose images live at new paths and re-stamps
`IMAGE_LAYOUT_STAMP_HASH` names in the PR body every closure member it adds.**

**Weakening a meta field-count tripwire - a `verify(count_meta_fields(x) == K)` in a `dasllama/`
file - is a defect: deleting the verify, or changing `K` without adding or dropping the matching
field in the serializer that holds the verify.** A raised `K` with no serializer line leaves that
field out of every image, and a serializer with no tripwire reads a forgotten field back as zero on
every load.

**A decline on any sink an image save writes through - a sink is the file or the memory buffer
the save writes its bytes into - wherever that code lives, never fails the load: warn, and serve
what is still whole - the image already built in memory, or the carrier as loaded.**

**A bounds check on an image section or the meta blob in `dasllama/dasllama_image.das` is
written `bytes > msize || off > msize - bytes`, never `off + bytes > msize`, which wraps.**

**A diff that stores a weight region of the form that serves the file's own planes unconverted in
an element type other than its SOURCE tensors' is a defect - keep the source tensors' type.** A
converted form a site reads by default is `REVIEW_KQ_FORMATS.md`'s to judge: a diff whose store
is one also applies that checklist. A weight
region is the set of source tensors a carrier stores in one plane (a block stack, a
merger/projector).

**A weight region whose source tensors disagree on element type is refused in a message naming
the offending tensor and both element types.**

**A diff that makes a serving form PERSIST a converted form of the file's planes - by adding the
form or by changing one - gives it its own flavor under its own image identity, and serving such a
form under another flavor's identity is a defect.** A persisted form is one an image could carry;
a conversion made and dropped inside one forward pass persists nothing and is not such a form.

**A load that picks a persisted converted form and does not print the picked form after the pick
is a defect.**

