TYPE field tests
================

The compiler checks the field names in references to `TYPE` variables, so that a misspelled or missing field is a compile error on its line. QBJS compiled such a reference as it was written, and at run time it was `undefined`: it read as an empty value, or failed later inside a built-in function with an error that named no line (such as "Method argument 1 is required").

* `f1.bas` uses fields that are right: nested `TYPE`s, array elements and array fields, a field inside a subscript, field names in another case (`p.at.Y` for the field `y`, which upstream read as a different, empty property), a variable whose name has a period in it (`my.count`), numbers and text with periods, a module function (`Lib.Twice` in `flib.bas`), and `TYPE` parameters of a `SUB` and a `FUNCTION`. It compiles without errors and prints the values in `expected.txt`.
* `f2.bas` has misspelled and missing fields, in nested `TYPE`s, array elements, a subscript, a one-line `IF` and a `SUB`. Each one is a compile error naming the `TYPE`, the field and the reference. `p.doors(1).label.length` is not an error: `label` is a `STRING`, and QBJS programs may keep JavaScript objects in fields that are not a `TYPE`, so the check stops there.

`f.bi` holds the `TYPE`s.
