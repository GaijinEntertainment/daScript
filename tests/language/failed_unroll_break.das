//! break or continue of the unrolled loop does not compile
options gen2
options no_coverage
expect 31403:2
require daslib/unroll

[export]
def main() {
    for (_ in range(2)) {
        unroll() {
            for (i in range(4)) {
                if (i == 1) {
                    break
                }
            }
        }
        unroll() {
            for (i in range(4)) {
                if (i == 1) {
                    continue
                }
                for (j in range(3)) {
                    if (j == 1) {
                        break
                    }
                }
            }
        }
    }
}
