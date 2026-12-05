' Text is drawn in the font's own pixels: POINT reads back the letter H as
' the VGA 8x16 font has it, with only the text colour (#) and the
' background (.), and no in-between colours (?). The two colours are read
' from the screen (a blank pixel, and the H's left stem), since POINT gives
' a 32-bit colour in QBJS+ and a palette index in QB64.
SCREEN 12
COLOR 15: PRINT "H"
bg = POINT(7, 0): fg = POINT(0, 8)
DIM r$(15)
FOR y = 0 TO 15
  FOR x = 0 TO 7
    p = POINT(x, y)
    IF p = fg THEN
      c$ = "#"
    ELSEIF p = bg THEN
      c$ = "."
    ELSE
      c$ = "?"
    END IF
    r$(y) = r$(y) + c$
  NEXT
NEXT
FOR y = 0 TO 15: PRINT r$(y): NEXT
