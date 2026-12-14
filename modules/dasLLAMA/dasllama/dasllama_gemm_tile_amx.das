options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_tile_amx shared public

require dasllama/dasllama_lint public
require daslib/x64_amx public
require math

//! the tile shapes the bf16 tile runs under: palette 1, every tile sixteen rows of 64 bytes
def private amx_tile_shapes() : uint8[64] {
    var record : uint8[64]
    record[0] = 1u8
    for (t in range(8)) {
        record[16 + 2 * t] = 64u8
        record[48 + t] = 16u8
    }
    return record
}

let shared AMX_TILE_SHAPES = amx_tile_shapes()

//! Y[32 tokens from `t0`][the 32 rows of groups `g` and `g + 1`]: `panel` is the two groups' bf16 panels, a group
//! after a group, and `xa` the bf16 activations, a token a row of `n`.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = panel, noalias = xa), arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def amx_bf16_tile(var yp : float?; panel : auto(PT) const?; xa : auto(XT) const?; n, d, g, t0 : int64) : void {
    let token_bytes = n * 2l
    unsafe {
        let x_low = xa + t0 * token_bytes
        let x_high = x_low + 16l * token_bytes
        let second = panel + n * 32l
        tile_zero(0)
        tile_zero(1)
        tile_zero(2)
        tile_zero(3)
        for (step in range64(n / 32l)) {
            tile_load(4, x_low + step * 64l, token_bytes)
            tile_load(5, x_high + step * 64l, token_bytes)
            tile_load(6, panel + step * 1024l, 64l)
            tile_load(7, second + step * 1024l, 64l)
            tile_dot_bf16(0, 4, 6)
            tile_dot_bf16(1, 4, 7)
            tile_dot_bf16(2, 5, 6)
            tile_dot_bf16(3, 5, 7)
        }
        var y_low = yp + t0 * d + g * 16l
        var y_high = y_low + 16l * d
        tile_store(0, y_low, d * 4l)
        tile_store(1, y_low + 16l, d * 4l)
        tile_store(2, y_high, d * 4l)
        tile_store(3, y_high + 16l, d * 4l)
    }
}

//! the same product a float at a time, for a perm without the matrix unit: group `g`'s sixteen rows by four tokens
//! from `t0`, every bf16 widened to the float it stands for. `panel` is one group's.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = yp, noalias = panel, noalias = xa)]
def bf16_plain_tile(var yp : float?; panel : auto(PT) const?; xa : auto(XT) const?; n, d, g, t0 : int64) : void {
    unsafe {
        let weights = reinterpret<uint16 const?>(panel)
        let tokens = reinterpret<uint16 const?>(xa)
        for (row in range64(16l)) {
            for (t in range64(4l)) {
                var sum = 0.0
                let token = tokens + (t0 + t) * n
                for (pair in range64(n / 2l)) {
                    let w0 = reinterpret<float>(uint(weights[pair * 32l + row * 2l]) << 16u)
                    let w1 = reinterpret<float>(uint(weights[pair * 32l + row * 2l + 1l]) << 16u)
                    sum = mad(w0, reinterpret<float>(uint(token[2l * pair]) << 16u), sum)
                    sum = mad(w1, reinterpret<float>(uint(token[2l * pair + 1l]) << 16u), sum)
                }
                yp[(t0 + t) * d + g * 16l + row] = sum
            }
        }
    }
}

//! the tile of the family whose weights are bf16 already: the matrix unit's under its perm, a float at a time
//! under any other
def template bf16w_tile_template(var yp : float ?; panel : uint8 const ?; _sp : float const ?; xb : int8 const ?; _xs : float const ?; _xbs : int const ?; n, d, g, t0 : int64;
        dot : string = "") : void {
    if (dot == "amx_bf16") {
        amx_bf16_tile(yp, panel, xb, n, d, g, t0)
    } else {
        bf16_plain_tile(yp, panel, xb, n, d, g, t0)
    }
}

//! what a stamp loads once a dispatch chunk before its tiles run: the tile shapes under the matrix-unit perm,
//! nothing under any other
def template amx_cfg_template(dot : string = "") : void {
    if (dot == "amx_bf16") {
        unsafe {
            tile_config(addr(AMX_TILE_SHAPES[0]))
        }
    }
}

//! whether a stamped family can run here: the matrix-unit perm asks the system for the tile state, any other perm
//! is its own answer
def template amx_witness_template(dot : string = "") : bool {
    if (dot == "amx_bf16") return tile_permission()
    return true
}

//! the tokens one tile call covers: 32 under the matrix-unit perm, 4 under any other
def template amx_tokstep_template(dot : string = "") : int => dot == "amx_bf16" ? 32 : 4
