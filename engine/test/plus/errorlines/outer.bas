' Module for r4.bas, which imports inner.bas
IMPORT I FROM "inner.bas"

SUB Go
    PRINT "in outer.bas"
    I.Fail
END SUB

EXPORT Go
