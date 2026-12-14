options gen2
options _dasllama_internal = true

require daslib/tune
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_tile_sb

// test_kq_ladder_unnamed_fails_the_stamp runs this under -jit: the stamp binds a format the superblock
// tile's quant-bytes ladder does not name, so the ladder's last arm stays a call and the compile fails.

def template ladder_template(a : int; k : int = 0; fmt : KqFmt = KqFmt.k4) : int => a + k + tsb_quant_bytes(fmt, false)

[tune_perm(k = 1), tune(src = "ladder_template", bind = "fmt=q8", fallback = "k1")]
def ladder_stamp(a : int) : int => a

[export]
def main {
    let n = length(get_command_line_arguments())
    print("LADDER {ladder_stamp(n)}\n")
}
