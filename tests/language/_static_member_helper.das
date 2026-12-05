//! classes with static methods for a test in another module: one
//! of its own, a public and a private twin of the test's classes,
//! a global named as a class, and a generic that calls a static
//! method of the class it is instanced for
options gen2
module _static_member_helper public

class RemoteCounter {
    static hits : int = 0
    def static bump(step : int = 1) : int {
        hits += step
        return hits
    }
    def private static secret(scale : int = 1) : int => 7 * scale
}

class RemoteTwin {
    def static which() : int => 2
}

class private HiddenTwin {
    def static which() : int => 2
}

var AmbiguousDot = 1

def bump_through(kind : auto(TT)) : int => type<TT>.bump()

def secret_positional(kind : auto(TT)) : int => type<TT>.secret(2)

def secret_named(kind : auto(TT)) : int => type<TT>.secret([scale = 3])

def pick_through(kind : auto(TT)) : int => type<TT>.pick([1, 2])
