//! a class whose generic static method a same-named class of the
//! fixture hides, in a module the helper's generic cannot see
options gen2
module _static_member_other public

class TwinGeneric {
    def static pick(v : auto) : int => 2
}
