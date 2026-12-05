' LINE INPUT at the keyboard: type hi and press Enter at each of the five prompts.
' LINE INPUT never prints "? ", so each OK is written over the typed hi and nothing is left.
PRINT "1>"; : LINE INPUT ""; a$: LOCATE CSRLIN - 1, 3: PRINT "OK ["; a$; "]"
LINE INPUT "2>"; b$: LOCATE CSRLIN - 1, 3: PRINT "OK ["; b$; "]"
LINE INPUT "3>", c$: LOCATE CSRLIN - 1, 3: PRINT "OK ["; c$; "]"
LINE INPUT d$: LOCATE CSRLIN - 1, 1: PRINT "OK ["; d$; "]"
' INPUT still asks with "? " after a prompt and a semicolon
INPUT "5>"; e$
