//! A plain macro_error from a [post_rewrite_macro] fails the compile.
options gen2
expect 50503

require _malformed_tree_macros

def post_rewrite_refuses {
    pass
}

[export]
def main {
    post_rewrite_refuses()
}
