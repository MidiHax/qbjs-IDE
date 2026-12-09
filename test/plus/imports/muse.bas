' Module for m1.bas, missing IMPORT Lib FROM "mlib.bas"
SUB Show
    PRINT Lib.Twice(2) ' error: Lib is imported by m1.bas, not here
    Lib.Hello ' error
    CALL Lib.Hello ' error
END SUB

EXPORT Show
