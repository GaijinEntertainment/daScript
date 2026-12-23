options gen2

require jobque   // nolint:STYLE030 - JobStatus, Channel and LockBox appear only inside typeinfo
require daslib/rtti   // nolint:STYLE030 - Context appears only inside typeinfo
require daslib/fio
require daslib/clargs

def private size_assert(name : string; bytes : int) : string {
    let refusal = "the host daslang gives das::{name} {bytes} bytes and wasm64 does not, so the C++ it generates breaks at run time - build the host with web/build_wasm_host.sh and name it in DAS_HOST_DASLANG_OVERRIDE"
    return "static_assert(sizeof(das::{name}) == {bytes}, \"{refusal}\");\n"
}

//! usage: daslang host_layout.das -- <out.cpp>
[export, arch(at="../ARCHITECTURE_WASM.md#aot-host-layout")]
def main() : int {
    let args <- get_user_args()
    if (length(args) != 1) {
        to_log(LOG_ERROR, "usage: daslang host_layout.das -- <out.cpp>\n")
        return 1
    }
    let path = args[0]
    let text = ("#include \"daScript/misc/platform.h\"\n#include \"daScript/simulate/aot_builtin_jobque.h\"\n"
        + size_assert("JobStatus", typeinfo sizeof(type<JobStatus>))
        + size_assert("Channel", typeinfo sizeof(type<Channel>))
        + size_assert("LockBox", typeinfo sizeof(type<LockBox>))
        + size_assert("Context", typeinfo sizeof(type<Context>)))
    return (fwrite_if_changed(path, text) || fread(path) == text) ? 0 : 1
}
