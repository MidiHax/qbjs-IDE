// Unit tests for unittests.js (finding tests, the harness, line mapping, the tree, roll-up). Run: node tests/unittests/unittests-test.js
const U = require('../../unittests.js');
let fails = 0;
const eq = (label, got, want) => { const g = JSON.stringify(got), w = JSON.stringify(want); if (g !== w) { fails++; console.log('FAIL', label, '\n  got ', g, '\n  want', w); } else console.log('ok  ', label); };

eq('isTestFile .tst', U.isTestFile('math.tst'), true);
eq('isTestFile any case', U.isTestFile('MATH.TST'), true);
eq('isTestFile .bas', U.isTestFile('math.bas'), false);
eq('isTestFile .tst.bak', U.isTestFile('math.tst.bak'), false);

const bytes = (s) => Uint8Array.from(s, (c) => c.charCodeAt(0));
eq('signature same text', U.signature(bytes('abc')), U.signature(bytes('abc')));
eq('signature differs', U.signature(bytes('abc')) !== U.signature(bytes('abd')), true);
eq('signature has length', U.signature(bytes('abcd')).split(':')[0], '4');

// items as parseOutline gives them
const items = [
  { kind: 'import', name: 'UT', detail: 'lib/test/unit-test.bas', line: 1 },
  { kind: 'sub', name: 'Setup', detail: '', line: 5 },
  { kind: 'function', name: 'AddsTwo%', detail: '', line: 9 },
  { kind: 'function', name: 'Near%', detail: '(a!, b!)', line: 14 },
  { kind: 'function', name: 'Label$', detail: '', line: 18 },
  { kind: 'function', name: 'Empty', detail: '', line: 22 },
];
eq('findTests', U.findTests(items), { tests: [{ name: 'AddsTwo%', line: 9 }, { name: 'Empty', line: 22 }], firstProc: 5 });
eq('findTests none', U.findTests([{ kind: 'const', name: 'X', detail: '1', line: 1 }]), { tests: [], firstProc: 0 });

const text = ['DIM SHARED x', 'x = 1', 'FUNCTION A%', '  A% = -1', 'END FUNCTION', 'FUNCTION B%', '  B% = 0', 'END FUNCTION'].join('\r\n');
const h = U.buildHarness(text, ['A%', 'B%'], 3);
eq('harness source', h.source.split('\n'), [
  'DIM SHARED x', 'x = 1',
  '_ECHO CHR$(1) + "UT:B:A%"', '_ECHO CHR$(1) + "UT:E:A%:" + STR$(A%)',
  '_ECHO CHR$(1) + "UT:B:B%"', '_ECHO CHR$(1) + "UT:E:B%:" + STR$(B%)',
  'END',
  'FUNCTION A%', '  A% = -1', 'END FUNCTION', 'FUNCTION B%', '  B% = 0', 'END FUNCTION']);
eq('harness insertAt, count', [h.insertAt, h.count], [3, 5]);
eq('mapLine before', U.mapLine(2, h), 2);
eq('mapLine inserted', [U.mapLine(3, h), U.mapLine(7, h)], [0, 0]);
eq('mapLine after', U.mapLine(9, h), 4);
eq('mapLine 0', U.mapLine(0, h), 0);
const h0 = U.buildHarness('PRINT 1', ['T'], 0);
eq('harness without procs goes at the end', h0.source.split('\n')[0], 'PRINT 1');

eq('marker begin', U.parseMarker('\x01UT:B:AddsTwo%'), { kind: 'begin', name: 'AddsTwo%' });
eq('marker end true', U.parseMarker('\x01UT:E:AddsTwo%:-1'), { kind: 'end', name: 'AddsTwo%', value: -1 });
eq('marker end false', U.parseMarker('\x01UT:E:X: 0'), { kind: 'end', name: 'X', value: 0 });
eq('not a marker', U.parseMarker('hello'), null);

const tree = U.buildTree(['/z.tst', '/lib/b.tst', '/lib/a.tst', '/games/snake/s.tst', '/A.tst']);
const shape = (n) => n.kind === 'file' ? n.name : { [n.name]: n.children.map(shape) };
eq('buildTree', shape(tree), { '/': [{ games: [{ snake: ['s.tst'] }] }, { lib: ['a.tst', 'b.tst'] }, 'A.tst', 'z.tst'] });
eq('buildTree folder paths', tree.children[0].children[0].path, '/games/snake');
eq('buildTree empty', shape(U.buildTree([])), { '/': [] });

eq('rollUp all pass', U.rollUp(['pass', 'pass']), 'pass');
eq('rollUp a failure', U.rollUp(['pass', 'notrun', 'running', 'fail']), 'fail');
eq('rollUp running', U.rollUp(['pass', 'running', 'notrun']), 'running');
eq('rollUp not run', U.rollUp(['pass', 'notrun']), 'notrun');
eq('rollUp nothing', U.rollUp([]), 'notrun');

console.log(fails ? `${fails} FAILED` : 'all passed');
process.exit(fails ? 1 : 0);
