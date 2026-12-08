# QBJS+

QBJS+ runs QBasic and QB64 programs in the browser. It is a fork of [QBJS](https://github.com/boxgaming/qbjs) by boxgaming, with fixes and additions that let more classic QBasic programs run unchanged. It is not the official QBJS.

**Version 1.4.1**, based on QBJS 0.11.6 with upstream `main` merged up to `d0b4ede`.

* **Write and run programs:** the [QBJS+ IDE](https://github.com/MidiHax/qbjs-IDE) is an editor with a debugger and a virtual file system.
* **Put a program on any web page:** the embedded player shows only the program's screen. See the [embedding guide](doc/embedding.md) and the [demo](https://midihax.github.io/qbjs-plus/embed/demo.html).
* **Website:** https://midihax.github.io/qbjs-plus/

## What QBJS+ adds

The full list, with details, is in [CHANGES-FROM-QBJS.md](CHANGES-FROM-QBJS.md). In short:

* **Language:** `GOTO`, `GOSUB`, `RETURN`, `ON ... GOTO/GOSUB` and line numbers; `ON ERROR` with `RESUME`, `ERR` and QBasic error numbers; QBasic variable names (`k`, `k$` and `k%` are different variables); `DATA`/`READ` as in QBasic; one-line `IF` as in QBasic; `VIEW PRINT`; `SPC` and `TAB`; `STRING * n`; copying `TYPE` records; fixed-size arrays in `TYPE`s; `FUNCTION ... AS type`.
* **Files:** `RANDOM` files with `GET`/`PUT` of records, `INPUT #` and `WRITE #` as in QBasic, `RUN "program"`, `COMMAND$`, and file names that ignore case, as in DOS.
* **For pages and IDEs:** the embedded player (`embed/`), a compile-and-run loop (`runner.js`), debugger hooks, and engine files that load from any folder.

Known gaps are listed in [doc/limitations.md](doc/limitations.md).

## Using the engine

Serve this repository from any web server; there is no build step. A page that keeps it in `engine/` loads it like this:

```html
<div id="gx-container"></div>
<script src="engine/util/pako.2.1.0.min.js"></script>
<script src="engine/util/jszip.min.js"></script>
<script src="engine/vfs.js"></script>
<script src="engine/gx/gx.js"></script>
<script src="engine/qb.js"></script>
<script src="engine/qb2js.js"></script>
<script src="engine/runner.js"></script>
<script>
  QBRunner.run({ source: 'PRINT "Hello"', path: '' });
</script>
```

`QBRunner.run` and its callbacks are described at the top of `runner.js`. The other functions a page or an IDE can call (`QB.setTitleHandler`, `QB.setPrintHandler`, `QB.setSourceDecoder`, `QB.setCommand`, `QB.setAssetBase`, the `QB.dbg*` debugger functions and the `GX.vfs()` file system) are listed in [CHANGES-FROM-QBJS.md](CHANGES-FROM-QBJS.md).

To show a program on a page without writing any of this, use the [embedded player](doc/embedding.md).

## Repository

The engine files are where upstream QBJS keeps them, so upstream's changes can be merged:

| Path | What it is |
|---|---|
| `qb.js`, `gx/`, `vfs.js` | Runtime, GX game engine, virtual file system |
| `tools/qb2js.bas` → `qb2js.js` | Compiler, written in QBJS BASIC. It compiles itself: `node qbc.js tools/qb2js.bas` |
| `runner.js` | Compile-and-run loop (QBJS+) |
| `embed/` | Embedded player (QBJS+) |
| `lib/` | Libraries for `Import` |
| `test/` | Upstream's tests (`test/all-tests.bas`); `test/plus/` holds QBJS+'s |
| `site/` | The website's front page |
| `index.html`, `qbjs-ide.js`, `samples/`, `export/` | Upstream's QBJS IDE, unchanged and **not supported** in QBJS+. The website keeps it at `qbjs-ide.html`. Use the QBJS+ IDE instead. |

Merging a newer QBJS is described at the end of [CHANGES-FROM-QBJS.md](CHANGES-FROM-QBJS.md).

## License

MIT, as QBJS: see [LICENSE](LICENSE) (QBJS © 2022-2026 boxgaming). The QBJS+ changes are © 2026 the QBJS+ contributors, under the same license. Third-party components are listed in [3rd-party-licenses.html](3rd-party-licenses.html).
