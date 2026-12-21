options gen2
options indenting = 4

require mc_extern_lib

//! the call puts the other module's proxy into this script's record
def drv_extern(call_extern : bool) : int => call_extern ? mc_extern_nope(2) : 0

[export]
def main() {
    print("EXTERN_DRV={mc_extern_probe() + drv_extern(false)}\n")
}
