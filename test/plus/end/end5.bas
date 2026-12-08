' END in a SUB of an IMPORTed module ends the whole program
IMPORT Lib FROM "endlib.bas"
PRINT "start"
Lib.Quit
PRINT "after Lib.Quit: wrong"
