// Unit tests for records.js (TYPE parsing, record layout, field conversion). Run: node tests/records/records-test.js
const R = require('../../records.js');
let fails = 0;
const eq = (label, got, want) => { const g = JSON.stringify(got), w = JSON.stringify(want); if (g !== w) { fails++; console.log('FAIL', label, '\n  got ', g, '\n  want', w); } else console.log('ok  ', label); };

const src = `
CONST NAMELEN = 12
TYPE Point            ' a comment
    x AS INTEGER
    y AS INTEGER
END TYPE
Type Monster
    nm As String * NAMELEN: hp AS LONG
    pos AS Point
    AS SINGLE speed, weight
    flags AS _UNSIGNED _BYTE
    big as integer64
    REM a comment line
    area AS Box
END TYPE
TYPE Box: topLeft AS POINT: bottomRight AS point: END TYPE
TYPE Bad
    s AS STRING
END TYPE
TYPE Loop1
    me AS Loop1
END TYPE
$IF JAVASCRIPT
TYPE NotThis
$END IF
`;
const types = R.parseTypes(src);
eq('types found', [...types.keys()], ['POINT', 'MONSTER', 'BAD', 'LOOP1']);
const box = R.parseTypes('TYPE Box\n topLeft AS POINT\n bottomRight AS point\nEND TYPE', types);
const lay = R.layoutType('monster', types);
eq('monster layout error', lay.error, '');
eq('monster size', lay.size, 12 + 4 + 4 + 4 + 4 + 1 + 8 + 8);
eq('monster items', lay.items.map((i) => `${'  '.repeat(i.depth)}${i.path}:${i.type}@${i.offset}+${i.size}`), [
  'nm:STRING * 12@0+12', 'hp:LONG@12+4', 'pos:Point@16+4', '  pos.x:INTEGER@16+2', '  pos.y:INTEGER@18+2',
  'speed:SINGLE@20+4', 'weight:SINGLE@24+4', 'flags:_UNSIGNED _BYTE@28+1', 'big:_INTEGER64@29+8',
  'area:Box@37+8', '  area.topLeft:Point@37+4', '    area.topLeft.x:INTEGER@37+2', '    area.topLeft.y:INTEGER@39+2',
  '  area.bottomRight:Point@41+4', '    area.bottomRight.x:INTEGER@41+2', '    area.bottomRight.y:INTEGER@43+2']);
eq('variable STRING rejected', R.layoutType('Bad', types).error, 's: a variable-length STRING has no fixed size in a record; use STRING * n');
eq('self-nesting rejected', R.layoutType('Loop1', types).error, 'TYPE Loop1 contains itself');
eq('unknown type', R.layoutType('Nope', types).error, 'TYPE Nope is not defined');
eq('missing nested type', R.layoutType('X', R.parseTypes('TYPE X\n p AS Pt\nEND TYPE')).error, 'TYPE Pt is not defined');

// values round-trip through bytes
const buf = new DataView(new ArrayBuffer(lay.size));
const vals = { nm: 'Orc', hp: '-70000', 'pos.x': '-5', 'pos.y': '32767', speed: '1.1', weight: '-2.5E+10', flags: '255', big: '-9223372036854775808', 'area.bottomRight.y': '7' };
for (const it of lay.items) if (it.kind === 'field' && vals[it.path] !== undefined) { eq('check ' + it.path, R.checkField(it, vals[it.path]), ''); R.writeField(buf, it.offset, it, vals[it.path]); }
const back = {};
for (const it of lay.items) if (it.kind === 'field') back[it.path] = R.readField(buf, it.offset, it);
eq('read back', back, { nm: 'Orc', hp: '-70000', 'pos.x': '-5', 'pos.y': '32767', speed: '1.1', weight: '-25000000000', flags: '255', big: '-9223372036854775808',
  'area.topLeft.x': '0', 'area.topLeft.y': '0', 'area.bottomRight.x': '0', 'area.bottomRight.y': '7' });
eq('string padded with spaces', Array.from(new Uint8Array(buf.buffer, 0, 12)), [79, 114, 99, 32, 32, 32, 32, 32, 32, 32, 32, 32]);
const f = (base, extra = {}) => ({ base, size: 2, ...extra });
eq('integer range', R.checkField(f('INTEGER'), '32768'), 'Out of range (-32768 to 32767).');
eq('integer whole', R.checkField(f('INTEGER'), '1.5'), 'Enter a whole number.');
eq('string too long', R.checkField({ base: 'STRING', size: 3 }, 'abcd'), 'At most 3 characters.');
eq('double D exponent', R.checkField(f('DOUBLE'), '1.5D3'), '');
eq('bad number', R.checkField(f('SINGLE'), 'abc'), 'Enter a number.');
// fixed-size arrays in TYPEs: the record of engine/test/plus/typearrays/t2.bas
const at = R.parseTypes(`
CONST HI = 3
TYPE PointT
    x AS INTEGER
    y AS INTEGER
END TYPE
TYPE Rec
    id AS INTEGER
    v(1 TO HI) AS INTEGER
    g(1, 1) AS _UNSIGNED _BYTE
    AS STRING * 2 s(1)
    p(1) AS PointT
END TYPE
TYPE Neg
    a(-1 TO 0) AS LONG
END TYPE
TYPE NoSize
    a() AS INTEGER
END TYPE
TYPE Empty
    a(5 TO 1) AS INTEGER
END TYPE
TYPE Huge
    a(99999) AS _BYTE
END TYPE
`);
const al = R.layoutType('Rec', at);
eq('array record error', al.error, '');
eq('array record size', al.size, 24);
eq('array record items', al.items.map((i) => `${'  '.repeat(i.depth)}${i.kind === 'group' ? '[' + i.name + ']' : i.name} ${i.path}:${i.type}@${i.offset}+${i.size}`), [
  'id id:INTEGER@0+2',
  '[v(1 TO 3)] v:INTEGER@2+6', '  (1) v(1):INTEGER@2+2', '  (2) v(2):INTEGER@4+2', '  (3) v(3):INTEGER@6+2',
  '[g(0 TO 1, 0 TO 1)] g:_UNSIGNED _BYTE@8+4', '  (0, 0) g(0, 0):_UNSIGNED _BYTE@8+1', '  (1, 0) g(1, 0):_UNSIGNED _BYTE@9+1',
  '  (0, 1) g(0, 1):_UNSIGNED _BYTE@10+1', '  (1, 1) g(1, 1):_UNSIGNED _BYTE@11+1',
  '[s(0 TO 1)] s:STRING * 2@12+4', '  (0) s(0):STRING * 2@12+2', '  (1) s(1):STRING * 2@14+2',
  '[p(0 TO 1)] p:PointT@16+8', '  [(0)] p(0):PointT@16+4', '    x p(0).x:INTEGER@16+2', '    y p(0).y:INTEGER@18+2',
  '  [(1)] p(1):PointT@20+4', '    x p(1).x:INTEGER@20+2', '    y p(1).y:INTEGER@22+2',
]);
eq('negative bounds', R.layoutType('Neg', at).size, 8);
eq('array without a size', R.layoutType('NoSize', at).error, 'NoSize: cannot read the array size "()" in "a() AS INTEGER"');
eq('array with no elements', R.layoutType('Empty', at).error, 'Empty: the array size "(5 TO 1)" has no elements in "a(5 TO 1) AS INTEGER"');
eq('array too big to show', R.layoutType('Huge', at).error, 'a: the array has more than 10000 elements');
console.log(fails ? fails + ' FAILED' : 'all passed');
