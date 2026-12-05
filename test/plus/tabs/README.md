Tabs
====

`t1.bas` is indented with tabs: before a one-line `IF`, `SELECT CASE` and its `CASE`, and a statement in a `DO` loop. A tab inside a string stays a tab (`ASC` gives 9).

Before 1.3.0 this compiled in the command-line compiler but not in the browser, where the compiler didn't take a tab-indented `IF` for an `IF` ("NEXT without FOR").
