' A module that uses another module without importing it: m1.bas does not compile.
' m1.bas imports mlib.bas as Lib, but muse.bas uses Lib without its own IMPORT.
IMPORT Lib FROM "mlib.bas"
IMPORT Use FROM "muse.bas"
PRINT Lib.Twice(1)
Use.Show
