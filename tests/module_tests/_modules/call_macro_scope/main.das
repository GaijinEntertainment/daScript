options gen2

require hidden

def twice(v : int) : int => v * 2

def apply(f : function<(v : int) : int>; v : int) : int => invoke(f, v)

[export]
def test {
    verify(apply(@@twice, 21) == 42)
    verify(hidden_field_sum() == 3)
    return true
}
