options gen2
options strict_math

require dastest/testing_boost public
require math

let INF = 1.0lf / 0.0lf // nolint:LINT006 - infinity is meant

def near(a, b, tolerance : double) : bool => a == b || abs(a - b) <= tolerance * abs(b)

//! `cases` pairs an argument with the double nearest the true value
def expect_doubles(t : T?; name : string; cases : array<tuple<double; double>>;
                   of_double : block<(x : double) : double>) {
    for ((x, y) in cases) {
        let d = invoke(of_double, x)
        t |> success(near(d, y, 4.5e-16lf), "{name}({x}lf) is {y}, not {d}")
    }
}

//! the arguments of `cases` are floats exactly
def expect_values(t : T?; name : string; cases : array<tuple<double; double>>;
                  of_double : block<(x : double) : double>;
                  of_float : block<(x : float) : float>) {
    expect_doubles(t, name, cases, of_double)
    for ((x, y) in cases) {
        let f = double(invoke(of_float, float(x)))
        t |> success(near(f, double(float(y)), 1.2e-7lf), "{name}({x}) is {y}, not {f}")
    }
}

[test(description = "under strict_math sin, cos, tan, asin, acos, atan and atan2 are the true values within two units of the last place of a double and one of a float")]
def test_strict_trigonometric_values(t : T?) {
    expect_values(t, "sin", [
        (0.3125lf, 0.30743851458038085lf), (-7.25lf, -0.8230808790115055lf),
        (1000000.0lf, -0.34999350217129294lf)],
        $(x) => sin(x), $(x) => sin(x))
    expect_values(t, "cos", [
        (0.3125lf, 0.9515679480481722lf), (-7.25lf, 0.5679241732886948lf),
        (1000000.0lf, 0.9367521275331447lf)],
        $(x) => cos(x), $(x) => cos(x))
    expect_values(t, "tan", [
        (0.3125lf, 0.32308624435174554lf), (-7.25lf, -1.4492795301268253lf),
        (1000000.0lf, -0.373624453987599lf)],
        $(x) => tan(x), $(x) => tan(x))
    expect_values(t, "asin", [
        (0.3125lf, 0.31782370392788073lf), (-0.96875lf, -1.3201406644587659lf)],
        $(x) => asin(x), $(x) => asin(x))
    expect_values(t, "acos", [
        (0.3125lf, 1.252972622867016lf), (-0.96875lf, 2.8909369912536627lf)],
        $(x) => acos(x), $(x) => acos(x))
    expect_values(t, "atan", [
        (0.3125lf, 0.3028848683749714lf), (-7.25lf, -1.433730152484709lf),
        (1000000.0lf, 1.5707953267948966lf)],
        $(x) => atan(x), $(x) => atan(x))
    expect_values(t, "atan2", [
        (0.3125lf, 3.017237659043032lf), (-7.25lf, -1.9028557943377822lf)],
        $(x) => atan2(x, -2.5lf), $(x) => atan2(x, -2.5))
}

[test(description = "under strict_math sinh, cosh, tanh, asinh, acosh and atanh are the true values within two units of the last place of a double and one of a float, infinite where that overflows")]
def test_strict_hyperbolic_values(t : T?) {
    expect_values(t, "sinh", [
        (0.3125lf, 0.31761115611357726lf), (-7.25lf, -704.0520690151534lf),
        (60.5lf, 9.414259374429257e25lf), (710.25lf, 1.4342530302495124e308lf), (710.875lf, INF),
        (-711.5lf, -INF)],
        $(x) => sinh(x), $(x) => sinh(x))
    expect_values(t, "cosh", [
        (0.3125lf, 1.049226785060219lf), (-7.25lf, 704.0527791895422lf),
        (60.5lf, 9.414259374429257e25lf), (710.25lf, 1.4342530302495124e308lf), (710.875lf, INF),
        (-711.5lf, INF)],
        $(x) => cosh(x), $(x) => cosh(x))
    expect_values(t, "tanh", [
        (0.3125lf, 0.3027097293321085lf), (-7.25lf, -0.9999989913051835lf), (60.5lf, 1.0lf)],
        $(x) => tanh(x), $(x) => tanh(x))
    expect_values(t, "asinh", [
        (0.3125lf, 0.3076250673886191lf), (-7.25lf, -2.678871313462426lf),
        (1000000.0lf, 14.50865773852447lf)],
        $(x) => asinh(x), $(x) => asinh(x))
    expect_values(t, "acosh", [
        (1.03125lf, 0.2493534938428855lf), (7.25lf, 2.669358110903154lf),
        (1000000.0lf, 14.508657738523969lf)],
        $(x) => acosh(x), $(x) => acosh(x))
    expect_values(t, "atanh", [
        (0.3125lf, 0.32331358246252623lf), (-0.96875lf, -2.0715673631957663lf)],
        $(x) => atanh(x), $(x) => atanh(x))
}

