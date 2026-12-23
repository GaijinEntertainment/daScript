options gen2

require _fixture_typedef_used_target
require _fixture_type_name_used_enum
require _fixture_type_name_used_distinct
require _fixture_typedef_used_inferred
require jobque

[export]
def use_it() : int {
    return (typeinfo sizeof(type<TypedefTarget>) + typeinfo sizeof(type<NamedEnum>)
        + typeinfo sizeof(type<NamedDistinct>) + typeinfo sizeof(type<JobStatus>))
}
