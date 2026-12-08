' END in a SUB is not an error: the main program's ON ERROR handler doesn't run
ON ERROR GOTO Handler
PRINT "start"
Quit
PRINT "after Quit: wrong"
END

Handler:
PRINT "handler: wrong"
RESUME NEXT

SUB Quit
    PRINT "in Quit"
    END
END SUB
