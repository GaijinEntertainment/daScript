//! A macro_style_warning from an [infer_macro] is error
//! 31209 and fails the compile.
options gen2
expect 31209, 50503

require _malformed_tree_macros

def infer_pass_warns_style {
    pass
}

[export]
def main {
    infer_pass_warns_style()
}
