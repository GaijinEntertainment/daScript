options gen2
options persistent_heap

require daslib/fio
require daslib/rtti
require daslib/ast_boost
require daslib/module_path
require llvm/daslib/llvm_jit_link
require _llvm_cache_common

//! writes a program beside itself, compiles it into the DLL cache of
//! the working directory, and prints how much the heap grew over the
//! rounds that find the DLL and over the rounds that delete it first;
//! the first round of a kind fills the tables that stay
def write_client(path : string) {
    fwrite(path, "options gen2
[never_inline]
def private twice(value : int) : int => value * 2
[never_inline]
def private named(value : int) : string => \"value \{value\}\"
[export]
def answer(var out : int?) \{
    *out = twice(4) + length(named(5))
\}
")
}

def link_round(client : string) : int {
    var got = -1
    compile_for_jit(client, false) $(var program) {
        simulate(program) $(sok, context, _serrors) {
            return if (!sok || !run_jit_linked(get_ptr(program), get_ptr(context)))
            unsafe {
                invoke_in_context(context, "answer", addr(got))
            }
        }
    }
    return got
}

def rounds(name, client : string; anew : bool) {
    var warm = 0ul
    var deleted = 0
    var answers = 0
    for (round in range(4)) {
        if (anew) {
            deleted += delete_dlls_under(".cache/daslang")
        }
        answers += link_round(client)
        if (round == 0) {
            warm = heap_bytes_allocated()
        }
    }
    let grew = int64(heap_bytes_allocated()) - int64(warm)
    print("{name}: answers {answers}, deleted {deleted}, grew {grew}\n")
}

[export]
def main() {
    let client = path_join(get_this_module_dir(), "_jit_reload_heap_client.das")
    write_client(client)
    link_round(client)
    rounds("FOUND", client, false)
    rounds("ANEW", client, true)
}
