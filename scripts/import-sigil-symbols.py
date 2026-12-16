"""Usage: python3 scripts/import-sigil-symbols.py path/to/sigil-js-2.2.0.tgz"""

import hashlib
import json
from pathlib import Path
import re
import sys
import tarfile
import xml.etree.ElementTree as ET


def geometry(node):
    if node.tag == 'circle':
        return ['circle', node.get('cx'), node.get('cy'), node.get('r')]
    if node.tag == 'rect':
        return ['rect', node.get('width'), node.get('height')]
    if node.tag == 'line':
        path = ['M', node.get('x1', '0'), node.get('y1', '0'), 'L', node.get('x2'), node.get('y2')]
        if matrix := node.get('transform'):
            path.extend(['matrix', *matrix.removeprefix('matrix(').removesuffix(')').split()])
        return path
    assert node.tag == 'path'
    path = []
    for op, args in re.findall(r'([A-Z])([^A-Z]*)', node.attrib['d']):
        values = args.split()
        assert len(values) == {'M': 2, 'L': 2, 'H': 1, 'V': 1, 'C': 6, 'Z': 0}[op]
        path.extend([op, *values])
    return path


def layer(node):
    path = [float(token) if token[0] in '-0123456789' else token for token in geometry(node)]
    result = {'path': [int(n) if isinstance(n, float) and n.is_integer() else n for n in path]}
    for key in ('fill', 'stroke'):
        if node.get(key, 'none') != 'none':
            result[key] = {'@FG': 'foreground', '@BG': 'background'}[node.attrib[key]]
    if 'stroke' in result:
        assert node.get('stroke-width') == '@SW'
    if node.get('stroke-linecap') == 'square':
        result['square'] = True
    if node.get('fill-rule') == 'evenodd':
        result['evenOdd'] = True
    return result


archive = Path(sys.argv[1])
if hashlib.sha1(archive.read_bytes()).hexdigest() != '6503fb0ee798a253f83aab5ee62e829b635b5239':
    sys.exit('Expected the published @urbit/sigil-js 2.2.0 archive')
with tarfile.open(archive) as package:
    source_map = json.load(package.extractfile('package/dist/core.cjs.development.js.map'))
    license_text = package.extractfile('package/LICENSE.txt').read().decode()
index = source_map['sourcesContent'][source_map['sources'].index('../src/symbols/default.ts')]
symbols = {}
for name, svg in re.findall(r'([a-z]{3}):"([^"]+)"', index):
    group = ET.fromstring(svg)
    assert group.attrib == {'transform': '@TR'}
    symbols[name] = [layer(node) for node in group]
assert len(symbols) == 512
out = Path(__file__).resolve().parents[1] / 'App/Aero/Sigils'
out.mkdir(exist_ok=True)
rows = [f'"{name}":' + json.dumps(layers, separators=(',', ':')) for name, layers in symbols.items()]
(out / 'SigilSymbols.json').write_text('{\n' + ',\n'.join(rows) + '\n}\n')
(out / 'NOTICE.txt').write_text('Symbol geometry adapted from @urbit/sigil-js 2.2.0, src/symbols/default.ts\n\n' + license_text)
