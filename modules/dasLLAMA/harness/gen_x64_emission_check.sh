#!/bin/zsh
# gen_x64_emission_check.sh - the x64 emission gate of the stamped GEMM families.
#
# Compiles gen_x64_emission_probe.das for the x86-amx class under an x86_64 triple, compile-only
# (an arm64 host is fine: nothing x64 executes), then llc + llvm-objdump, and gates per-stamp
# instruction counts. Semantics run on x64 silicon via DAS_TUNE_MODE=test (gen_tune_probe).
#
# Usage: gen_x64_emission_check.sh [outdir]
#   LLC / LLVM_OBJDUMP / LLVM_NM env vars override tool paths (default: /opt/homebrew/opt/llvm/bin).
set -e
ROOT=${DAS_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd)}
TOOLS=${LLVM_TOOLS:-/opt/homebrew/opt/llvm/bin}
LLC=${LLC:-$TOOLS/llc}
OBJDUMP=${LLVM_OBJDUMP:-$TOOLS/llvm-objdump}
NM=${LLVM_NM:-$TOOLS/llvm-nm}
OUT=${1:-/tmp/gen_x64_emission}
CLASS=x86-amx
FEATURES=sse4.2,f16c,fma,avx2,avxvnni,avx512f,avx512bw,avx512vl,avx512vnni,avx512vbmi,avx512bf16,amx-tile,amx-int8,amx-bf16
mkdir -p "$OUT"

echo "== cross compile-only dump ($CLASS, x86_64-unknown-linux-gnu) =="
DAS_LOG_LEVEL=info DAS_TUNE_MODE=test \
    "$ROOT/bin/daslang" -no-module-cache -jit "$ROOT/modules/dasLLAMA/harness/gen_x64_emission_probe.das" \
    -- --jit-compile-only --jit-dump --jit-target=x86_64-unknown-linux-gnu --jit-target-arch=$CLASS > "$OUT/dump.txt" 2>&1
grep -q "compile-only - module built" "$OUT/dump.txt" || { echo "FAIL: compile-only did not complete"; exit 1; }
grep -q "builds for that class" "$OUT/dump.txt" || { echo "FAIL: the cross compile-only dump did not stamp the grid for $CLASS"; exit 1; }

# the module text, without the optimizer remarks interleaved on stderr; a private function gets no
# symbol, so its code would count under the symbol before it
awk '/^(\[I\] LLVM JIT: )?; ModuleID/ { sub(/^\[I\] LLVM JIT: /, ""); on=1 } on && /^\[[IEW]\] / { exit } on && !/^(remark|warning): / { print }' \
    "$OUT/dump.txt" | sed 's/^define private /define internal /' > "$OUT/module.ll"
echo "module.ll: $(wc -l < "$OUT/module.ll") lines"

