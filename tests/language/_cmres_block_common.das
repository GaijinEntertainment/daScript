options gen2
module _cmres_block_common shared public

struct BlockReply {
    code : int
    message : string
    delay : int
}

[never_inline]
def call_with_result(cb : block<(value : int) : void>) : BlockReply {
    invoke(cb, 7)
    return BlockReply(code = 19, message = "callee", delay = 23)
}

def private operator :=(var into : string&; _from : string) {
    into !== "by operator"
}

def private operator =(var into : string&; _from : string) {
    into !== "by assignment"
}

def public clone_text(from : string) : string {
    var copy : string
    copy := from
    return copy
}

def public copy_text(from : string) : string {
    var copy : string
    copy = from
    return copy
}

def public clone_string_keys(from : table<string; int> | #; names : table<string> | #) {
    var copy : tuple<by_name : table<string; int>; names : table<string>>
    copy.by_name := from
    copy.names := names
    return <- copy
}
