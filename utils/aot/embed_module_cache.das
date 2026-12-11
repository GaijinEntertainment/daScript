options gen2

require daslib/fio
require strings
require math

[export]
def main() {
    var args : array<string>
    var after = false
    for (arg in get_command_line_arguments()) {
        if (after) {
            args |> push(arg)
        } elif (arg == "--") {
            after = true
        }
    }
    if (length(args) != 2) {
        panic("usage: embed_module_cache.das -- <module-cache stream> <output .cpp>")
    }
    let st = stat(args[0])
    if (!st.is_valid || st.size == 0ul) {
        panic("embed_module_cache: can't read '{args[0]}'")
    }
    var text : string
    fopen(args[0], "rb") $(fin) {
        fload(fin, int64(st.size)) $(data) {
            let n = length(data)
            text = build_string() $(var w) {
                w |> write("#include <stdint.h>\n")
                w |> write("extern \"C\" void das_aot_register_module_stream ")
                w |> write("( const void * data, uint64_t size );\n")
                w |> write("static const uint64_t das_module_stream[] = \{\n")
                for (wi in range((n + 7) / 8)) {
                    var word = 0ul
                    for (k in range(min(8, n - wi * 8))) {
                        word |= uint64(data[wi * 8 + k]) << uint64(8 * k)
                    }
                    w |> write("0x{fmt(":016x", word)}ull,")
                    if (wi % 8 == 7) {
                        w |> write("\n")
                    }
                }
                w |> write("\};\n")
                w |> write("static struct DasModuleStream \{ DasModuleStream() \{ ")
                w |> write("das_aot_register_module_stream(das_module_stream, {n}ull); ")
                w |> write("\} \} das_module_stream_registration;\n")
            }
        }
    }
    fopen(args[1], "wb") $(fout) {
        fwrite(fout, text)
    }
}