echo "== llc + objdump =="
"$LLC" -mtriple=x86_64-unknown-linux-gnu -mattr=+${FEATURES//,/,+} -filetype=obj \
    -o "$OUT/module.o" "$OUT/module.ll"
"$OBJDUMP" -d --no-show-raw-insn "$OUT/module.o" > "$OUT/disasm.txt"

# count_in <symbol-substring> <mnemonic>: the instructions in every function whose symbol holds the
# substring - a stamp's exported wrapper and its implementation
count_in() {
    awk -v pat="$1" -v mn="$2" '
        /^[0-9a-f]+ </ { infn = index($0, pat) > 0; next }
        infn && $0 ~ ("\t" mn) { n++ }
        END { print n + 0 }
    ' "$OUT/disasm.txt"
}

fails=0
gate() { # gate <desc> <sym> <mnemonic> <expected count | some>
    local got=$(count_in "$2" "$3")
    if [[ ( "$4" == some && "$got" != 0 ) || "$got" == "$4" ]]; then
        echo "OK   $1: $3 x $got"
    else
        echo "FAIL $1: $3 x $got, want $4"
        fails=$((fails+1))
    fi
}

# the q8 tile, maddubs ymm: a VPMADDUBSW + VPMADDWD pair a dot (3 block instances x 8 k groups x 4
# tokens), one VPSIGNB a dot and one VPABSB a weight vector, no VNNI op
T=q8q8_tile_gen__dot_maddubs_width256_mr8_kstep2
gate "maddubs256 tile pair1" "$T " vpmaddubsw 96
gate "maddubs256 tile pair2" "$T " vpmaddwd 96
gate "maddubs256 tile sign" "$T " vpsignb 96
gate "maddubs256 tile abs" "$T " vpabsb 24
gate "maddubs256 tile no-vnni" "$T " vpdpbusd 0
# the q8 tile, vpdpbusd zmm off the biased plane: plain u8 x s8 dots, the sign trick gone
T=q8q8_tile_gen__dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128
gate "busd512-b128 tile" "$T " vpdpbusd 96
gate "busd512-b128 tile no-abs" "$T " vpabsb 0
gate "busd512-b128 tile no-mask" "$T " vpmovb2m 0
gate "busd512-b128 tile no-sub" "$T " vpsubb 0
gate "busd512-b128 tile zmm" "$T " ".*%zmm" some
G=q8q8_gemv_gen__dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128
gate "busd512-b128 gemv" "$G " vpdpbusd some
gate "busd512-b128 gemv no-abs" "$G " vpabsb 0
gate "busd512-b128 gemv no-mask" "$G " vpmovb2m 0
# mx4's gemv: one VPSHUFB codebook lookup a dot
M=mx4q8_gemv_gen__dot_maddubs_width256_mr8_kstep2
gate "mx4 maddubs256 lut" "$M " vpshufb 40
gate "mx4 maddubs256 dot" "$M " vpmaddubsw 40
M=mx4q8_gemv_gen__dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128
gate "mx4 busd512 lut" "$M " vpshufb 24
gate "mx4 busd512 dot" "$M " vpdpbusd 24

# the bf16 TMUL tile (the amx_bf16 perm): C in the 2 x 2 tiles across the k loop - four TILEZERO
# before it and four TILESTORED into y after it; no int8 tile op, no int32 fold, no config traffic
for f in q8q8_tile_gen q8q8_tile_s16_gen k4q8_tile_gen; do
    K="${f}__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 "
    gate "$f bf16 tile dots" "$K" tdpbf16ps some
    gate "$f bf16 tile loads" "$K" tileloadd some
    gate "$f bf16 tile zero" "$K" tilezero 4
    gate "$f bf16 tile store" "$K" tilestored 4
    gate "$f bf16 tile no-int8" "$K" tdpbssd 0
    gate "$f bf16 tile no-fold" "$K" vcvtdq2ps 0
    gate "$f bf16 tile no-cfg" "$K" ldtilecfg 0
done
# the cfg companion loads the palette once; a vector perm's cfg companion is empty. The witness is
# the XTILEDATA grant: a zero-arg companion's symbol ends at '>'
for f in q8q8 k4q8; do
    gate "$f bf16 cfg companion" "${f}_amx_cfg_gen__dot_amx_bf16_width512_mr16_kstep1_nrsplit2>" ldtilecfg 1
done
gate "q8q8 vector cfg empty" 'q8q8_amx_cfg_gen__dot_maddubs_width256_mr8_kstep2>' ldtilecfg 0
gate "k4q8 vector cfg empty" 'k4q8_amx_cfg_gen__dot_vpdpbusd_width512_mr16>' ldtilecfg 0
gate "q8q8 bf16 witness enable" 'q8q8_family_live__dot_amx_bf16_width512_mr16_kstep1_nrsplit2>' callq 1
gate "k4q8 bf16 witness enable" 'k4q8_witness_gen__dot_amx_bf16_width512_mr16_kstep1_nrsplit2>' callq 1

# the superblock panels: 8 blocks x 8 quads x 2 pair-rows x 2 halves = 256 VCVTNEPS2BF16 a superblock,
# whatever the format's code planes; the LUT formats look their codebook up per nibble vector, 8
# blocks x 4 dwords x 2 nibbles VPSHUFB; off a bf16 perm the panel companion is a bare return
for f in k4 k5 k6 q40 iq4xs iq3s4 k3 iq3s iq3xxs iq4nl k2 iq2s iq2xs iq2xxs; do
    P="${f}q8_panel_gen__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 "
    gate "$f panel bf16 convert" "$P" vcvtneps2bf16 256
    gate "$f panel no-tile" "$P" tdpbf16ps 0
done
for f in iq4xs iq3s4 iq4nl; do
    gate "$f panel codebook" "${f}q8_panel_gen__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 " vpshufb 64
done
gate "k4 panel off-perm empty" 'k4q8_panel_gen__dot_vpdpbusd_width512_mr16 ' vcvtneps2bf16 0
for f in q8q8_panel_gen q8q8_panel_s16_gen; do
    gate "$f bf16 convert" "${f}__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 " vcvtneps2bf16 some
    gate "$f no-tile" "${f}__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 " tdpbf16ps 0
done
gate "q8 s16 panel f16 scales" 'q8q8_panel_s16_gen__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 ' vcvtph2ps some

# the tile4 companions: under the bf16 perm the 512-bit vector tile with no tile op, its weight
# stream prefetched where it reads the packed planes; a byte-panel format's (k6, iq3s) reads the
# walk's fresh scratch and prefetches nothing; a vector perm's prefetches nothing
for f in q8q8_tile4_gen q8q8_tile4_s16_gen k4q8_tile4_gen q40q8_tile4_gen iq4xsq8_tile4_gen; do
    K="${f}__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 "
    gate "$f bf16 dots" "$K" vpdpbusd some
    gate "$f bf16 prefetch" "$K" prefetch some
    gate "$f bf16 no-tile" "$K" tdpbf16ps 0
    gate "$f bf16 no-tile-load" "$K" tileloadd 0
done
for f in k6q8_tile4_gen iq3sq8_tile4_gen; do
    K="${f}__dot_amx_bf16_width512_mr16_kstep1_nrsplit2 "
    gate "$f bf16 dots" "$K" vpdpbusd 96
    gate "$f bf16 panel no-prefetch" "$K" prefetch 0
done
gate "q8q8_tile4_gen vector no-prefetch" 'q8q8_tile4_gen__dot_vpdpbusd_width512_mr16_kstep2_gkstep2_bias128 ' prefetch 0
gate "k4q8_tile4_gen vector no-prefetch" 'k4q8_tile4_gen__dot_vpdpbusd_width512_mr16 ' prefetch 0

# the bf16 convert is an AVX512_BF16 instruction: the object calls no soft-float convert
"$NM" -u "$OUT/module.o" > "$OUT/undefined.txt"
irgate() { # irgate <desc> <file> <pattern> <zero|some>
    local got=$(grep -c -- "$3" "$2" || true)
    if [[ ( "$4" == zero && "$got" == 0 ) || ( "$4" == some && "$got" != 0 ) ]]; then
        echo "OK   $1: $3 x $got"
    else
        echo "FAIL $1: $3 x $got, want $4"
        fails=$((fails+1))
    fi
}
irgate "bf16 convert is an instruction" "$OUT/undefined.txt" __truncsfbf2 zero

if [[ $fails -eq 0 ]]; then
    echo "GEN X64 EMISSION OK"
else
    echo "GEN X64 EMISSION: $fails gate(s) FAILED"
    exit 1
fi
