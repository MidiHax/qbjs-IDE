' Module for e3.bas
SUB Test (k AS INTEGER)
    IF k = 1 THEN
        PRINT "one"
    ELSE IF k = 2 THEN ' error: explains ELSE IF
        PRINT "two"
    END IF
END SUB ' error: the IF on line 3 has no END IF

EXPORT Test
