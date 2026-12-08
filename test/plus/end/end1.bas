' END in a SUB ends the program: nothing after the call runs
PRINT "start"
Quit
PRINT "after Quit: wrong"

SUB Quit
    PRINT "in Quit"
    END
    PRINT "after END: wrong"
END SUB
