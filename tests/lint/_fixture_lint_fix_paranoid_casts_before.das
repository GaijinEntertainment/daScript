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
    var t = int64(length(s))
    t += int64(arr |> length())
    t += int64(to_int(s))
    t += int64(to_int(s, true))
    t += int64(length(s) /* chars */)
    return uint64(length(arr)) + uint64(t)
}

def grow_to(var arr : array<auto(numT)>; n : int | int64) {
    arr |> resize(n)
}

def narrowing(n : int64; u : uint64; var arr : array<int>) : int {
    arr |> resize(int(n))
    arr |> reserve(int(u))
    arr |> grow_to(int(n))
    var total = 0
    for (i in range(int(n))) {
        total += arr[i]
    }
    for (i in range(0, int(n))) {
        total += i
    }
    return total
}

def products(s : string; a : int) : int64 {
    let x = int64(length(s) * 4)
    let y = int64(length(s) * a + 1)
    let z = 100l / int64(a * length(s))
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
    return us + int64(find(s, "(") * 2 + length(arr))
}

struct Took {
    us : int64
    n : int64
}

def clocks(t0, n : int64) : uint64 {
    var us = int64(get_time_usec(t0))
    us += int64(get_time_usec(t0)) - n
    us -= n - int64(get_time_usec(t0))
    us += int64(get_time_usec(t0)) / 1000l
    us += n * int64(get_time_usec(t0))
    us += n / int64(get_time_usec(t0))
    us = max(int64(get_time_usec(t0)), us)
    us += -int64(get_time_usec(t0))
    if (int64(get_time_usec(t0)) > n) {
        us = n
    }
    us = n > 0l ? int64(get_time_usec(t0)) : n
    let took = Took(us = int64(get_time_usec(t0)), n = n)
    us += took.us
    let said = "{int64(get_time_usec(t0))} us"
    return empty(said) ? 0ul : uint64(get_time_usec(t0))
}

def sum_body(s : string; a : int) : int64 => int64(length(s) * a - 1) // the pad
