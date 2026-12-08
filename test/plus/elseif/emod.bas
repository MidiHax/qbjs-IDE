' Module for e1.bas: the same code as in e1.bas, in a SUB
SUB Test
    DIM k AS INTEGER
    FOR k = 1 TO 4
        IF k = 1 THEN
            PRINT "one"
        ELSEIF k = 2 THEN
            PRINT "two"
        ELSE IF k = 3 THEN ' a new IF block inside the ELSE, with its own END IF
            PRINT "three"
        ELSE
            PRINT "four"
        END IF
        END IF
    NEXT k
    IF k = 0 THEN
        PRINT "never"
    ELSE PRINT "a statement after ELSE on its line"
    END IF
    IF k = 0 THEN
        PRINT "never"
    ELSE: PRINT "and after ELSE:"
    END IF
    IF k = 5 THEN PRINT "one-line IF" ELSE PRINT "never"
END SUB

EXPORT Test
