"""Fetch a pinned, integrity-checked offline engine and create a classic-script loader.

Upstream: Artifex MuPDF 1.28.6, AGPL-3.0-or-later.
The wrapper only changes module loading; PDF processing stays upstream code.
"""
from pathlib import Path
import base64, hashlib, io, json, re, tarfile, urllib.request

ROOT = Path(__file__).parent
VERSION = '1.28.6'
INTEGRITY = 'LsNqk3a9TNJGjJKWVOUK1YMlWJNxFh8bIf+SSxGI+A+WXDlkwc4R2PW/n1qINb4YpqZfOazjPdRqw95WpmCrfw=='
PACKAGE = ROOT / 'Dependencies' / 'mupdf'

def prepare():
    archive = ROOT / 'qa' / ('mupdf-' + VERSION + '.tgz')
    archive.parent.mkdir(parents=True, exist_ok=True)
    def valid(data):
        return base64.b64encode(hashlib.sha512(data).digest()).decode() == INTEGRITY
    if not archive.exists() or not valid(archive.read_bytes()):
        data = urllib.request.urlopen('https://registry.npmjs.org/mupdf/-/mupdf-' + VERSION + '.tgz', timeout=120).read()
        if not valid(data):
            raise RuntimeError('MuPDF package integrity mismatch')
        archive.write_bytes(data)
    with tarfile.open(archive, 'r:gz') as tar:
        for entry in tar:
            if not entry.isfile():
                continue
            parts = Path(entry.name).parts
            if parts[0] != 'package' or '..' in parts or entry.size > 40_000_000:
                raise RuntimeError('Unexpected package path')
            target = PACKAGE.joinpath(*parts[1:])
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(tar.extractfile(entry).read())
    dist = PACKAGE / 'dist'
    glue = (dist / 'mupdf-wasm.js').read_text(encoding='utf-8')
    assert glue.count('export default _;') == 1
    glue = glue.replace('import.meta.url', 'moduleURL').replace('export default _;', 'return _;')
    api = (dist / 'mupdf.js').read_text(encoding='utf-8')
    api = api.replace('import libmupdf_wasm from "./mupdf-wasm.js";', '')
    api = re.sub(r'if \(typeof process[^\n]+\n\s*node_fs = await import\("node:fs"\);', '', api)
    api = api.replace('await libmupdf_wasm(globalThis["$libmupdf_wasm_Module"])', 'await libmupdf_wasm({wasmBinary:bytes})')
    assert api.count('export default {') == 1
    api = api.replace('export default {', 'return {emptyStore,')
    api = re.sub(r'\bexport (?=(class|const|function) )', '', api)
    assert not re.search(r'^\s*(import |export )', api, re.M)
    script = ('// MuPDF 1.28.6, Artifex Software, AGPL-3.0-or-later. See licenses/AGPL-3.0.txt.\n'
              'globalThis.NotePDFEngineFactory=async function(bytes,moduleURL){\n'
              'const libmupdf_wasm=(()=>{\n' + glue + '\n})();\n' + api + '\n};\n')
    (ROOT / 'Web' / 'pdf-engine.js').write_text(script, encoding='utf-8', newline='\n')
    (ROOT / 'Web' / 'pdf-engine.wasm').write_bytes((dist / 'mupdf-wasm.wasm').read_bytes())
    licenses = ROOT / 'Web' / 'licenses'
    licenses.mkdir(exist_ok=True)
    (licenses / 'AGPL-3.0.txt').write_bytes((PACKAGE / 'LICENSE').read_bytes())
    (licenses / 'GPL-2.0.txt').write_bytes((ROOT / 'LICENSE').read_bytes())
    (licenses / 'ZIPFoundation-MIT.txt').write_bytes((ROOT / 'Resources' / 'ZIPFoundation-LICENSE').read_bytes())
    (ROOT / 'LICENSE-AGPL-3.0').write_bytes((PACKAGE / 'LICENSE').read_bytes())
    print('Prepared offline MuPDF', VERSION)

if __name__ == '__main__':
    prepare()

