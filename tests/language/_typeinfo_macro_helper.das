options gen2
module _typeinfo_macro_helper shared public

require daslib/enum_trait

def count_of_values(value : auto(EnumT)) : int => typeinfo enum_length(type<EnumT>)
