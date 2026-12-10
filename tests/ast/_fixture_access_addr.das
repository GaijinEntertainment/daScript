options gen2

struct AddrPair {
    a : int
    b : int
}

[never_inline]
def addr_bump(var x : int&) {
    x++
}

[never_inline]
def addr_peek(x : int const&) : int {
    return x
}

[never_inline]
def addr_call(blk : block<(v : int) : int>) : int {
    return invoke(blk, 3)
}

[export, sideeffects]
def addr_probe(n : int; var m : int) : int {
    var plain = n
    plain += n
    plain++
    plain = plain * 2
    var by_mut = n
    addr_bump(by_mut)
    var by_const = n
    let peeked = addr_peek(by_const)
    var aliased = n
    var other & = aliased
    other = 5
    var addressed = n
    unsafe {
        var p = addr(addressed)
        *p = 7
    }
    var fielded = AddrPair(a = n, b = n)
    fielded.a += 1
    var in_block = n
    let from_block = addr_call() $(v) {
        var block_local = v
        block_local += in_block
        in_block = block_local
        return block_local + v
    }
    var in_try = n
    try {
        var try_local = in_try
        try_local += 1
        in_try = try_local
    } recover {
        in_try = 0
    }
    let lanes_read = float2(float(n), 1.)
    let lane_sum = lanes_read.x * lanes_read.y + lanes_read.yx.x
    var lane_written = float2(float(n), 1.)
    lane_written.y = lane_sum
    var cells : int[8]
    var moved : int?
    unsafe {
        moved = addr(cells[0])
        moved += n
        moved++
        moved--
        moved -= 1
        *moved = n
    }
    var move_dst = 0
    var move_src = n
    move_dst <- move_src
    var init_src = n + 1
    var init_dst <- init_src
    var total = cells[n] + move_dst + init_dst
    for (i in range(n)) {
        total += i
    }
    m += 1
    return (plain + by_mut + peeked + aliased + addressed + fielded.a + in_block + from_block
        + total + m + in_try + int(lane_sum) + int(lane_written.x))
}
