options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_weight_image shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_mul   // bake_metal_plane
require dasllama/dasllama_weight_image public
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count

//! The image a file's weights are served from on Metal, the k planes as the kernels bind them. A file of Q8_0 needs none:
//!
//!     let KIND = ImageKind(family = "llama", home = "metal", version = 1ul)
//!     if (needs_image(file) && !image_stands(file, path, KIND)) { why = bake_image(file, path, KIND) }     // the server's bake
//!     if (needs_image(file)) { why = serve_image(file, path, KIND) }      // at load: the planes are the image's from here on

let private VERSION = 1ul

def needs_image(f : WeightFile) : bool {
    for (p in f.planes) {
        return true if (is_baked(p) || p.floats >= 0 || p.wide || p.tensor >= 0)
    }
    return false
}

def private is_baked(p : FilePlane) : bool => !p.norm && !p.wide && !metal_reads_disk(p.fmt)

def lay_image(f : WeightFile) : ImageLayout {
    var lay = ImageLayout(version = VERSION, bytes = IMAGE_HEAD)
    lay.planes |> reserve(length(f.planes))
    for (p in f.planes) {
        var at = p
        at.shard = 0
        at.off = lay.bytes
        if (is_baked(p)) {
            let b = metal_plane_bytes(p.fmt, p.values, p.book)
            at.scales = image_line(at.off + uint64(b.quants))
            lay.bytes = at.scales + uint64(b.scales)
        } else {
            lay.bytes += stored_bytes(p)
        }
        lay.bytes = image_line(lay.bytes)
        lay.planes |> push(at)
    }
    return <- lay
}

def image_stands(f : WeightFile; source : string; kind : ImageKind) : bool {
    var inscope lay <- lay_image(f)
    return layout_stands(lay, source, kind)
}

//! writes the image of `f`, opened from `source`, beside it; "" = it stands, else why not
[mint_only(root = true, description = "this bakes a file's Metal image")]
def bake_image(f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_image(f)
    var inscope quants, scales, room : array<uint8>
    return write_image(lay, source, kind) $(var w) {
        for (p, to in f.planes, lay.planes) {
            break if (w.failed)
            if (is_folder_coded(p)) {
                plane_codes(f, p, quants, scales)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales)
                continue
            }
            let from = is_half(p) ? plane_halves(f, p, room) : plane_blocks(f, p, room)
            if (is_baked(p)) {
                bake_metal_plane(p.fmt, from, p.values, quants, scales, p.book)
                put_at(w, to.off, quants)
                put_at(w, to.scales, scales)
            } else {
                put_at(w, to.off, unsafe(temp_array(from, p.norm ? p.values * 4l : int64(stored_bytes(p)), type<uint8>)))
            }
        }
    }
}

//! nothing to bake for `f`: it is served from the file itself, or its image stands
def image_ready(f : WeightFile; source : string; kind : ImageKind) : bool => !needs_image(f) || image_stands(f, source, kind)

//! `f`'s planes where its image has them, the file let go
def serve_image(var f : WeightFile; source : string; kind : ImageKind) : string {
    var inscope lay <- lay_image(f)
    return map_image(f, lay, source, kind)
}
