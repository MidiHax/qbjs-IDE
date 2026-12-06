' COMMON SHARED: one variable for the program and every module that declares it
'$INCLUDE: 'types.bi'
IMPORT State FROM "state.bas"
IMPORT Boot FROM "boot.bas"
COMMON SHARED gs AS GameState
COMMON SHARED names() AS STRING
COMMON SHARED score AS INTEGER
COMMON visits AS INTEGER
DIM copy AS GameState

visits = 5
gs.room = 1
Boot.NewGame
PRINT "main: gs.room ="; gs.room; " State.Room ="; State.Room
PRINT "main: names:"; UBOUND(names); names(1); " "; names(3)
PRINT "main: score ="; score
Move 3
PRINT "main: after Move, gs.room ="; gs.room; " turns ="; gs.turns
copy = gs
copy.room = 99
PRINT "main: a copy is a copy:"; gs.room; copy.room
Bump gs
PRINT "main: passed by reference:"; gs.room
PRINT "main: visits ="; visits

SUB Move (r AS INTEGER)
    gs.room = r
    gs.turns = gs.turns + 1
    PRINT "Move: visits is not SHARED here:"; visits
END SUB

SUB Bump (g AS GameState)
    g.room = g.room + 10
END SUB
