# dasLLAMA Weight-Format Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_ENGINE_FORMATS.md`, `ARCHITECTURE_ENGINE_FORMATS_TERMS.md`, `ARCHITECTURE_CPU_KERNELS.md`,
`ARCHITECTURE_GPU_ASYMMETRIES.md`, `ARCHITECTURE_GPU_QUANT_PLANES.md`, `ARCHITECTURE_MEASUREMENT.md`,
`ARCHITECTURE_CPU_KERNELS_TEMPLATES.md`. Planned work: the `followup_<theme>.md` files beside this file.

**A diff that adds or changes a function in `dasllama/` that maps a format id - the int a
CPU kernel entry or reference body takes as its format parameter (`kq_schema_id`) - or a format slot - the
`int(KqFmt)` the GPU drivers carry - to a `KqFmt`, a per-format value or a per-format predicate
through its own table or branch is a defect - resolve an id through `kq_fmt_of_id`
(`dasllama/dasllama_kqformat.das`: the panicking overload `kq_fmt_of_id(id, what)`, or the `bool`
overload with the caller panicking when it returns false) or an id-taking accessor (`kq_qsb(int)` /
`kq_ssb(int)`, `dasllama/dasllama_gemm_schema.das`), and a slot through `kq_fmt_of_slot` or a
slot-taking accessor (`kq_sb(int)`, `kq_unit(int)`).**

**A diff that adds or changes a function in `dasllama/` that picks among the per-format functions
or kernel stamps of two or more `KqFmt` members other than `KqFmt.q8`, through its own table or
branch over a format id, a format slot, or a `KqFmt` other than the `fmt` a stamp binds in a
`dasllama/dasllama_gemm_*.das` function, is a defect - generate the arms with `kq_fmt_stamp` or
`kq_tile_stamp` (`dasllama/dasllama_kqformat.das`) instead.**

**A diff that adds or changes a branch ladder over the `fmt` a stamp binds, in a `dasllama/dasllama_gemm_*.das`
function, that returns a per-format number or table ends it in an arm that calls `kq_ladder_unnamed(fmt)`, never in
a member's value (`ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-format-ladder`).** A last arm that returns a
value serves a member no arm names with another member's number, and the stamp compiles.

**Narrowing `check_kq_form_matrix` (`REVIEW.das`;
`ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-form-matrix`) is a defect.**

**A diff that changes when a Metal MoE format takes its tensor-op twin over its base kernel of
the same form - in `metal_moe_kq_twin_pick` or a per-format condition beside it, by the window's
mean rows per expert, the K width, or this machine's race winner - makes the identical edit for
every `KqFmt` member of that format's `moe_mm` / `moe_mm_split` stamp family, at every K width
the member's twin can run, in that diff.** When two formats'
picks differ, a timing compared across them measures one format's base kernel against the other's
tensor twin, not the two formats' kernels.

**A diff that writes in host code (any code but a GPU kernel body), on any line it adds, edits or
re-indents, outside a definition home, a kernel builder's `requires =` string and a test's
expected-message text, a literal standing for a per-format quantity of a `KqFmt` member, in any
unit (words, halves, superblocks) or as its log2 (a shift) - a number derived from several formats'
sizes included - is a
defect: read it through a `KqFmt` accessor
(`kq_elems`, `kq_disk_bytes`, ...), through `kq_qsb` / `kq_ssb` on a format id, or through a named
constant a definition home declares, declared there in the same change when none exists.** The
definition homes are `dasllama/dasllama_kqformat.das`, the `ggml_type_bytes` table
(`dasllama/dasllama_gguf.das`), the `Q8_*` constants of `dasllama/dasllama_gemm_schema.das`, a
GPU kernel class's `@template_constant`s and the pins of `tests/test_kqformat.das`.

**A diff that writes a literal integer into a kernel builder's `requires =` alignment string pins
it against the format's block length in `tests/test_kqformat.das` in the same change** - the lens
accepts no name there.

**A diff that adds a bare literal standing for a per-format quantity of a `KqFmt` member to a GPU
kernel body whose emitted kernel source the diff changes is a defect - read it through a
`@template_constant` declared on the shared base of its class family, or on the class when it has
none.** A body moved with its emitted source identical is proven unchanged and keeps its literals;
a rewrite in the same diff would hide a changed one.

**A diff that declares, on a GPU kernel class, a `@template_constant` holding a per-format
quantity of a `KqFmt` member pins its value against the format's `kq_desc` row in
`tests/test_kqformat.das` in the same change.**

**A diff that adds or changes a `kq_desc` row (`dasllama/dasllama_kqformat.das`) or a
`ggml_type_bytes` entry (`dasllama/dasllama_gguf.das`) lands the row's pins in
`tests/test_kqformat.das` in the same change - its literal strides, id, stream code and enum
value, and its `disk_bytes` inside the walk that checks every row against `ggml_type_bytes`.**
Narrowing the row's literal pins or the `ggml_type_bytes` walk is a defect.

Terms the rules below use (`ARCHITECTURE_ENGINE_FORMATS_TERMS.md#kq-format-terms`): a site is a
weight plane a backend's serving call reads; a weight format is the disk type of the site's source
tensors, quantized or float; a lever is an env knob or setter that
changes a site's form; a served form is a value-exact re-encoding of the disk values with no wider
element type; a converted copy is a site's weights in another form, not a served form, that
outlives the call or window or reaches the `.dlim`.

