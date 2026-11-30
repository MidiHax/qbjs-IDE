QBJS+ tests
===========

These programs check the changes QBJS+ makes to QBJS (see [CHANGES-FROM-QBJS.md](../../CHANGES-FROM-QBJS.md)). Each folder has a README saying what its programs check, and an `expected.txt` with the right output. Most of that output comes from QB64, and some is worked out from QBasic's rules where QB64 can't run the program.

They are run by hand, in the [QBJS+ IDE](https://github.com/MidiHax/qbjs-IDE). "The Code tab", "the Output screen" and "the Files tab" in the READMEs are its tabs. Upload a folder on the Files tab, open a program, run it, and compare the screen (and for some tests, the files the program writes) with `expected.txt`.

Upstream QBJS's own tests are in `test/`: run `test/all-tests.bas`, which reports each suite on the browser console.
