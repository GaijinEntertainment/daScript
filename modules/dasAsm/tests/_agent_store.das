options gen2
options no_global_variables = false
module _agent_store shared public

require daslib/apply_in_context
require daslib/debugger

var private second : array<int>
var private first : array<int>

class StoreAgent : DapiDebugAgent {
}

[export, unused_argument(ctx)]
def private install_store(ctx : Context) {
    install_new_debug_agent(new StoreAgent(), "agent_store")
}

def start_store() {
    if (!has_debug_agent_context("agent_store") && !is_in_debug_agent_creation()) {
        unsafe(fork_debug_agent_context(@@install_store))
    }
}

[apply_in_context(agent_store)]
def store_first(value : int) : bool {
    first |> push(value)
    return true
}

[apply_in_context(agent_store)]
def store_second(value : int) : bool {
    second |> push(value)
    return true
}

[apply_in_context(agent_store)]
def store_state() : int {
    var sum = length(first) * 1000 + length(second) * 100
    for (v in first) {
        sum += v
    }
    return sum
}
