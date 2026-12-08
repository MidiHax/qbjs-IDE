' SYSTEM in a SUB ends the program too
PRINT "start"
Quit
PRINT "after Quit: wrong"

SUB Quit
    PRINT "in Quit"
    SYSTEM
END SUB