[test(description = "under strict_math exp, exp2, expm1, log, log2, log10, log1p, cbrt and pow are the true values within two units of the last place of a double and one of a float, infinite where that overflows")]
def test_strict_exponential_values(t : T?) {
    expect_values(t, "exp", [
        (0.3125lf, 1.3668379411737963lf), (-7.25lf, 0.000710174388842549lf),
        (88.5lf, 2.7230878250681117e38lf), (709.75lf, 1.7398368732641605e308lf), (710.0lf, INF)],
        $(x) => exp(x), $(x) => exp(x))
    expect_values(t, "exp2", [
        (0.3125lf, 1.241857812073484lf), (-7.25lf, 0.0065695032441696445lf),
        (1023.5lf, 1.2711610061536464e308lf), (1024.0lf, INF)],
        $(x) => exp2(x), $(x) => exp2(x))
    expect_values(t, "expm1", [
        (0.0009765625lf, 0.0009770394924165351lf), (-7.25lf, -0.9992898256111574lf),
        (709.75lf, 1.7398368732641605e308lf), (710.0lf, INF)],
        $(x) => expm1(x), $(x) => expm1(x))
    expect_values(t, "log", [
        (0.3125lf, -1.1631508098056809lf), (1.0009765625lf, 0.0009760859730554589lf),
        (1000000.0lf, 13.815510557964274lf)],
        $(x) => log(x), $(x) => log(x))
    expect_values(t, "log2", [
        (0.3125lf, -1.6780719051126376lf), (1.0009765625lf, 0.0014081943928083889lf),
        (1000000.0lf, 19.931568569324174lf)],
        $(x) => log2(x), $(x) => log2(x))
    expect_values(t, "log10", [
        (0.3125lf, -0.5051499783199059lf), (1.0009765625lf, 0.00042390875196115195lf),
        (1000000.0lf, 6.0lf)],
        $(x) => log10(x), $(x) => log10(x))
    expect_values(t, "log1p", [
        (0.0009765625lf, 0.0009760859730554589lf), (-0.96875lf, -3.4657359027997265lf),
        (1000000.0lf, 13.815511557963774lf)],
        $(x) => log1p(x), $(x) => log1p(x))
    expect_values(t, "cbrt", [
        (0.3125lf, 0.6786044041487267lf), (-7.25lf, -1.9354383203138983lf),
        (1000000.0lf, 100.0lf)],
        $(x) => cbrt(x), $(x) => cbrt(x))
    expect_values(t, "pow", [
        (0.3125lf, 0.41796269061026375lf), (7.25lf, 4.4182827462559lf),
        (1000000.0lf, 31622.776601683792lf)],
        $(x) => pow(x, 0.75lf), $(x) => pow(x, 0.75))
}

[test(description = "under strict_math hypot, fmod and remainder are the true values within two units of the last place of a double and one of a float")]
def test_strict_division_values(t : T?) {
    expect_values(t, "hypot", [
        (0.3125lf, 2.5194555463432966lf), (-7.25lf, 7.668930825088983lf)],
        $(x) => hypot(x, 2.5lf), $(x) => hypot(x, 2.5))
    expect_values(t, "fmod", [
        (0.3125lf, 0.3125lf), (-7.25lf, -2.25lf), (1000000.5lf, 0.5lf)],
        $(x) => fmod(x, 2.5lf), $(x) => fmod(x, 2.5))
    expect_values(t, "remainder", [
        (0.3125lf, 0.3125lf), (-7.0lf, 0.5lf), (1000001.0lf, 1.0lf)],
        $(x) => remainder(x, 2.5lf), $(x) => remainder(x, 2.5))
}

[test(description = "under strict_math log, log2 and log10 of zero are minus infinity and those of a negative number are NaN, for a double, a float and a lane")]
def test_strict_logarithms_outside_their_range(t : T?) {
    for (x in [0.0, -2.0]) {
        let wide = double(x)
        let lanes = float4(x)
        for (y in [log(wide), log2(wide), log10(wide), double(log(x)), double(log2(x)),
                double(log10(x)), double(log(lanes).x), double(log2(lanes).y),
                double(log10(lanes).z)]) {
            t |> success(x == 0.0 ? y == -INF : is_nan(y), "of {x}: {y}")
        }
    }
}

var g_edge = 1.0

[test(description = "under strict_math smoothstep with both edges at x is NaN for a float and 1 in each lane of a vector, as without the option")]
def test_strict_smoothstep_of_equal_edges(t : T?) {
    let edges = float4(g_edge)
    t |> success(is_nan(smoothstep(g_edge, g_edge, g_edge)), "a float")
    t |> equal(smoothstep(edges, edges, edges), float4(1.0))
}

[test(description = "under strict_math a double function is within two units of the last place where a float has no such argument: a subnormal of log, pow and cbrt, a huge angle of sin, and sides of hypot and an argument of asinh whose squares overflow or vanish")]
def test_strict_values_at_the_ends_of_a_double(t : T?) {
    expect_doubles(t, "log", [(1.0e-310lf, -713.8013788281542lf)], $(x) => log(x))
    expect_doubles(t, "pow", [(1.0e-310lf, 9.999999999999986e-156lf)], $(x) => pow(x, 0.5lf))
    expect_doubles(t, "cbrt", [(1.0e-310lf, 4.641588833612774e-104lf)], $(x) => cbrt(x))
    expect_doubles(t, "sin", [(1.0e300lf, -0.8178819121159085lf)], $(x) => sin(x))
    expect_doubles(t, "asinh", [(3.0e200lf, 462.3087780680372lf)], $(x) => asinh(x))
    expect_doubles(t, "hypot", [(3.0e200lf, 5.0e200lf)], $(x) => hypot(x, 4.0e200lf))
    expect_doubles(t, "hypot", [(3.0e-200lf, 5.0e-200lf)], $(x) => hypot(x, 4.0e-200lf))
}
