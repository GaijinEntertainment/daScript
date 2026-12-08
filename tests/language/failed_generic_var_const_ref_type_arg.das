//! passing a const struct, container, variant, iterator, block or
//! handled value to a generic by-value `var` parameter does not
//! compile, whether the parameter is untyped or `auto(TT)`
options gen2
expect 30341:12

require daslib/rtti

struct Job {
    slot : int
}

struct Batch {
    jobs : array<Job>
}

variant Payload {
    count : int
    ratio : float
}

def take_auto_tt(var value : auto(TT)) : bool {
    return true
}

def take_untyped(var value) : bool {
    return true
}

[export]
def pass_const_args(job : Job; batch : Batch; numbers : array<int>;
                    names : table<string; int>; pair : tuple<int; float>; cells : int[2]) {
    take_auto_tt(job)
    take_untyped(job)
    take_auto_tt(batch.jobs[0])
    for (batch_job in batch.jobs) {
        take_auto_tt(batch_job)
    }
    take_auto_tt(numbers)
    take_auto_tt(names)
    take_auto_tt(pair)
    take_auto_tt(cells)
}

[export]
def pass_more_const_args(payload : Payload; source : iterator<int>; callback : block<() : int>;
                         at : LineInfo) {
    take_auto_tt(payload)
    take_auto_tt(source)
    take_auto_tt(callback)
    take_auto_tt(at)
}
