//! A plain macro_error from an [infer_macro] fails the compile.
options gen2
expect 50503:2

require _malformed_tree_macros

def infer_pass_refuses {
    pass
}

[export]
def main {
    infer_pass_refuses()
}
