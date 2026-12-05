Layout
------
| Path | What it is |
|---|---|
| `index.html`, `app.js`, `app.css` | The IDE |
| `records.js` | `TYPE` parsing and record layout for the Record Editor |
| `unittests.js` | The Unit Tests tab's logic: finding tests, the program that runs them, results up the tree |
| `crt.css` | CRT Vibe theme |
| `tests/records/` | Unit tests for `records.js` (`node tests/records/records-test.js`) |
| `tests/unittests/` | Unit tests for `unittests.js` (`node tests/unittests/unittests-test.js`) |
| `doc/unit-tests.md` | Design of the Unit Tests tab |
| `engine/` | [QBJS+](https://github.com/MidiHax/qbjs-plus) v1.2.1: the compiler (`qb2js.js`), runtime (`qb.js`, `gx/`), file system (`vfs.js`), compile-and-run loop (`runner.js`), `Import` libraries (`lib/`), fonts, CodeMirror, JSZip and pako. It is a copy of a QBJS+ release; **don't edit it here** (see below). |

The IDE uses QBJS+'s public API: `QBRunner.run`, the `QB.dbg*` debugger calls, `QB.setTitleHandler`, `setSourceDecoder`, `setCommand`, `resize`, the `vfs` API, and `GX.vfs()` and `GX.fullScreen()`. QBJS+ finds its own fonts and `lib/` files relative to `engine/qb.js`, so it needs no setup.

`engine/` also holds things the IDE doesn't use: upstream's QBJS IDE, its samples, the embeddable player (`embed/`), the compiler's source (`tools/qb2js.bas`) and QBJS+'s tests. They are served but nothing links to them.

Updating the engine
-------------------
`engine/` is a `git subtree` of [MidiHax/qbjs-plus](https://github.com/MidiHax/qbjs-plus). Engine changes are made in that repository, released with a tag, and then pulled in here:

```
git subtree pull --prefix=engine https://github.com/MidiHax/qbjs-plus vX.Y.Z --squash
```

Update the version in the table above. To try an unreleased engine, pull from a local clone instead (`git subtree pull --prefix=engine ../qbjs-plus main --squash`), and pull the tag once it's released.

Never commit changes to files in `engine/` here: the next `subtree pull` would conflict with them, or quietly undo them.
