options gen2
options no_aot
require daslib/strings_boost

def twice(text : string) : string => "{capitalize(text)}{capitalize(text)}"

[export]
def run_both() {
    verify(twice("ab") == "AbAb")
    verify(is_jit_function(@@twice) && !is_aot_function(@@twice))
    verify(is_aot_function(@@capitalize) && !is_jit_function(@@capitalize))
}
