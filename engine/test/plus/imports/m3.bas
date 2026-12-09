' A SUB of a module that is not imported: m3.bas does not compile
PRINT "start"
CALL Tool.Start ' error: no SUB Tool.Start
Tool.Finish 1 ' error
