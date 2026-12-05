Unit Tests: design
==================

A **Unit Tests** tab that finds test files in the file system, shows them as a tree, runs
tests at any level and shows each test's result and output.

Status: built (`unittests.js`, the Unit Tests section of `app.js`), with the decisions in 8.
The print hook (6a) is in QBJS+ 1.2.0.


1. What a test is
-----------------
A test file is a BASIC source file whose name ends in `.tst` (any case, as with every name in
the VFS). It is an ordinary program:

```basic
' math.tst
'$INCLUDE: '../lib/math.bi'
DIM SHARED fixture(10)          ' module-level code is setup, run before the test(s)

FUNCTION AddsTwoNumbers%
    PRINT "2 + 2 ="; AddInts(2, 2)
    AddsTwoNumbers% = (AddInts(2, 2) = 4)
END FUNCTION

FUNCTION EmptyStringHasNoLength%
    EmptyStringHasNoLength% = (LEN("") = 0)
END FUNCTION

FUNCTION Near% (a!, b!)          ' has parameters: a helper, not a test
    Near% = ABS(a! - b!) < 0.0001
END FUNCTION
```

Rules:

* **A test is a `FUNCTION` without parameters.** A `FUNCTION` with parameters, a string
  `FUNCTION` (`Name$`) and every `SUB` are helpers. This lets a test file hold its own helpers, which the spec's "each
  FUNCTION is a unit test" would otherwise forbid.
* **Result:** non-zero is a pass, zero is a fail. QBasic's true is `-1`; QBJS gives `1` for a
  comparison such as `(x = 4)` (it keeps JavaScript's `true`), and both pass.
* **Errors fail the test:** a compile error fails every test in the file; a run-time error,
  `END`/`SYSTEM` inside the test, or running past the time limit (default 10 s, see 6) fails
  that test, with the reason shown in the output pane.
* The module-level code of the file runs before each test (or each run of the file, see 5),
  so it is the place for setup: `DIM SHARED`, `$INCLUDE`, `TYPE`s, `CONST`s.
* The tests and their order come from `parseOutline()` (`app.js`), the same scanner as the
  Outline pane, so no compile is needed to build the tree.


2. The tab
----------
A new standard tab, **Unit Tests**, after Files:

```
┌ Unit Tests ──────────────────────────────────────────────────────────────────┐
│ [▶ Run] [▶ Run Failed] [■ Stop]   12 passed · 1 failed · 3 not run   [filter] │
├───────────────────────────────┬──────────────────────────────────────────────┤
│ ✗ /                           │ math.tst › AddsTwoNumbers        ✗ failed    │
│   ✗ lib                       │ ──────────────────────────────────────────── │
│     ✗ math.tst                │  2 + 2 = 5                                   │
│       ✓ EmptyStringHasNoLength│                                              │
│       ✗ AddsTwoNumbers        │  Returned 0 (false)            12 ms         │
│   ✓ games                     │                                              │
│     ✓ snake.tst               │                                              │
│       ✓ MovesRight            │                                              │
│       ✓ GrowsWhenEating       │                                              │
│   · new.tst                   │                                              │
│       · FirstTest             │                                              │
└───────────────────────────────┴──────────────────────────────────────────────┘
```

* **Left: Test Tree.** Folders → `.tst` files → test functions. Only folders that contain
  test files (at any depth) appear. Folders and files open and close; the state is kept
  while the page is open. Styled like the Watch pane's tree (`role="tree"`, arrow keys:
  Up/Down move, Right/Left open/close, Enter runs, Space shows output).
* **Right: Output.** For a test: its `PRINT` output and `_ECHO`/`_LOG...` messages in the
  order written, then the result line (returned value, or the error with its line, which
  is a link that opens the file at that line), and the time taken. For a file or folder:
  a summary (passed / failed / not run) and the list of failed tests, each a link.
* **Toolbar:** Run (the selected node, or everything if nothing is selected), Run Failed,
  Stop, the counts, a filter by name. Each tree row also gets a small ▶ on hover, so any
  level can be run with one click.
* **Double-click** a file opens it in the Code tab; double-click a test opens the file and
  goes to the test's `FUNCTION` line.
