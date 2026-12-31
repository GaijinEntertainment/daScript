options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_kernel_sources shared private

require dasllama/dasllama_lint public
require daslib/fio
require daslib/module_path   // get_this_module_dir: the engine's own source directory
require daslib/strings_boost

//! What a box's races were run over: the digest of the sources each GPU home's kernels are compiled from, and how a card is spelled
//! beside it. A race's result holds for the kernels it timed, so the file that keeps it names them.

//! the files of `dir` whose names `keep` admits, sorted, each as its name and the FNV-1a hash of its bytes
def private digest_files(dir : string; keep : block<(fname : string) : bool>; var w : StringBuilderWriter) : int {
    var names : array<string>
    fio::dir(dir) $(fname) {
        if (fname |> ends_with(".das") && invoke(keep, fname)) {
            names |> push(fname)
        }
    }
    sort(names)
    for (n in names) {
        fopen(path_join(dir, n), "rb") $(f) {
            return if (f == null)
            fread(f) $(text) {
                let h = fnv1a(unsafe(reinterpret<string>(text)))   // the hash reads the temp text, keeps none
                write(w, "{n}:{h};")
            }
        }
    }
    return length(names)
}

//! The digest of the files of `engine_dir` that `keep` admits and of every file of `emitter_dir`: each file's name and the hash of its
//! content, so two copies of one source set agree; "" where `engine_dir` holds none of them. `shaders_dir` adds what the emitters and the kernels
//! take from the standard library. A folder named "" adds nothing
def private digest_of(engine_dir, emitter_dir : string; keep : block<(fname : string) : bool>; shaders_dir : string = "") : string {
    var seen = 0
    let acc = build_string() $(w) {
        seen = digest_files(engine_dir, keep, w)
        if (!empty(emitter_dir)) {
            digest_files(emitter_dir, $(_fname) => true, w)
        }
        if (!empty(shaders_dir)) {
            digest_files(shaders_dir, $(fname) => fname |> starts_with("shader_") || fname |> ends_with("_cvt.das"), w)
        }
    }
    return seen > 0 ? "{fnv1a(acc)}" : ""
}

//! `folder` of the module `name`, a neighbour of the engine's
def private neighbour_dir(name, folder : string) : string =>
    path_join(path_join(path_join(get_this_module_dir(), ".."), ".."), path_join(name, folder))

//! The digest of the Metal kernel sources under `engine_dir` - every `dasllama_metal*.das`, the shared kernel templates
//! and the spliced math helpers - and the MSL emitter's under `emitter_dir`
def public dasllama_kernel_sources_digest_of(engine_dir, emitter_dir : string) : string =>
    digest_of(engine_dir, emitter_dir, $(fname) => (fname |> starts_with("dasllama_metal")
        || fname == "dasllama_gpu_kernels_common.das" || fname == "dasllama_gpu_math.das"))

//! The digest of the sources this process compiles its Metal kernels from: the engine's own source directory and the MSL emitter
//! under `modules/dasMetal/metal/`; "" where the engine's sources are not on disk.
def public dasllama_kernel_sources_digest() : string =>
    dasllama_kernel_sources_digest_of(get_this_module_dir(), neighbour_dir("dasMetal", "metal"))

//! ... of the files under `engine_dir` a discrete card's home compiles its own from: those named `prefix`..., and what the two homes share, the races'
//! rules and the weight formats included. A program with its kernels inside goes by its own file, whatever sources lie beside it, and so does one that
//! has none
def public card_sources_digest_of(engine_dir, prefix, emitter_dir : string; kernels_inside : bool = is_standalone_exe();
                                  shaders_dir : string = path_join(get_das_root(), "daslib")) : string =>
    sources_or_program(kernels_inside ? "" : digest_of(engine_dir, emitter_dir, $(fname) => (fname |> starts_with(prefix)
        || fname |> starts_with("dasllama_gpu_") || fname == "dasllama_kqformat.das"), shaders_dir))

//! ... of a model's driver, the files of `dir` named `prefix`...: what a race of its steps holds for beside the card
def public driver_sources_digest(dir, prefix : string; driver_inside : bool = is_standalone_exe()) : string =>
    sources_or_program(driver_inside ? "" : digest_of(dir, "", $(fname) => fname |> starts_with(prefix)))

def private sources_or_program(sources : string) : string {
    return sources if (!empty(sources))
    let own = stat(get_executable_path())
    return "program-{own.size}-{int64(own.mtime)}"
}

def public cuda_kernel_sources_digest : string => card_sources_digest_of(get_this_module_dir(), "dasllama_cuda", neighbour_dir("dasCUDA", "cuda"))

let private CARD_WORD = 64

//! what a race's result holds for, as a selection the sidecar exchange takes: `words` in lower case, '_' for what is no letter, digit, '.' or '-'
def public card_line(words : array<string>) : string => join([for (w in words); card_word(w)], ",")

def private card_word(word : string) : string {
    let lower = to_lower(chop(word, 0, CARD_WORD))
    return build_string() $(var to) {
        peek_data(lower) $(bytes) {
            for (b in bytes) {
                let c = int(b)
                write_char(to, is_alnum(c) || c == '.' || c == '-' ? c : '_')
            }
        }
    }
}

def public vulkan_kernel_sources_digest : string => card_sources_digest_of(get_this_module_dir(), "dasllama_vulkan", neighbour_dir("dasSpirv", "spirv"))
