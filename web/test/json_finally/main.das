options gen2
options rtti
require daslib/json
require daslib/rtti
struct RowDefaults {
    tag : string = "copper"
    enabled : bool = true
    offset : int = -1
}
struct RequiredKeys {
    @always version : int = 1
    @always ids : array<int>
    extra : bool
}
struct JsonRow {
    settings : RowDefaults = RowDefaults(offset = -7)
    scale : float3 = float3(1)
}
var cleanup_count = 0
def cleanup_flow(mode : int) : int {
    for (i in range(4)){
        if (i == 0){continue}
        if (mode == 1 && i == 1){break}
        if (mode == 2 && i == 1){return 17}
    }finally{cleanup_count++}
    return 23
}finally{cleanup_count += 100}
def nested_cleanup() : int {
    return 19
}finally{
    for (i in range(2)){
        if (i == 0){continue}
        break
    }finally{cleanup_count = cleanup_count * 10 + i + 1}
    cleanup_count = cleanup_count * 10 + 3
}
[export]
def main(){
    let flags = JsonPrintFlags.omit_defaults
    var inscope keys = RequiredKeys()
    verify(sprint_json(keys, flags) == "\{\"version\":1,\"ids\":[]\}")
    var settings = RowDefaults()
    verify(sprint_json(settings, flags) == "\{\}")
    settings.tag = ""; settings.enabled = false; settings.offset = 0
    let sparse = sprint_json_at(unsafe(addr(settings)), typeinfo rtti_typeinfo(settings), flags)
    verify(sparse == sprint_json(settings, flags))
    var restored = RowDefaults()
    verify(sscan_json(sparse, restored))
    verify(!restored.enabled && restored.offset == 0 && restored.tag == "")
    var nested = JsonRow()
    nested.settings.offset = -1
    verify(sprint_json(nested, flags) == "\{\"settings\":\{\"offset\":-1\}\}")
    var inscope rows : table<string; JsonRow>
    verify(sscan_json("\{\"first\":\{\},\"second\":\{\"settings\":\{\"enabled\":false\}\}\}", rows))
    verify(rows["first"].scale == float3(1) && rows["first"].settings.enabled)
    verify(rows["second"].settings.offset == -7 && !rows["second"].settings.enabled)
    var inscope copy : table<string; JsonRow>
    verify(sscan_json(sprint_json(rows, flags), copy))
    verify(copy["first"].scale == float3(1) && copy["first"].settings.enabled)
    verify(copy["second"].settings.offset == -7 && !copy["second"].settings.enabled)
    for (input in ["null", "true", "17", "2.5", "\"text\"", "[1,2,3]", "\{\"a\":1\}"]){
        var error : string
        var value <- read_json(input, error)
        verify(empty(error)); verify(value != null)
        delete_json(value)
    }
    for (input in ["[1,", "[", "\{\"a\":", "\{", "[true false]"]){
        var error : string
        var value <- read_json(input, error)
        verify(value == null); delete_json(value)
    }
    for (mode in range(3)){
        cleanup_count = 0
        let result = cleanup_flow(mode)
        verify(result == (mode == 2 ? 17 : 23))
        verify(cleanup_count == (mode == 0 ? 104 : 102))
    }
    cleanup_count = 0
    verify(nested_cleanup() == 19)
    verify(cleanup_count == 123)
    print("JSON_FINALLY_OK\n")
}
