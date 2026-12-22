//fmt:ignore-file
options gen2
options auto_inline_functions = false

require strings
require daslib/fio
require math

def clones(s : string; var strs : array<string>) : string {
    strs |> push_clone(s)
    var copy := s
    copy := s
    return copy
}

def lengths(s : string; arr : array<int>) : uint64 {
    var t = long_length(s)
    t += long_length(arr)
    t += to_int64(s, false)
    t += to_int64(s, true)
    t += int64(length(s) /* chars */)
    return uint64(long_length(arr)) + uint64(t)
}

def grow_to(var arr : array<auto(numT)>; n : int | int64) {
    arr |> resize(n)
}

def narrowing(n : int64; u : uint64; var arr : array<int>) : int {
    arr |> resize(n)
    arr |> reserve(int64(u))
    arr |> grow_to(n)
    var total = 0
    for (i in range64(n)) {
        total += arr[i]
    }
    for (i in range(0, int(n))) {
        total += i
    }
    return total
}

def products(s : string; a : int) : int64 {
    let x = long_length(s) * 4l
    let y = long_length(s) * int64(a) + 1l
    let z = 100l / (int64(a) * long_length(s))
    return x + y + z
}

def get_time_usec(var steps : int64&) : int {
    steps += 10l
    return int(steps / 10l)
}

def piped(s : string; arr : array<int>; t0 : int64) : int64 {
    var steps = 30l
    var us = int64(get_time_usec(steps))
    us += (t0 |> get_time_usec()) |> int64()
    us += (arr |> length()) |> int64()
    us += (s |> to_int()) |> int64()
    us += ((arr |> length()) * 3) |> int64()
    return us + (int64(find(s, "(")) * 2l + long_length(arr))
}

struct Took {
    us : int64
    n : int64
}

def clocks(t0, n : int64) : uint64 {
    var us = get_time_nsec(t0) / 1000l
    us += get_time_nsec(t0) / 1000l - n
    us -= n - get_time_nsec(t0) / 1000l
    us += get_time_nsec(t0) / 1000l / 1000l
    us += n * (get_time_nsec(t0) / 1000l)
    us += n / (get_time_nsec(t0) / 1000l)
    us = max(get_time_nsec(t0) / 1000l, us)
    us += -(get_time_nsec(t0) / 1000l)
    if (get_time_nsec(t0) / 1000l > n) {
        us = n
    }
    us = n > 0l ? get_time_nsec(t0) / 1000l : n
    let took = Took(us = get_time_nsec(t0) / 1000l, n = n)
    us += took.us
    let said = "{get_time_nsec(t0) / 1000l} us"
    return empty(said) ? 0ul : uint64(get_time_nsec(t0) / 1000l)
}

def sum_body(s : string; a : int) : int64 => long_length(s) * int64(a) - 1l // the pad