* The tab's label gets a count badge when tests fail (like Messages), red, so a failure is
  seen from other tabs.


3. Status icons
---------------
Each node has one of four states:

| State | Icon | Test | File / folder |
|---|---|---|---|
| passed | green ✓ | returned non-zero | every test under it passed |
| failed | red ✗ | returned 0, or an error | any test under it failed |
| running | spinner (amber) | running now | a test under it is running |
| not run | grey · | never run, or the file changed since | no failures, but some not run |

A parent's state is computed from its children each time a result arrives (failed wins
over running, running over not run, not run over passed), so the red goes straight up
the tree to the root. Results are kept in memory, keyed by `path + '\0' + name`. When a
file's text changes, its results are cleared (grey) because they no longer describe the
code; a test that was renamed simply appears as a new, grey test.

The icons are inline SVG. Red is the theme's `--crt-danger`; `crt.css` has no green, and
its accent changes with the phosphor colour (it *is* green under the green phosphor), so
the tick gets a fixed green of its own (`--ut-pass`) that is not the accent. The shapes
differ (tick, cross, dot) and each icon has text (`aria-label="passed"`), so the state is
not shown by colour alone.


4. Finding test files (polling)
-------------------------------
Test files are looked for in the **VFS**, not on disk directly: whichever storage is in use
(browser storage or a local folder), the VFS is where the IDE's files are, and the folder
watcher (`startWatching`, `app.js`) already brings outside changes on a local folder into
it. So the test tree gets outside edits for free.

* A scan walks the VFS from the root (`vfs.getChildren`), collects `*.tst` files, and for
  each makes a signature: its length plus a quick hash (FNV-1a) of its bytes. The VFS keeps
  no modification times, so the hash is what tells a change.
