# dasLLAMA_LLM Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc: `ARCHITECTURE.md`.

**A family folder never requires another family's folder, and code two families run never takes a model, a session or a
config: it takes buffers, shapes, formats and tokens.** A driver repeated in two families, or in one family for two devices, is
not a finding.

**A kernel or a helper a second family needs moves to `modules/dasLLAMA`, with a test that loads no model; one fused for a
single family stays in that family's folder.** Nothing in `modules/dasLLAMA` requires a family folder.

**A family folder names no weight format: it asks the format tables of `modules/dasLLAMA` which planes a file has, how one is
baked and which kernel multiplies it.** `REVIEW.das` checks it.

**Where a kernel is missing for a format, a family that serves the model a slower way says so at load, a `log_slow_path` line
for every missing kernel its plans would have used.** A slower way with no line is a finding; a slow one with its line is not.

**A diff that starts calling a kernel `modules/dasLLAMA/missing_kernels.md` lists as not called, or adds or removes a
`log_slow_path` line, corrects that file in the same change.**

**A family that takes a model over from the drivers of `modules/dasLLAMA` accounts for every kernel they run for it, those
picked by context length, row count, head width or device among them: it runs the kernel, or the change gives the measurement
by which it does without, taken on the hardware and at the shape the kernel's comment or architecture section names.** A
kernel left out without one is a finding.

**With no environment knob set to choose, a family starts every race and every start-up probe that decides between kernels
or numbers its model runs, and serves by the result - the ones the drivers of `modules/dasLLAMA` start for a model it takes
over, and the ones of the code there it calls, included.** A race times the candidates on this box, as the program loads or
earlier with the winner in the box's tune file; a start-up probe runs a kernel at load and checks its output.

**A family never leaves out a race between kernels its model runs, or a candidate of one, whatever the reason; a faster
form joins the race as a candidate.**

**A family allocates everything a served model needs at load, and nothing grows while it serves.**

**A family that cannot serve a model on the asked device refuses at load with the reason: it never falls back to another
device or driver, and never refuses a stream mid-reply for a limit it knew at load.**

**A diff computes every token count, position, row, element or byte count, offset, address, allocation size and elapsed
time in 64 bits, from the first operand.** A product cast to 64 bits after it was taken in 32 is a finding. A 32-bit value
is allowed where the format or the hardware fixes its range - a token's byte, a threadgroup's size, a binding slot, an
index a kernel counts from a base it took in 64 bits - and never where a model file, a context length or a stream count
sets it.

**A diff that meets a 32-bit limit in something it calls widens the thing called, in the same change: it never splits a
buffer, chunks a loop, caps a context or refuses a model to stay under 2^31 or 2^32.** The function or kernel is widened
where it is defined, whichever module that is, and never copied to be widened. Only a limit the device or its driver sets,
named in the code that meets it, is worked around.

**The interface, the memory plan, the slot book and the extra cache declare no 32-bit integer.** `REVIEW.das` checks it; a new exception there is a name
whose value is no size, count or position.

**A diff that adds a test which opens the file of a trained model, whole or cut from one, is a defect.** A test that needs a
file writes its own (`tests/_made_*.das`), for a refusal, a bake, a load or a tower's numbers, never for a reply.
`REVIEW.das` fails a test that names the models' folder; a path found any other way is the reviewer's to catch.

**What a model says, alone, among other chats and with drafts, is a row of its card and never a test.** The card is the
record the server bench (`utils/serverbench`) writes of a run of the model. A new size of a model a driver already
serves adds a card and no test.

**A test that requires one home's driver stands in `tests/<home>/`.** `REVIEW.das` checks it.

**Each `tests/<home>/run_*.das` finishes within 120 s under `--rerun`.** A diff that raises `BATCH_SECONDS`
(`tests/_batch.das`) is a defect.

**A batch in `tests/metal/` passes `metal_races = true` to `run_batch`, so none of its tests pays for a race.**
`REVIEW.das` checks it.

**A diff that adds a member to `LlmModel` or `LlmFamily` names the server request that reaches it.**
