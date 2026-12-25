options gen2
module _constant_expression_second shared public

require daslib/constant_expression

let SECOND_OFFSET = 2000

[constant_expression(k)]
def scale(k : int; x : int) : int => k * x + SECOND_OFFSET
