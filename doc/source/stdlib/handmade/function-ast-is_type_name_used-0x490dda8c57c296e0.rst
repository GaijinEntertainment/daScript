True when ``program``'s own module wrote as a type a name that ``module`` declares - a structure, an
enumeration, a handled or distinct type, or a typedef. The typed tree can lose that name:
``typeinfo`` folds to a constant, a ``static_if`` branch that is not taken is dropped, and an alias
is replaced with the type it stands for. This is the record of the reference. A constructor call
inside ``with (module X)`` is looked up from ``X`` and does not count. Neither does a parent class,
nor an enumeration or bitfield named only in front of a value, as in ``E.one``.
