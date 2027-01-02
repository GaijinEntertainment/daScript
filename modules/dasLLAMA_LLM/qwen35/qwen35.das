options gen2
options _dasllama_internal = true

module qwen35 shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_knee   // refuse_draft_rows
require dasllama_llm/dasllama_llm
require qwen35/qwen35_file
require qwen35/qwen35_cpu
require qwen35/qwen35moe_cpu
require ?das_metal qwen35/qwen35_metal
require ?das_metal qwen35/qwen35moe_metal
require ?cuda qwen35/qwen35_cuda
require ?vulkan qwen35/qwen35_vulkan

//! The Qwen3.5 family as the server sees it: each call goes to the driver of the home the settings name. A file with routed experts has
//! drivers of its own, on the CPU and on Metal so far

// ===== a file with routed experts, on a home `refuse_settings` let through =====

def private refuses_routed(path : string; how : LlmSettings) : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return refuses_qwen35moe_metal(path, how) if (how.home == "metal")
    }
    return refuses_qwen35moe_cpu(path, how)
}

//! an image is asked for ahead of `refuses`: "" on a home with no driver
def private routed_image(path : string; how : LlmSettings) : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return qwen35moe_metal_image(path, how) if (how.home == "metal")
    }
    return how.home == "cpu" ? qwen35moe_cpu_image(path, how) : ""
}

def private routed_image_ready(path : string; how : LlmSettings) : bool {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return qwen35moe_metal_image_ready(path, how) if (how.home == "metal")
    }
    return how.home == "cpu" && qwen35moe_cpu_image_ready(path, how)
}

def private bake_routed(path : string; how : LlmSettings) : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return bake_qwen35moe_metal(path, how) if (how.home == "metal")
    }
    return bake_qwen35moe_cpu(path, how)
}

def private load_routed(path : string; how : LlmSettings; var why : string&) : LlmModel? {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return load_qwen35moe_metal(path, how, why) if (how.home == "metal")
    }
    return load_qwen35moe_cpu(path, how, why)
}

class Qwen35Family : LlmFamily {
    def override name : string => "qwen35"
    def override takes_by_default(path : string) : bool => is_qwen35(path)

    def override refuses(path : string; how : LlmSettings) : string {
        let why = refuse_settings(path, how)
        return why if (!empty(why))
        if (is_qwen35moe(path)) return refuses_routed(path, how)
        return refuses_qwen35_cpu(path, how) if (how.home == "cpu")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return refuses_qwen35_metal(path, how) if (how.home == "metal")
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            return refuses_qwen35_cuda(path, how) if (how.home == "cuda")
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return refuses_qwen35_vulkan(path, how) if (how.home == "vulkan")
        }
        return why
    }

    def override image_name(path : string; how : LlmSettings) : string {
        if (is_qwen35moe(path)) return routed_image(path, how)
        return qwen35_cpu_image(path, how) if (how.home == "cpu")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return qwen35_metal_image(path, how) if (how.home == "metal")
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            return qwen35_cuda_image(path, how) if (how.home == "cuda")
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return qwen35_vulkan_image(path, how) if (how.home == "vulkan")
        }
        return ""
    }

    def override image_ready(path : string; how : LlmSettings) : bool {
        if (is_qwen35moe(path)) return routed_image_ready(path, how)
        return qwen35_cpu_image_ready(path, how) if (how.home == "cpu")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return qwen35_metal_image_ready(path, how) if (how.home == "metal")
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            return qwen35_cuda_image_ready(path, how) if (how.home == "cuda")
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return qwen35_vulkan_image_ready(path, how) if (how.home == "vulkan")
        }
        return false
    }

    def override bake(path : string; how : LlmSettings) : string {
        let why = refuse_settings(path, how)
        return why if (!empty(why))
        if (is_qwen35moe(path)) return bake_routed(path, how)
        return bake_qwen35_cpu(path, how) if (how.home == "cpu")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return bake_qwen35_metal(path, how) if (how.home == "metal")
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            return bake_qwen35_cuda(path, how) if (how.home == "cuda")
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return bake_qwen35_vulkan(path, how) if (how.home == "vulkan")
        }
        return why
    }

    def override load(path : string; how : LlmSettings; var why : string&) : LlmModel? {
        why = refuse_settings(path, how)
        return null if (!empty(why))
        if (is_qwen35moe(path)) return load_routed(path, how, why)
        return load_qwen35_cpu(path, how, why) if (how.home == "cpu")
        static_if (typeinfo builtin_module_exists(das_metal)) {
            return load_qwen35_metal(path, how, why) if (how.home == "metal")
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            return load_qwen35_cuda(path, how, why) if (how.home == "cuda")
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return load_qwen35_vulkan(path, how, why) if (how.home == "vulkan")
        }
        return null
    }
}

def private homes : array<string> {
    var all : array<string>
    all |> push("cpu")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        all |> push("metal")
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        all |> push("cuda")
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        all |> push("vulkan")
    }
    return <- all
}

let private KV_FORMATS = [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]

def private refuse_settings(path : string; how : LlmSettings) : string {
    let unread = refuse_draft_rows()
    return unread if (!empty(unread))
    var inscope served <- homes()
    return "this build's qwen35 family is served on {served}, not on '{how.home}'" if (!has_value(served, how.home))
    return "the qwen35 family has no mode '{how.mode}'" if (!empty(how.mode))
    return "the qwen35 family keeps its cache as one of {KV_FORMATS}, not as {how.kv}" if (how.kv != KVDtype.automatic && !has_value(KV_FORMATS, how.kv))
    return "the qwen35 family drafts on a GPU, not on {how.home}" if (how.home == "cpu" && (how.must_draft || !empty(how.drafter)))
    return how.home != "cpu" && how.home != "metal" && is_qwen35moe(path) ? "the qwen35 family serves a model with routed experts on the CPU and on Metal, not on '{how.home}'" : ""
}

[init]
def private register_qwen35 {
    register_llm_family(new Qwen35Family())
}
