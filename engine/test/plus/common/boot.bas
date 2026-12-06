' A module that sets up the shared state
'$INCLUDE: 'types.bi'
IMPORT State FROM "state.bas"
COMMON SHARED gs AS GameState
COMMON SHARED names() AS STRING
COMMON SHARED score%

SUB NewGame
    gs.room = 7
    gs.turns = 0
    REDIM names(1 TO 3) AS STRING
    names(1) = "Ireena": names(2) = "Ismark": names(3) = "Strahd"
    score% = 42
    PRINT "boot: State.Room ="; State.Room
END SUB

EXPORT NewGame
