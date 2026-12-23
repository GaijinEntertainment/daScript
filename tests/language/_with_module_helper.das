options gen2

module _with_module_helper

require daslib/result

def private secret_add(a, b : int) : int => a + b

def private who_am_i() : int => 1

def private local_probe() : int => 7

def private secret_generic(x : auto(TT)) : TT => secret_scale > 0 ? x + x : x

let private secret_scale = 3

var private secret_counter = 0

struct private SecretBox {
    value : int
}

enum private SecretEnum {
    Alpha
    Beta
    Gamma
}

typedef private SecretAlias = int

typedef private SecretOption = Option<int>

var public default_source = 11

[sideeffects]
def public default_from_call() : int => default_source + 2

def public default_target(x : int) : int => x + 14

def public default_reads_global(value : int = default_source) : int => value

def public default_calls_function(value : int = default_from_call()) : int => value

def public default_address(f : function<(x : int) : int> = @@default_target) : int => invoke(f, 0)

def public default_of_generic(key; value : int = default_source) : int => value
