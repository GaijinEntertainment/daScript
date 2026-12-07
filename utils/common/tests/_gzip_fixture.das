options gen2

module _gzip_fixture shared public

require daslib/fio

// a gzip file built by hand for the download rail's tests: one stored
// (uncompressed) deflate block, so neither side of a test needs a
// compressor

//! the CRC-32 of `data`, as the gzip trailer carries it
def crc32_of(data : array<uint8>) : uint {
    var crc = 0xffffffffu
    for (b in data) {
        crc ^= uint(b)
        var k = 0
        while (k < 8) {
            crc = (crc & 1u) != 0u ? ((crc >> 1u) ^ 0xedb88320u) : (crc >> 1u)
            k++
        }
    }
    return ~crc
}

def private push_le32(var out : array<uint8>; v : uint) {
    for (shift in [0u, 8u, 16u, 24u]) {
        out |> push(uint8((v >> shift) & 0xffu))
    }
}

//! `data` (at most 65535 bytes) as a gzip file: the header, one
//! stored deflate block, the CRC-32 and the size
def gzip_stored(data : array<uint8>) : array<uint8> {
    assert(length(data) <= 0xffff, "one stored block holds 65535 bytes")
    let n = uint(length(data))
    var out <- [0x1fu8, 0x8bu8, 0x08u8, 0x00u8, 0x00u8, 0x00u8, 0x00u8, 0x00u8, 0x00u8, 0xffu8,
        0x01u8,
        uint8(n & 0xffu), uint8(n >> 8u), uint8(~n & 0xffu), uint8((~n >> 8u) & 0xffu)]
    out |> push_from(data)
    out |> push_le32(crc32_of(data))
    out |> push_le32(n)
    return <- out
}

//! `bytes` written to the file at `path`
def write_fixture_bytes(path : string; bytes : array<uint8>) {
    fopen(path, "wb") $(f) {
        f |> fwrite(bytes)
    }
}
