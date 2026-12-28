options gen2
options indenting = 4
options no_aot = true // the macro runs only while the program compiles

module _rows shared private

require daslib/ast_boost
require daslib/templates_boost
require daslib/macro_boost
require daslib/strings_boost

//! `bits_rows("sin", "v1 v3", X)` saves the rows `sin.v1` and
//! `sin.v3`: the function's results over the fields `v1` and `v3` of
//! each input. A function of one number has a row `sin_loop.v1` too:
//! the same results from a loop the JIT may run several lanes wide.
[call_macro(name="bits_rows")]
class BitsRowsMacro : AstCallMacro {
    def override visit(prog : ProgramPtr; mod : Module?;
                       var expr : ExprCallMacro?) : ExpressionPtr {
        let count = length(expr.arguments)
        macro_verify(count >= 3 && count <= 5, prog, expr.at,
            "expecting bits_rows(function, shapes, inputs...)")
        macro_verify(expr.arguments[0] is ExprConstString && expr.arguments[1] is ExprConstString,
            prog, expr.at, "the function and the shapes are string literals")
        let fn = string((expr.arguments[0] as ExprConstString).value)
        let shapes = string((expr.arguments[1] as ExprConstString).value)
        var rows : array<ExpressionPtr>
        for (shape in split(shapes, " ")) {
            let row = "{fn}.{shape}"
            let a = expr.arguments[2]
            if (count == 3) {
                rows |> push <| qmacro(save($v(row), [for (x in $e(a).$f(shape)); $c(fn)(x)]))
                if (shape |> ends_with("1")) {
                    let loop_row = "{fn}_loop.{shape}"
                    rows |> push <| qmacro_block() {
                        var results <- [for (x in $e(a).$f(shape)); $c(fn)(x)]
                        for (x, result in $e(a).$f(shape), results) {
                            result = $c(fn)(x)
                        }
                        save($v(loop_row), results)
                    }
                }
            } elif (count == 4) {
                let b = expr.arguments[3]
                rows |> push <| qmacro(save($v(row),
                    [for (x, y in $e(a).$f(shape), $e(b).$f(shape)); $c(fn)(x, y)]))
            } else {
                let b = expr.arguments[3]
                let c = expr.arguments[4]
                rows |> push <| qmacro(save($v(row),
                    [for (x, y, z in $e(a).$f(shape), $e(b).$f(shape), $e(c).$f(shape));
                        $c(fn)(x, y, z)]))
            }
        }
        return <- qmacro_block() {
            $b(rows)
        }
    }
}
