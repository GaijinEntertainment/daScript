options gen2
options indenting = 4

module disk_room shared public

require daslib/fio

//! `bytes` in GB (10^9 bytes), one decimal
def gb_text(bytes : int64) : string => fmt(":.1f", double(bytes) / 1000000000.0lf)

//! the bytes free under `dir`, -1 where the filesystem does not say
def free_bytes(dir : string) : int64 {
    var err = ""
    let space = disk_space(dir, err)
    return empty(err) ? int64(space.available) : -1l
}

//! the bytes free under `dir`: `given_gb` GB (10^9 bytes) where it is
//! set (>= 0) - a volume whose filesystem cannot say, or a test's
//! room -, else what the filesystem reports (`free_bytes`)
def free_under(dir : string; given_gb : int) : int64 =>
    given_gb >= 0 ? int64(given_gb) * 1000000000l : free_bytes(dir)

//! the refusal of `bytes` bytes, with `headroom` bytes to spare,
//! where `free` bytes (-1: unread) cannot hold them: `who` needs
//! the GB `place`, `parts` says what the bytes hold, `remedy` closes
//! it; "" where they fit or the room is unread
def space_refusal(who, place, parts, remedy : string; bytes, headroom, free : int64) : string {
    let need = bytes + headroom
    return "" if (free < 0l || need <= free)
    return ("{who} needs {gb_text(need)} GB {place} ({parts}, {gb_text(headroom)} GB to spare)"
        + " and {gb_text(free)} GB is free: {gb_text(need - free)} GB short - {remedy}")
}