**A diff that makes a site read a weight format through a converted copy, or hands a GPU site to
the CPU's kernels, on a run with every lever at its default, where no knob's other setting serves
the file's format as stored at that site on that backend's kernels, is a defect - add that
backend's kernels for the format at the site instead, or that knob.** The ledgers of converted copies that a default run
reads are `ARCHITECTURE_ENGINE_FORMATS.md#the-load-and-image-rail` and `#kq-token-table`. A flavor pick (a GPU family's
`*_serves_model`) that declines the GPU image at load, with the device present, does one or the
other at every site the image covers - the load maps the CPU image or another lane's converted
copy - whatever it logs; a tower chain's encode decline that refuses the call (`tower_cpu_refuse`)
does neither.

**A diff that makes a converted copy a site's default form behind a knob also makes the load print
the form it picked, in the same change.**

**A diff that adds or widens a fused kernel form stamps it for every weight format the unfused path serves at
the same sites - a fused form serving some of those formats and not others is a defect.** A fused form is one
dispatch doing what the unfused path does in several - a norm in a product's prologue, a residual add in its
epilogue, a gate and an up with their activation.

**A diff that adds a site, adds a backend's serving call to a site, or changes which `KqFmt`
members a site serves, serves at it, on each backend whose serving call reaches the site, in the
same change, every `KqFmt` member whose block length divides the site's row length (256 for a
superblock member, 32 for a per-32 member) and that the diff does not refuse for that site (on
the CPU) or decline for it (on a GPU backend).** A
site that serves only the formats its author's files carried converts the rest without saying so,
and the first file in another format fails or converts at load with no message naming the site.

**A diff that leaves a `KqFmt` member unserved at a site the CPU's serving call reaches makes the
load refuse that plane, with a reason naming the site and the `KqFmt` member (not the disk type).**

**A diff that leaves a `KqFmt` member unserved at a site a GPU backend's serving call reaches
declines it with a reason naming the site and the `KqFmt` member (not the disk type) - in the
backend's flavor pick (its `*_serves_model`) at load for a family with a GPU image, in its chain at
encode for a chain with none.** A GPU image never runs on the CPU, so a decline at encode can only
refuse the call; a decline at load lets the load map the CPU image.

**A diff that makes the load accept a `.scale` tensor - a per-plane dequant factor stored beside a
weight tensor - at a site makes each backend whose serving call reaches the site apply that factor
in the same change, or makes the load decline the plane on that backend with a reason naming the
site and the member.** A backend that reads the plane and skips the factor produces wrong output,
and no message names the site.

**A diff that adds or changes a site that names, with a literal `KqFmt` member, the format of a
weight plane the site reads in the form the model file stores it in, where some `KqFmt` member
describes that disk type, is a defect: tag the plane from its disk type with `kq_tag` / `kq_fmt_of`
(`dasllama/dasllama_load.das`) and read that tag at the site instead.** A literal at such a site
serves every file's plane as that one format, whatever its disk type.

**Weakening `REVIEW.das`'s `check_load_big_format` is a defect.**

**A diff that adds a `KqFmt` member that is not on `KQ_DISCRETE_UNSTAMPED`
(`dasllama/dasllama_kqformat.das`), or takes a member off that list, gives the member, in the same
change, one device plane layout that the Vulkan and the CUDA kernels both read and a CPU row-major
kernel family (a `[tune]` family in `dasllama/dasllama_math_gen_rows_kq.das` stamping
`dasllama/dasllama_gemm_rows_sb.das`, or in `dasllama/dasllama_math_gen_rows.das` stamping
`dasllama/dasllama_gemm_rows_rm.das`) that reads those planes in place.** The CPU reads a
streamed MoE expert's weights from the device planes, so a member with no such kernel needs a second
copy of them (`ARCHITECTURE_CPU_KERNELS.md#row-major-walk`).

**A diff that adds a `KqFmt` member that is not on `KQ_DISCRETE_UNSTAMPED`, or takes a member off that
list, lands, in the same change, a test where the member's CPU row-major kernel and a GPU backend's
decode GEMV give the same result from the same plane bytes.**

**Weakening `REVIEW.das`'s `check_rail_names_stamped_members` is a defect.** It holds the `KqFmt`
members `rm_dev_serves` names equal to the members that are not on `KQ_DISCRETE_UNSTAMPED`.

**Weakening `REVIEW.das`'s `check_kq_member_count` is a defect.** It holds the member count of `KqFmt`
at or under `KQ_MEMBER_SET_BITS`, the bit width of the `uint` that holds a set of members
(`ARCHITECTURE_ENGINE_FORMATS_TERMS.md#kq-member-set`).

**A diff that states a backend serves a weight format - in any document, PR description, test
name, or a predicate that returns true for "this backend runs this format" - while, on a run with
every lever at its default, a site that backend's serving call reaches reads the format through a
converted copy or hands a GPU site to the CPU's kernels is a defect - state that site as a gap
instead, or cite the follow-up row that plans its kernels.**

**A diff that states, in any document, PR description, test name or predicate, that a GPU backend
serves a `KqFmt` member at a site lands or cites a subtest that loads a file whose plane at that
site is in that format on disk, and asserts that the loader's format tag for that plane equals its
disk type and that a per-kernel launch counter of that backend (`metal_kernel_coverage_of`,
`vk_kernel_coverage_of`, `cud_kernel_coverage_of`, `cud_kernel_census_of`) that no other plane of
that file moves rose during the run.** The file is a catalogued download, a
`performance/model_specs.das` row's file or a `performance/profile_common.das` `asr_catalog`
entry's; when no downloaded row carries the format, it is a row whose `file` ends `-local.gguf` and
whose `recipe` requantizes into it. A ran-only assert still passes on a converted copy or the CPU
pre-step.

**A diff that adds a lever, off by default, or changes which form an existing lever selects, so
that the lever makes a site read a weight format through a converted copy, names the lever in the
same change - in `ARCHITECTURE_GPU_ASYMMETRIES.md` when one GPU backend carries it and another lacks
it, else in the `ARCHITECTURE*.md` section that describes the site's planes.**
