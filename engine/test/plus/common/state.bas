' A module that reads the shared state. It is imported by both c1.bas and boot.bas.
'$INCLUDE: 'types.bi'
COMMON SHARED gs AS GameState

FUNCTION Room%
    Room% = gs.room
END FUNCTION

EXPORT Room