* The scan runs every **2 s** while the Unit Tests tab is shown and the page is visible,
  once when the tab is shown, and after the IDE itself saves a file (Save, the File Editor,
  a program's `OPEN ... FOR OUTPUT`). While the tab is hidden it runs every 10 s, only to
  keep the tab's failure count right; it could also be off.
* A file whose signature changed is re-parsed with `parseOutline()` and its results are
  cleared; a new file is added; a missing file is removed with its results.
* The tree is re-rendered only when something changed, and keeps the selection, the
  open/closed state and the scroll position.

Cost: the files are already in memory, so a scan is a walk and a hash of the `.tst` bytes
only; at a few hundred KB of tests it is well under a millisecond.


5. Running tests
----------------
Tests run in the same QBJS+ runtime as programs, through `QBRunner.run`, so they behave
exactly as programs do (same compiler, VFS, `$INCLUDE` lookup from the file's folder).
Hence:

* **Run is disabled while a program runs, and the program's Run is disabled while tests
  run**: there is one runtime. Debug is not offered for tests in the first version.
* **One compile per test file.** The IDE builds a harness from the file's text: the
  file's module-level code, then a call to each test to run, then `END`, then the file's
  `SUB`s and `FUNCTION`s. The calls go just before the first `SUB`/`FUNCTION` line (from
  `parseOutline`), where QBasic's main module ends:

  ```basic
  ' ...the file's module-level code...
  _ECHO CHR$(1) + "UT:BEGIN AddsTwoNumbers"
  __ut_r = AddsTwoNumbers%
  _ECHO CHR$(1) + "UT:END AddsTwoNumbers" + STR$(__ut_r)
  _ECHO CHR$(1) + "UT:BEGIN EmptyStringHasNoLength"
  ...
  END
  FUNCTION AddsTwoNumbers% ...
  ```

  The line numbers after the insertion shift by the number of inserted lines; the IDE maps
  compiler and run-time line numbers back before showing them (subtract the count for lines
  after the insertion point).
* **Markers through `_ECHO`.** The `onMessage` callback of `QBRunner.run` sees the
  `CHR$(1) + "UT:"` messages, starts and ends tests with them, and does not show them.
  Other `_ECHO`/`_LOG...` messages go to the current test's output.
* **A run-time error** ends the program: the current test fails with the error, and the
  IDE runs the file again with the tests not yet run (each re-run is a new program, so the
  setup runs again). An `END` inside a test does the same, failing that test with "the
  program ended".
* **Time limit:** a timer per test (reset at each BEGIN); when it runs out, the IDE calls
  `QBRunner.stop()`, fails the test ("timed out after 10 s") and continues as for an error.
  The limit is a setting on the tab (1–120 s). Stop on the toolbar stops the run; tests not
  reached stay grey.
* **Order:** folders and files in name order, tests in file order. Running a folder runs
  each file under it in turn.
* The program's screen is the Output tab's canvas, so tests that draw do so there; the IDE
  does not switch to the Output tab. `INPUT` and `INKEY$` waits would hang: the time limit
  catches them.
* `$INCLUDE`d files are not watched for the purpose of clearing results (only `.tst`
  files are). Clearing the results of every file that includes a changed file is a later
  addition.


6. Capturing PRINT output
-------------------------
`PRINT` draws on the screen canvas; the text is not kept anywhere. Two ways to get it:

**(a) Engine hook, recommended.** Add `QB.setPrintHandler(fn)` to QBJS+ (in the
`qbjs-plus` repository, released, then pulled into `engine/`; never edited here). In
`sub_Print`, after each piece has been turned into text (numbers with their spaces,
`SPC`/`TAB` expanded) the handler gets it, and gets `"\n"` for each new line, both for the
screen only (`PRINT #` goes through `sub_PrintToFile` and is not reported). `WRITE`
goes through `sub_Print` too and is covered. The IDE sets the handler only while tests run.
About 10 lines, the same pattern as `setMessageHandler`.

**(b) No engine change, as a stopgap.** The compiled code calls `QB.sub_Print(args)`
through the `QB` object, so the IDE could wrap it while tests run and format `args` itself.
This needs the IDE to copy the engine's formatting rules (number spaces, `QB.COLUMN_ADVANCE`,
`SPC`/`TAB` objects), which then drift from the engine. Not recommended beyond a prototype.

The output pane shows plain text (monospace, the screen's colours are not kept), capped at
64 KB per test with "output cut short" past that.


7. Code layout
--------------
* `unittests.js` (new, in the IDE): the scan, the tree model and status roll-up, the
  harness builder and line mapping, the run queue. Kept free of DOM code where it can be,
  so the harness builder and the roll-up get node tests in `tests/unittests/` like
  `tests/records/`.
* `app.js`: the tab, rendering the tree and the output pane, wiring to `QBRunner.run`,
  `updateRunButtons` aware of a test run, the failure badge.
* `index.html` / `app.css`: the tab button, the panel (a split like the Code tab's
  editor + outline, with the same resizable divider if there is one).
* `README.md`: a Features bullet; `doc/layout.md`: the new file.
* QBJS+: `setPrintHandler` (6a), its own release.


8. Decisions
------------
1. **Helpers:** a `FUNCTION` without parameters is a test; the rest are helpers (as in 1).
2. **Results** are kept in memory only, not across reloads.
3. **Isolation:** one program per test file (as in 5).
4. **Assertions:** nothing new is needed. QBJS+ already has `lib/test/unit-test.bas`
   (from upstream QBJS, used by the engine's own tests in `engine/test/`), served by the
   IDE from `engine/lib/` like every `Import` library, so it is not a file in the user's
   VFS:

   ```basic
   Import UT From "lib/test/unit-test.bas"

   FUNCTION AddsTwoNumbers%
       UT.AssertEquals AddInts(2, 2), 4     ' fails with "5 <> 4"
       AddsTwoNumbers% = -1
   END FUNCTION
   ```

   It has `AssertEquals`, `AssertTrue`, `AssertFalse` and `AssertError`. A failed
   assertion throws, which the runner treats as a run-time error (5): the test fails with
   the message ("5 <> 4") and the line of the assertion, and the file's remaining tests run
   in a new run. So both styles work: return false, or assert and return true. (The line
   needs QBJS+ 1.2.1, whose runner follows the `_stackDepth: 1` the library sets on its
   errors; before it the line came from inside the library.) `Import` is QBJS+ syntax,
   so a test file that uses it doesn't compile in QB64; that matters little for `.tst`
   files. The README gets a short example.
