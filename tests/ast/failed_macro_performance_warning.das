//! A macro_performance_warning from an [infer_macro] is error
//! 31208 and fails the compile.
options gen2
expect 31208, 50503

require _malformed_tree_macros

def infer_pass_warns_performance {
    pass
}

[export]
def main {
    infer_pass_warns_performance()
}
