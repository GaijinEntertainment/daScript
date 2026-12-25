options gen2
module _constant_expression_first shared public

require daslib/constant_expression

let FIRST_OFFSET = 1000

def private add_offset(x : int) : int => x + FIRST_OFFSET

[constant_expression(k)]
def scale_by_helper(k : int; x : int) : int => add_offset(k * x)

[constant_expression(k)]
def scale(k : int; x : int) : int => k * x + FIRST_OFFSET
