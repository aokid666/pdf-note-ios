import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import * as M from '../Web/core.js';
import {VectorPDFExport,encodePDFBytes} from '../Web/pdf-export.js';
import '../Web/pdf-engine.js';
const u=await globalThis.NotePDFEngineFactory(fs.readFileSync(new URL('../Web/pdf-engine.wasm',import.meta.url)),import.meta.url);
const qa=new URL('../qa/pdf-export/',import.meta.url);fs.mkdirSync(qa,{recursive:true});
const compact=s=>s.replace(/\s+/g,'');
function sourceFixture(second=true,label='TOP_KEEP'){
 const b=new u.Buffer(),w=new u.DocumentWriter(b,'pdf','compress'),font=new u.Font('Helvetica'),chinese=new u.Font('zh-Hans');
 const pix=new u.Pixmap(u.ColorSpace.DeviceRGB,[0,0,30,30],false);const pixels=pix.getPixels();for(let i=0;i<pixels.length;i+=3){pixels[i]=240;pixels[i+1]=0;pixels[i+2]=240;}const image=new u.Image(pix);
 const write=(device,text,x,y,f=font)=>{const t=new u.Text();t.showString(f,[16,0,0,-16,x,y],text);device.fillText(t,[1,0,0,1,0,0],u.ColorSpace.DeviceRGB,[0,0,0],1);t.destroy();};
 for(let n=0;n<(second?2:1);n++){
  const d=w.beginPage([0,0,595,842]);write(d,n?'SECOND_SOURCE':label,40,65);write(d,'氨基酸知识点',40,120,chinese);write(d,n?'SECOND_MIDDLE':'SECRET_FOLD',40,355);write(d,n?'SECOND_END':'FOOTER_KEEP',40,755);
  const p=new u.Path();p.rect(40,170,170,220);d.fillPath(p,false,[1,0,0,1,0,0],u.ColorSpace.DeviceRGB,[1,0,0],1);p.destroy();
  d.fillImage(image,[50,0,0,40,250,360],1);w.endPage();d.destroy();
 }
 w.close();const original=new u.PDFDocument(b);original.setMetaData('info:Subject','SECRET_DOCUMENT_METADATA');original.subsetFonts();const saved=original.saveToBuffer('garbage=deduplicate,compress'),bytes=saved.asUint8Array().slice();saved.destroy();original.destroy();w.destroy();b.destroy();image.destroy();pix.destroy();font.destroy();chinese.destroy();return bytes;
}
const fixture=sourceFixture(),targetFixture=sourceFixture(false,'TARGET_NOTE');fs.writeFileSync(new URL('source-fixture.pdf',qa),fixture);
const note=(title='source',pages=2)=>({format:'pdf-note-tablet',version:2,id:M.id(),title,page:0,flow:0,landscape:false,pages:Array.from({length:pages},()=>M.page(595,842))});
function stateFor(doc){return {docs:[doc],groups:[]};}
function bridge(files,assets={}){return async(action,args)=>{if(action==='readPDFBytes'){const b=files[args.id];assert.ok(b,'unexpected PDF');return{data:encodePDFBytes(b.subarray(args.offset,args.offset+args.length)),size:b.length};}if(action==='asset'){assert.ok(assets[args.id]);return assets[args.id];}throw Error('unexpected native action '+action);};}
async function run(name,state,id,options={}){
 const files=Object.fromEntries(state.docs.map(d=>[d.id,d.title==='target'?targetFixture:fixture]));const exporter=new VectorPDFExport(u,state,bridge(files,options.assets||{}),{borders:options.borders});const result=await exporter.export(id,options);assert.equal(result.stats.rasterizedPages,0);const path=new URL(name+'.pdf',qa);fs.writeFileSync(path,result.bytes);const pdf=new u.PDFDocument(result.bytes),texts=[];
 try{for(let n=0;n<pdf.countPages();n++){const p=pdf.loadPage(n),t=p.toStructuredText('preserve-whitespace');texts.push(t.asText());t.destroy();if(n<3){const image=p.toPixmap([.65,0,0,.65,0,0],u.ColorSpace.DeviceRGB,false);fs.writeFileSync(new URL(name+'-'+n+'.png',qa),image.asPNG());image.destroy();}p.destroy();}return{result,pdf,texts,all:compact(texts.join('\n'))};}catch(e){pdf.destroy();throw e;}
}
test('gap export keeps original fonts, vectors, Chinese and each source phrase exactly once',async()=>{
 const d=note();M.insertGap(d.pages[0],250,240);d.pages[0].texts.push({id:M.id(),x:40,y:320,size:16,color:0xff174256,text:'ASCII NOTE\n留白里的中文笔记'});d.pages[0].inks.push({id:M.id(),width:3,color:0xff008040,points:[[40,350,.5],[180,370,1]]});
 const r=await run('gap-vector',stateFor(d),d.id);try{assert.equal(r.pdf.countPages(),2);assert.ok(r.all.includes('TOP_KEEP'));assert.ok(r.all.includes('氨基酸知识点'));assert.ok(r.all.includes('留白里的中文笔记'));assert.ok(r.all.includes('ASCIINOTE'));assert.ok(r.all.includes('FOOTER_KEEP'));assert.equal(r.all.match(/TOP_KEEP/g).length,1);assert.equal(r.all.match(/SECRET_FOLD/g).length,1);assert.equal(r.all.match(/FOOTER_KEEP/g).length,1);assert.ok(!r.pdf.getMetaData('info:Subject')?.includes('SECRET_DOCUMENT_METADATA'));const p=r.pdf.loadPage(0),b=p.getBounds();assert.equal(b[3],1082);p.destroy();}finally{r.pdf.destroy();}
});
test('closed folds remove hidden text and image pixels while keeping surrounding source content',async()=>{
 const d=note(),p=d.pages[0];M.insertGap(p,250,240);M.fold(p,570,660);const r=await run('fold-vector',stateFor(d),d.id);try{assert.ok(!r.all.includes('SECRET_FOLD'));assert.ok(r.all.includes('TOP_KEEP')&&r.all.includes('FOOTER_KEEP'));assert.ok(r.all.includes('SECOND_MIDDLE'));assert.equal(r.all.match(/TOP_KEEP/g).length,1);const page=r.pdf.loadPage(0),pix=page.toPixmap([1,0,0,1,0,0],u.ColorSpace.DeviceRGB,false);const a=pix.getPixels();let magenta=0;for(let n=0;n<a.length;n+=3)if(a[n]>220&&a[n+1]<30&&a[n+2]>220)magenta++;assert.equal(magenta,0);pix.destroy();page.destroy();}finally{r.pdf.destroy();}
});
test('A4 continuous export in both arrangements and paper orientations preserves words and dimensions',async()=>{
 for(const direction of [1,2])for(const landscape of [false,true]){
  const d=note();d.flow=direction;d.landscape=landscape;M.insertGap(d.pages[0],250,300);M.fold(d.pages[0],630,720);const before=JSON.stringify(d),r=await run('a4-'+direction+'-'+landscape,stateFor(d),d.id);
  try{assert.equal(r.pdf.countPages(),M.flow(d).count);assert.equal(r.all.match(/TOP_KEEP/g).length,1);assert.equal(r.all.match(/FOOTER_KEEP/g).length,1);assert.ok(r.all.includes('SECOND_SOURCE')&&r.all.includes('SECOND_END'));assert.ok(!r.all.includes('SECRET_FOLD'));for(let n=0;n<r.pdf.countPages();n++){const p=r.pdf.loadPage(n),b=p.getBounds();assert.ok(Math.abs(b[2]-(landscape?841.8898:595.2756))<.02);assert.ok(Math.abs(b[3]-(landscape?595.2756:841.8898))<.02);p.destroy();}assert.equal(JSON.stringify(d),before);}finally{r.pdf.destroy();}
 }
});
test('live excerpt export retains selected source text and excludes the rest of the lecture',async()=>{
 const a=note(),b=note('target',1),group=M.id();a.pages[0].anchors.push({group,x:30,y:40,w:300,h:50});const g=M.insertGap(b.pages[0],200,120);b.pages[0].excerpts.push({id:M.id(),group,x:40,y:M.gapStart(b.pages[0],g)+25,w:300,h:50,gap:g.id,image:'',live:true});const r=await run('live-excerpt',{docs:[a,b],groups:[{id:group,source:a.id,page:0}]},b.id);
 try{assert.ok(r.all.includes('TARGET_NOTE')&&r.all.includes('TOP_KEEP'));assert.equal(r.all.match(/TOP_KEEP/g).length,1);assert.equal(r.all.match(/SECRET_FOLD/g).length,1);assert.equal(r.all.match(/FOOTER_KEEP/g).length,1);}finally{r.pdf.destroy();}
});
test('current A4 sheet does not retain off-sheet searchable text',async()=>{
 const d=note();d.flow=1;M.insertGap(d.pages[0],250,600);const r=await run('current-a4',stateFor(d),d.id,{current:0});try{assert.equal(r.pdf.countPages(),1);assert.ok(r.all.includes('TOP_KEEP'));assert.ok(!r.all.includes('FOOTER_KEEP'));assert.ok(!r.all.includes('SECOND_SOURCE'));assert.ok(!r.all.includes('SECRET_FOLD'));}finally{r.pdf.destroy();}
});
test('export toggles and cancellation leave the editable note and source unchanged',async()=>{
 const d=note(),p=d.pages[0];M.insertGap(p,200,100);M.margins(p,30,40,50,60);const original=JSON.stringify(d),r=await run('no-margins-no-gap',stateFor(d),d.id,{margins:false,gaps:false,borders:false});try{const page=r.pdf.loadPage(0),b=page.getBounds();assert.equal(b[2],595);assert.equal(b[3],842);page.destroy();assert.ok(r.all.includes('TOP_KEEP'));assert.equal(JSON.stringify(d),original);}finally{r.pdf.destroy();}
 const exp=new VectorPDFExport(u,stateFor(d),bridge({[d.id]:fixture}),{cancelled:()=>true});await assert.rejects(exp.export(d.id),/取消/);assert.equal(JSON.stringify(d),original);
});

test('a static RGB snapshot is cropped before embedding so folded pixels are absent',async()=>{const d=note('target',1),p=d.pages[0],pix=new u.Pixmap(u.ColorSpace.DeviceRGB,[0,0,50,100],false),data=pix.getPixels();for(let y=0;y<100;y++)for(let x=0;x<50;x++){let n=(y*50+x)*3;data[n]=240;data[n+1]=0;data[n+2]=y<50?0:240;}const image=M.id(),encoded=encodePDFBytes(pix.asPNG());pix.destroy();p.excerpts.push({id:M.id(),image,group:'',x:350,y:300,w:100,h:100,live:false,gap:''});M.fold(p,350,450);const r=await run('snapshot-fold',stateFor(d),d.id,{assets:{[image]:encoded}});try{const page=r.pdf.loadPage(0),pm=page.toPixmap([1,0,0,1,0,0],u.ColorSpace.DeviceRGB,false),a=pm.getPixels();let magenta=0;for(let n=0;n<a.length;n+=3)if(a[n]>220&&a[n+1]<30&&a[n+2]>220)magenta++;assert.equal(magenta,0);pm.destroy();page.destroy();}finally{r.pdf.destroy();}});

