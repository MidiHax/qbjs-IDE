COMMON tests
============

`COMMON SHARED` shares a variable between the program and the modules it `IMPORT`s (see
[CHANGES-FROM-QBJS.md](../../../CHANGES-FROM-QBJS.md)). QB64 has no `IMPORT`, so `expected.txt`
was worked out from the rules, not taken from QB64.

`c1.bas` imports `state.bas` and `boot.bas`, and `boot.bas` imports `state.bas` too. All three
declare `COMMON SHARED gs AS GameState`. It checks that:
* a value set in a module's `SUB` (`Boot.NewGame`) is seen by the program and by another module
  (`State.Room`), including a module imported twice;
* importing a module doesn't reset a value the program set before (`gs.room = 1` is replaced by
  `NewGame`'s 7, not by the module's starting value);
* a `COMMON SHARED` array (`names()`) sized with `REDIM` in a module has that size in the program;
* `score%` in one module and `score AS INTEGER` in the program are the same variable;
* `COMMON SHARED` is seen in a `SUB` (`Move`), but `COMMON` without `SHARED` (`visits`) is not;
* assigning a `COMMON` record copies it, and passing one to a `SUB` passes it by reference.

`c2.bas` doesn't run: each `COMMON` line in it is a compile error, listed on the Messages tab:
a type that differs from another module's, a named block, a `DIM` of a `COMMON` variable, and
`COMMON` inside a `SUB`.

Upload the folder on the Files tab, open `c1.bas` (and then `c2.bas`), run it, and compare with
`expected.txt`.
