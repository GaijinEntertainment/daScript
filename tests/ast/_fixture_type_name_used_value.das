options gen2

require _fixture_type_name_used_enum

[export]
def use_it() : int {
    return typeinfo sizeof(NamedEnum.one)
}
