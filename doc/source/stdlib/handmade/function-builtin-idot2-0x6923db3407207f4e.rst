Dots `a` and `b` in pairs of 16-bit lanes into 32-bit lanes: lane `i` is `a[2i] * b[2i] + a[2i+1] * b[2i+1]`, added to `acc` when given. A sum that leaves the `int` range wraps.
