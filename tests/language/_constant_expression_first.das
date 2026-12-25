options gen2
module _constant_expression_first shared public

require daslib/constant_expression

let FIRST_OFFSET = 1000

[constant_expression(k)]
def scale(k : int; x : int) : int => k * x + FIRST_OFFSET
