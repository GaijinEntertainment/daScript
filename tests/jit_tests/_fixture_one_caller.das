options gen2
options no_aot
options disable_auto_inline

require daslib/unroll

//! a child for the one-caller test. `rare` and `twice` cost LLVM far
//! more than the inline threshold. The loop in `spin` is the one
//! caller of `rare` and passes a mode of 0 to 7, so nothing takes the
//! branch on 126. `spin` calls `twice` from two places, and `kept` is
//! `noinline`; only once LLVM inlined `pick` do they read their
//! struct at constant offsets

struct Step {
    v : int[2]
}

var private cells : int[16]
var private seen : int

def rare(step : Step; mode : int) {
    let base = step.v[0]
    if (mode == 126) {
        seen += 192837465
    }
    unroll() $ {
        for (k in range(96)) {
            let at = (base + k) & 15
            if ((cells[at] & 1) == 0) {
                cells[at] = cells[at] * 3 + k
            } elif (cells[at] > 1000000) {
                cells[at] /= 7
            }
        }
    }
}

def pick(step : Step; at : int) : int => step.v[at & 1]

def twice(step : Step) {
    let base = pick(step, 0) + pick(step, 1)
    unroll() $ {
        for (k in range(96)) {
            let at = (base + k) & 15
            if ((cells[at] & 2) == 0) {
                cells[at] = cells[at] * 5 + k
            } elif (cells[at] > 1000000) {
                cells[at] /= 11
            }
        }
    }
}

[hint(noinline)]
def kept(step : Step) : int => pick(step, 0) * 3 + cells[pick(step, 1) & 15]

def spin(steps : int) : int {
    var sum = 0
    var step : Step
    for (i in range(steps)) {
        sum += cells[i & 15] & 255
        if ((i & 255) == 0) {
            step.v[0] = i
            step.v[1] = i >> 3
            rare(step, (i >> 8) & 7)
            twice(step)
            sum += kept(step)
        }
    }
    twice(step)
    return sum
}

[export]
def main {
    let sum = spin(4096)
    print("ONE_CALLER {sum + seen}\n")
}
