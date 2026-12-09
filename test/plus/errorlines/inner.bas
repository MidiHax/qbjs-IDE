' Module for outer.bas
SUB Fail
    PRINT "in inner.bas"
    ERROR 9
END SUB

EXPORT Fail
