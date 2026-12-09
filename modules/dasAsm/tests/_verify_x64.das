options gen2
options indenting = 4

require _sweep_x64
require daslib/clargs
require daslib/fio
require daslib/strings_boost
require strings

// Compares every encoding of the sweep with what llvm-mc assembles
// from the same text. Run it as
//   daslang modules/dasAsm/tests/_verify_x64.das -- \
//       --llvm-mc llvm-mc-19
// after a change to asm/asm_x64 or to the sweep; the hash
// test_asm_x64 pins is re-pinned only on a clean report.

[CommandLineArgs]
struct Config {
    @clarg_doc = "the llvm-mc binary to compare against"
    llvm_mc : string = "llvm-mc"
}

[export]
def main : int {
    var cfg = Config()
    let rc = parse_args_with_help(cfg, "_verify_x64")
    return rc if (rc >= 0)
    var texts, codes : array<string>
    sweep_x64() $(text, code) {
        texts |> push(text)
        codes |> push(code)
    }
    var fail : string
    let dir = create_temp_directory("asm_x64_", fail)
    if (!empty(fail)) {
        print("{fail}\n")
        return 1
    }
    let src = path_join(dir, "sweep.s")
    let enc = path_join(dir, "sweep.enc")
    fwrite(src, "{join(texts, "\n")}\n")
    let ran = unsafe(system("{cfg.llvm_mc} -triple=x86_64 -x86-asm-syntax=intel --show-encoding " +
        "{src} > {enc}"))
    var seen = 0
    var bad = 0
    if (ran == 0) {
        for (row in split(fread(enc), "\n")) {
            let from = find(row, "encoding: [")
            if (from < 0) continue
            let want = slice(row, from + 11, find(row, "]", from)) |> replace("0x",
                "") |> replace(",", "")
            if (seen < length(codes) && want != codes[seen]) {
                bad ++
                if (bad <= 20) {
                    print("{texts[seen]}: ours {codes[seen]}, llvm-mc {want}\n")
                }
            }
            seen ++
        }
    }
    rmdir_rec(dir, fail)
    if (ran != 0 || seen != length(codes)) {
        print("llvm-mc exit {ran}: it encoded {seen} of {length(codes)} forms\n")
        return 1
    }
    print("{seen} forms, {bad} mismatches\n")
    return bad == 0 ? 0 : 1
}
