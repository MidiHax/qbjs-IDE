Arrays in TYPEs
===============

Fixed-size arrays as `TYPE` fields, as in Basic PDS 7.1. QBasic and QB64 don't have them, so `expected.txt` was worked out by hand from QBasic's rules.

* `t1.bas`: bounds with `TO`, a `CONST` and two dimensions; `STRING * n`, `TYPE` and `DOUBLE` arrays (in both field syntaxes); starting values; `LEN` of a record and of elements; `LBOUND`/`UBOUND`; record copies, which must not share arrays; elements of records in an array (`team(1).pts(0).y`); `SWAP`; records passed to a `SUB` and a `FUNCTION`, and one declared inside a `SUB`.
* `t2.bas`: `PUT` and `GET` of records with array fields on a `RANDOM` file, a read past the end, the bytes of a record (shown in hex), and elements of array fields as `GET`/`PUT` targets on a `BINARY` file. A two-dimensional field is stored with its first subscript changing fastest: `g(0,0)`, `g(1,0)`, `g(0,1)`, `g(1,1)`.
