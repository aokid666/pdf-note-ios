"""Bundle only local modules; no npm download and no file:// ES-module CORS exceptions."""
from pathlib import Path
import re
r=Path(__file__).parent/'Web'
core=(r/'core.js').read_text(encoding='utf-8')
names=re.findall(r'export\s+(?:const|function|class)\s+(\w+)',core)
out=['(()=>{\n"use strict";\nconst M=(()=>{\n'+core.replace('export ','')+'\nreturn {'+','.join(names)+'};})();\n']
for name in ('renderer.js','pdf-export.js','pane.js','app.js'):
    source=(r/name).read_text(encoding='utf-8')
    source=re.sub(r'import\s+[^;]+;','',source)
    out.append(source.replace('export ','')+'\n')
out.append('})();\n')
(r/'editor.js').write_text(''.join(out),encoding='utf-8')
html=(r/'index.html').read_text(encoding='utf-8').replace('type="module" src="app.js"','src="editor.js"')
(r/'index.html').write_text(html,encoding='utf-8')
print('Bundled',len(names),'core exports')

