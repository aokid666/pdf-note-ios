/* SPDX-License-Identifier: AGPL-3.0-or-later */
import * as M from './core.js';

const I=[1,0,0,1,0,0], EPS=0.0001;
const rect=(x,y,w,h)=>[x,y,x+w,y+h];
const intersect=(a,b)=>[Math.max(a[0],b[0]),Math.max(a[1],b[1]),Math.min(a[2],b[2]),Math.min(a[3],b[3])];
const nonempty=r=>r[2]-r[0]>EPS&&r[3]-r[1]>EPS;
const touches=(a,b)=>a[0]<b[2]-EPS&&a[2]>b[0]+EPS&&a[1]<b[3]-EPS&&a[3]>b[1]+EPS;
const inside=(a,b)=>a[0]>=b[0]-EPS&&a[1]>=b[1]-EPS&&a[2]<=b[2]+EPS&&a[3]<=b[3]+EPS;
const rgba=value=>({color:[(value>>>16&255)/255,(value>>>8&255)/255,(value&255)/255],alpha:(value>>>24)/255});
const tick=()=>new Promise(resolve=>setTimeout(resolve,0));
export function decodePDFBytes(base64){const s=atob(base64.split(',').at(-1)),a=new Uint8Array(s.length);for(let n=0;n<s.length;n++)a[n]=s.charCodeAt(n);return a;}
export function encodePDFBytes(bytes){let s='';for(let n=0;n<bytes.length;n+=32768)s+=String.fromCharCode(...bytes.subarray(n,n+32768));return btoa(s);}

// A PDF clip alone leaves off-screen text searchable. Re-emit only glyphs that
// intersect the actual output clip; keep partial glyphs at physical page breaks.
// Real folds are redacted in an isolated source page before reaching this device.
function textClippingDevice(u,destination,initialClip,observe=()=>{}){
 const stack=[initialClip];let tile=0;
 const current=()=>stack.at(-1);
 const callbacks={close(){},drop(){}};
 const release=args=>{for(const arg of args)if(arg&&typeof arg.destroy==='function')arg.destroy();};
 const forward=name=>(...args)=>{try{return destination[name](...args);}finally{release(args);}};
 for(const name of ['fillShade','fillImage','fillImageMask','beginMask','endMask','beginGroup','endGroup','beginLayer','endLayer'])callbacks[name]=forward(name);
 for(const name of ['fillPath','strokePath'])callbacks[name]=(...args)=>{try{const b=args[0].getBounds(name==='strokePath'?args[1]:null,args[name==='strokePath'?2:2]);if(tile||touches(b,current()))destination[name](...args);}finally{release(args);}};
 const textOperation=(name,hasStroke)=>(...args)=>{
  const original=args[0],stroke=hasStroke?args[1]:null,matrix=args[hasStroke?2:1];let selected;
  try{
   const bounds=original.getBounds(stroke,matrix);
   if(tile||inside(bounds,current())){observe(original);destination[name](...args);return;}
   if(!touches(bounds,current()))return;
   selected=new u.Text();let count=0;
   original.walk({showGlyph(font,trm,glyph,unicode,wmode){
    const one=new u.Text();try{one.showGlyph(font,trm,glyph,unicode,wmode);const b=one.getBounds(stroke,matrix);if(touches(b,current())){selected.showGlyph(font,trm,glyph,unicode,wmode);count++;}}finally{one.destroy();}
   }});
   if(count){observe(selected);destination[name](selected,...args.slice(1));}
  }finally{selected?.destroy();release(args);}
 };
 for(const name of ['fillText','ignoreText'])callbacks[name]=textOperation(name,false);
 callbacks.strokeText=textOperation('strokeText',true);
 for(const name of ['clipPath','clipStrokePath','clipText','clipStrokeText','clipImageMask'])callbacks[name]=(...args)=>{
  try{if(name==='clipText'||name==='clipStrokeText')observe(args[0]);let b;if(name==='clipImageMask')b=u.Rect.transform([0,0,1,1],args[1]);else b=args[0].getBounds(name==='clipStrokePath'||name==='clipStrokeText'?args[1]:null,args.at(-1));stack.push(intersect(current(),b));destination[name](...args);}finally{release(args);}
 };
 callbacks.popClip=()=>{if(stack.length>1)stack.pop();destination.popClip();};
 callbacks.beginTile=(...args)=>{tile++;return destination.beginTile(...args);};
 callbacks.endTile=()=>{tile--;destination.endTile();};
 return new u.Device(callbacks);
}

function clippedSegment(a,b,r){
 let lo=0,hi=1;const dx=b[0]-a[0],dy=b[1]-a[1];
 for(const [p,q] of [[-dx,a[0]-r[0]],[dx,r[2]-a[0]],[-dy,a[1]-r[1]],[dy,r[3]-a[1]]]){if(Math.abs(p)<1e-12){if(q<0)return null;}else{const t=q/p;if(p<0)lo=Math.max(lo,t);else hi=Math.min(hi,t);if(lo>hi)return null;}}
 return [[a[0]+lo*dx,a[1]+lo*dy],[a[0]+hi*dx,a[1]+hi*dy]];
}

export class VectorPDFExport {
 constructor(engine,state,native,options={}){
  this.u=engine;this.docs=state.docs;this.groups=state.groups;this.links=new M.Links(this.docs,this.groups);this.native=native;this.options=options;this.sources=new Map();this.assets=new Map();this.fonts=new Map();this.glyphMaps=new Map();this.formsDoc=new engine.PDFDocument();this.placements=[];this.layerStates=[];this.markerPrefix='NoteLabSource.'+M.id()+'.';this.stats={pages:0,sourceStrips:0,glyphFiltered:true,rasterizedPages:0};
 }
 check(){if(this.options.cancelled?.())throw Error('已取消导出');}
 observe(text){
  let pending=null;const flush=()=>{if(!pending||!pending.value)return;const name=pending.name;let record=this.glyphMaps.get(name);if(!record)this.glyphMaps.set(name,record={glyphs:new Map(),conflicts:new Set()});const old=record.glyphs.get(pending.glyph);if(old&&old!==pending.value)record.conflicts.add(pending.glyph);record.glyphs.set(pending.glyph,pending.value);};
  text.walk({showGlyph(font,trm,glyph,unicode){if(glyph>=0){flush();pending={name:font.getName(),glyph,value:''};}if(pending&&unicode>=0&&unicode<=0x10ffff)pending.value+=String.fromCodePoint(unicode);}});flush();
 }
 repairUnicode(doc){
  // Some subset fonts have no usable internal Unicode cmap. MuPDF's PDF device
  // can draw them correctly yet omit ToUnicode. Rebuild it from the Unicode
  // values of the actual emitted glyphs, not from the embedded font's cmap.
  const seen=new Set(),hex=n=>n.toString(16).padStart(4,'0').toUpperCase(),utf16=s=>Array.from({length:s.length},(_,n)=>hex(s.charCodeAt(n))).join('');
  const visit=resources=>{
   const fonts=resources.get('Font');try{if(fonts.isDictionary())fonts.forEach(font=>{try{
    const key=font.pointer;if(seen.has(key))return;seen.add(key);const current=font.get('ToUnicode');const has=current.isStream();current.destroy();
    const nameObj=font.get('BaseFont'),name=nameObj.asName();nameObj.destroy();let record=this.glyphMaps.get(name)||this.glyphMaps.get(name.replace(/^[A-Z]{6}\+/,''));
    if(!record){const short=name.replace(/^(?:[A-Z]{6}\+)+/,'');const matches=[...this.glyphMaps].filter(([key])=>key.replace(/^(?:[A-Z]{6}\+)+/,'')===short);if(matches.length===1)record=matches[0][1];}
    if((!record||!record.glyphs.size)&&has)return;if(!record||!record.glyphs.size)throw Error('无法保留字体的文字映射：'+name);
    if(record.conflicts.size&&has)return;if(record.conflicts.size)throw Error('字体存在有歧义的文字映射：'+name);
    const entries=[...record.glyphs].filter(([gid])=>gid>=0&&gid<=65535),lines=['/CIDInit /ProcSet findresource begin','12 dict begin','begincmap','/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def','/CMapName /NoteLab-Visible-UCS def','/CMapType 2 def','1 begincodespacerange','<0000> <FFFF>','endcodespacerange'];
    for(let n=0;n<entries.length;n+=100){const chunk=entries.slice(n,n+100);lines.push(chunk.length+' beginbfchar');for(const [gid,text]of chunk)lines.push('<'+hex(gid)+'> <'+utf16(text)+'>');lines.push('endbfchar');}
    lines.push('endcmap','CMapName currentdict /CMap defineresource pop','end','end');const stream=doc.addStream(lines.join('\n')+'\n',{});font.put('ToUnicode',stream);stream.destroy();
   }finally{font.destroy();}});}finally{fonts.destroy();}
   const forms=resources.get('XObject');try{if(forms.isDictionary())forms.forEach(form=>{try{const original=form.get('NoteLabOriginal');const skip=original.asBoolean();original.destroy();if(skip)return;const nested=form.get('Resources');try{if(nested.isDictionary())visit(nested);}finally{nested.destroy();}}finally{form.destroy();}});}finally{forms.destroy();}
  };
  for(let n=0;n<doc.countPages();n++){const page=doc.findPage(n),resources=page.getInheritable('Resources');try{visit(resources);}finally{resources.destroy();page.destroy();}}
 }
 async bytes(id){let offset=0,chunks=[],total=0;while(true){this.check();const r=await this.native('readPDFBytes',{id,offset,length:524288});const b=decodePDFBytes(r.data);if(!b.length&&offset<r.size)throw Error('PDF 读取不完整');chunks.push(b);total+=b.length;offset+=b.length;if(offset>=r.size)break;}const all=new Uint8Array(total);let at=0;for(const b of chunks){all.set(b,at);at+=b.length;}return all;}
 async source(id){if(!this.sources.has(id)){const doc=new this.u.PDFDocument(await this.bytes(id));doc.disableJS();doc.bake(true,true);this.sources.set(id,doc);}return this.sources.get(id);}
 async asset(id){if(typeof id!=='string'||!id)throw Error('摘录缺少来源图像，无法完整导出');if(!this.assets.has(id))this.assets.set(id,new this.u.Image(decodePDFBytes(await this.native('asset',{id}))));return this.assets.get(id);}
 path(r){const p=new this.u.Path();p.rect(...r);return p;}
 fill(device,r,matrix,color=0xffffffff){if(!nonempty(r))return;const p=this.path(r),c=rgba(color);try{device.fillPath(p,false,matrix,this.u.ColorSpace.DeviceRGB,c.color,c.alpha);}finally{p.destroy();}}
 stroke(device,points,matrix,width,color,dashes){const p=new this.u.Path(),style=new this.u.StrokeState({lineCap:'Round',lineJoin:'Round',lineWidth:width,miterLimit:10,...(dashes?{dashes,dashPhase:0}:{})}),c=rgba(color);try{points.forEach((pt,n)=>n?p.lineTo(...pt):p.moveTo(...pt));device.strokePath(p,style,matrix,this.u.ColorSpace.DeviceRGB,c.color,c.alpha);}finally{p.destroy();style.destroy();}}
 clip(device,r,matrix,fn){const p=this.path(r);device.clipPath(p,false,matrix);p.destroy();try{return fn();}finally{device.popClip();}}
 async clipped(device,r,matrix,fn){const p=this.path(r);device.clipPath(p,false,matrix);p.destroy();try{return await fn();}finally{device.popClip();}}
 paper(device,p,area,matrix,originY=0){
  this.fill(device,area,matrix);if(!p.paper)return;
  const s=Math.max(4,p.spacing||18),width=Math.max(.05,p.paperWidth||.45),color=p.paperColor>>>0;
  for(let y=originY+Math.max(1,Math.ceil((area[1]-originY)/s))*s;y<area[3];y+=s)this.stroke(device,[[area[0],y],[area[2],y]],matrix,width,color);
  if(p.paper===1)for(let x=Math.max(1,Math.ceil(area[0]/s))*s;x<area[2];x+=s)this.stroke(device,[[x,area[1]],[x,area[3]]],matrix,width,color);
 }
 hiddenRaw(p){const result=[];for(const f of p.folds.filter(f=>f.closed))for(const s of M.parts(p,true)){if(s.kind!=='pdf')continue;const a=Math.max(f.start,s.canonical),b=Math.min(f.end,s.canonical+s.height);if(b>a)result.push([s.raw+a-s.canonical,s.raw+b-s.canonical]);}return result;}
 redact(page,boxes,text=true,graphics=true){if(!boxes.length)return;const annots=[];try{for(const box of boxes){if(!nonempty(box))continue;const a=page.createAnnotation('Redact');a.setRect(box);annots.push(a);}if(annots.length)page.applyRedactions(false,this.u.PDFPage.REDACT_IMAGE_PIXELS,graphics?this.u.PDFPage.REDACT_LINE_ART_REMOVE_IF_COVERED:this.u.PDFPage.REDACT_LINE_ART_NONE,text?this.u.PDFPage.REDACT_TEXT_REMOVE:this.u.PDFPage.REDACT_TEXT_NONE);}finally{annots.forEach(a=>a.destroy());}}
 async pdfStrip(device,doc,index,p,part,visibleArea,matrix,unfolded){
  this.check();const u=this.u,original=await this.source(doc.id),scratch=new u.PDFDocument(),copy=scratch.newGraftMap();let page,transfer,resources,contents,stream,object;
  try{
   copy.graftPage(-1,original,index);
   const originalOC=original.getTrailer().get('Root','OCProperties');if(originalOC.isDictionary()){const root=scratch.getTrailer().get('Root'),oc=copy.graftObject(originalOC);root.put('OCProperties',oc);oc.destroy();root.destroy();}originalOC.destroy();
   page=scratch.loadPage(0);const b=page.getBounds(),sx=(b[2]-b[0])/p.w,sy=(b[3]-b[1])/p.h;
   if(!unfolded)this.redact(page,this.hiddenRaw(p).map(([a,z])=>[b[0],b[1]+a*sy,b[2],b[1]+z*sy]));
   const rawArea=[b[0]+(visibleArea[0]-p.left)*sx,b[1]+(part.raw+visibleArea[1]-part.y)*sy,b[0]+(visibleArea[2]-p.left)*sx,b[1]+(part.raw+visibleArea[3]-part.y)*sy];
   // Redact only wholly outside characters. Keeping an intersecting glyph lets
   // the two physical page fragments meet without losing the cut character.
   const outside=[],text=page.toStructuredText('preserve-whitespace');
   try{text.walk({onChar(c,origin,font,size,quad){const xs=[quad[0],quad[2],quad[4],quad[6]],ys=[quad[1],quad[3],quad[5],quad[7]],r=[Math.min(...xs),Math.min(...ys),Math.max(...xs),Math.max(...ys)];if(nonempty(r)&&!touches(r,rawArea)){const x=(r[0]+r[2])/2,y=(r[1]+r[3])/2;outside.push([x-.005,y-.005,x+.005,y+.005]);}}});}finally{text.destroy();}
   this.redact(page,outside,true,false);
   this.redact(page,[[b[0],b[1],b[2],rawArea[1]],[b[0],rawArea[3],b[2],b[3]],[b[0],rawArea[1],rawArea[0],rawArea[3]],[rawArea[2],rawArea[1],b[2],rawArea[3]]],false,false);
   object=page.getObject();transfer=this.formsDoc.newGraftMap();const sourceResources=object.getInheritable('Resources');resources=transfer.graftObject(sourceResources);sourceResources.destroy();
   contents=object.get('Contents');stream=new u.Buffer();
   const append=entry=>{const bytes=entry.readStream();try{stream.writeBuffer(bytes);stream.write('\n');}finally{bytes.destroy();}};
   if(contents.isArray())contents.forEach(entry=>{try{append(entry);}finally{entry.destroy();}});else if(contents.isStream())append(contents);
   const transform=page.getTransform(),local=[1/sx,0,0,1/sy,p.left-b[0]/sx,part.y-part.raw-b[1]/sy],bbox=u.Rect.transform(rawArea,u.Matrix.invert(transform));
   const form=this.formsDoc.addStream(stream,{Type:'XObject',Subtype:'Form',FormType:1,BBox:bbox,Matrix:u.Matrix.concat(transform,local),Resources:resources,NoteLabOriginal:true});
   const group=object.get('Group');if(group.isDictionary()){const g=transfer.graftObject(group);form.put('Group',g);g.destroy();}group.destroy();
   const oc=scratch.getTrailer().get('Root','OCProperties','OCGs');if(oc.isArray())oc.forEach((layer,n)=>{try{const g=transfer.graftObject(layer);g.put('NoteLabLayer',this.layerStates.length);this.layerStates.push({object:g,visible:scratch.isLayerVisible(n)});}finally{layer.destroy();}});oc.destroy();
   const label=this.markerPrefix+this.placements.length;if(!this.fonts.has('Helvetica'))this.fonts.set('Helvetica',new u.Font('Helvetica'));const markerFont=this.fonts.get('Helvetica'),hex=Array.from(label,c=>markerFont.encodeCharacter(c).toString(16).padStart(4,'0')).join('').toUpperCase();this.placements.push({label,hex,object:form,matrix});
   await this.clipped(device,visibleArea,matrix,async()=>{const out=u.Rect.transform(visibleArea,matrix),tiny=[out[0]+.0002,out[1]+.0002,out[0]+.0012,out[1]+.0012];this.fill(device,tiny,I);const marker=new u.Text();try{marker.showString(markerFont,[.001,0,0,-.001,out[0]+.0002,out[1]+.0002],label);device.fillText(marker,I,u.ColorSpace.DeviceRGB,[0,0,0],1);}finally{marker.destroy();}this.fill(device,tiny,I);});
   this.stats.sourceStrips++;
  }finally{object?.destroy();stream?.destroy();contents?.destroy();resources?.destroy();transfer?.destroy();page?.destroy();copy.destroy();scratch.destroy();}
 }
 installSources(doc){
  const map=doc.newGraftMap(),records=new Map(this.placements.map((p,n)=>[p.hex,{...p,index:n,hits:0}])),number=n=>Math.abs(n)<1e-9?'0':n.toFixed(9).replace(/\.?0+$/,'');
  const setDictionary=(object,key)=>{let value=object.get(key);if(!value.isDictionary()){value.destroy();value=doc.newDictionary();object.put(key,value);}return value;};
  const visit=(resources,contents)=>{
   const rewrite=entry=>{
    if(!entry.isStream())return;const buffer=entry.readStream();let content;try{content=buffer.asString();}finally{buffer.destroy();}
    content=content.replace(/BT[\s\S]*?ET/g,block=>{
     const hex=[...block.matchAll(/<([0-9A-Fa-f]+)>/g)].map(m=>m[1]).join('').toUpperCase(),record=records.get(hex);if(!record)return block;
     const xobjects=setDictionary(resources,'XObject'),states=setDictionary(resources,'ExtGState'),form=map.graftObject(record.object),state=doc.addObject({Type:'ExtGState',ca:1,CA:1,BM:'Normal',SMask:'None'}),id='NLSource'+record.index,gstate='NLReset'+record.index;
     xobjects.put(id,form);states.put(gstate,state);form.destroy();state.destroy();states.destroy();xobjects.destroy();record.hits++;
     return 'q /'+gstate+' gs 0 g 0 G 1 w 0 J 0 j 10 M [] 0 d '+record.matrix.map(number).join(' ')+' cm /'+id+' Do Q';
    });entry.writeStream(content);
   };
   if(contents.isArray())contents.forEach(e=>{try{rewrite(e);}finally{e.destroy();}});else rewrite(contents);
   const xobjects=resources.get('XObject');try{if(xobjects.isDictionary())xobjects.forEach(form=>{try{const original=form.get('NoteLabOriginal'),skip=original.asBoolean();original.destroy();if(skip)return;const sub=form.get('Resources');try{if(sub.isDictionary())visit(sub,form);}finally{sub.destroy();}}finally{form.destroy();}});}finally{xobjects.destroy();}
  };
  try{
   for(let n=0;n<doc.countPages();n++){const page=doc.findPage(n),resources=page.getInheritable('Resources'),contents=page.get('Contents');try{visit(resources,contents);}finally{contents.destroy();resources.destroy();page.destroy();}}
   for(const r of records.values())if(r.hits!==1)throw Error('源 PDF 内容的导出定位标记不完整');
   const root=doc.getTrailer().get('Root');try{if(!this.layerStates.length)root.delete('OCProperties');else{const all=doc.newArray(),on=doc.newArray(),off=doc.newArray();for(const layer of this.layerStates){const g=map.graftObject(layer.object);all.push(g);(layer.visible?on:off).push(g);g.destroy();}root.put('OCProperties',{OCGs:all,D:{BaseState:'ON',ON:on,OFF:off,Order:all}});all.destroy();on.destroy();off.destroy();}}finally{root.destroy();}
  }finally{map.destroy();}
 }
 ink(device,ink,area,matrix){
  const pts=ink.points;if(!pts.length)return;
  if(pts.length===1){const a=pts[0],r=ink.width/2;if(touches(rect(a[0]-r,a[1]-r,2*r,2*r),area))this.stroke(device,[[a[0],a[1]],[a[0]+.001,a[1]]],matrix,ink.width,ink.color);return;}
  for(let n=1;n<pts.length;n++){const a=pts[n-1],b=pts[n],segment=clippedSegment(a,b,area);if(segment)this.stroke(device,segment,matrix,ink.width*(ink.marker?1:Math.max(.25,(a[2]+b[2])/2)),ink.color);}
 }
 font(char){const name=char.codePointAt(0)<256?'Helvetica':'zh-Hans';if(!this.fonts.has(name))this.fonts.set(name,new this.u.Font(name));const f=this.fonts.get(name);if(!f.encodeCharacter(char.codePointAt(0))&&char.trim())throw Error('当前导出字体不支持字符：'+char);return f;}
 text(device,t,p,area,matrix,unfolded){
  const u=this.u,color=rgba(t.color),hidden=unfolded?[]:[...p.folds.filter(f=>f.closed),...p.gaps.filter(g=>g.collapsed).map(g=>({start:M.gapStart(p,g),end:M.gapStart(p,g)+g.height}))];
  const proxy=textClippingDevice(u,device,u.Rect.transform(area,matrix),text=>this.observe(text));
  try{t.text.split('\n').forEach((line,n)=>{let x=t.x;const y=t.y+n*t.size*1.35;for(const char of line){const f=this.font(char),one=new u.Text();try{const next=one.showString(f,[t.size,0,0,-t.size,x,y],char),bounds=one.getBounds(null,I);if(!hidden.some(h=>bounds[1]<h.end&&bounds[3]>h.start))proxy.fillText(one,matrix,u.ColorSpace.DeviceRGB,color.color,color.alpha);x=next[4];}finally{one.destroy();}}});}finally{proxy.close();proxy.destroy();}
 }
 async image(device,e,area,matrix){
  const image=await this.asset(e.image||e.group),full=rect(e.x,e.y,e.w,e.h),visible=intersect(full,area);if(!nonempty(visible))return;
  const pix=image.toPixmap();let rgb,crop,cropped;
  try{rgb=pix.convertToColorSpace(this.u.ColorSpace.DeviceRGB,true);const w=rgb.getWidth(),h=rgb.getHeight(),x0=Math.max(0,Math.floor((visible[0]-e.x)/e.w*w)),y0=Math.max(0,Math.floor((visible[1]-e.y)/e.h*h)),x1=Math.min(w,Math.ceil((visible[2]-e.x)/e.w*w)),y1=Math.min(h,Math.ceil((visible[3]-e.y)/e.h*h));if(x1<=x0||y1<=y0)return;crop=new this.u.Pixmap(this.u.ColorSpace.DeviceRGB,[0,0,x1-x0,y1-y0],true);const src=rgb.getPixels(),dst=crop.getPixels(),stride=rgb.getStride(),components=rgb.getNumberOfComponents();for(let y=y0;y<y1;y++)for(let x=x0;x<x1;x++){const a=y*stride+x*components,b=((y-y0)*(x1-x0)+x-x0)*4;dst[b]=src[a];dst[b+1]=src[a+1];dst[b+2]=src[a+2];dst[b+3]=components===4?src[a+3]:255;}cropped=new this.u.Image(crop);const m=[e.w*(x1-x0)/w,0,0,e.h*(y1-y0)/h,e.x+e.w*x0/w,e.y+e.h*y0/h];device.fillImage(cropped,this.u.Matrix.concat(m,matrix),1);
  }finally{cropped?.destroy();crop?.destroy();rgb?.destroy();pix.destroy();}
 }
 async page(device,doc,index,matrix,visibleClip,unfolded=false,depth=0){
  const p=doc.pages[index],width=p.w+p.left+p.right;
  for(const part of M.parts(p,unfolded)){
   this.check();const area=intersect(rect(0,part.y,width,part.height),visibleClip);if(!nonempty(area))continue;
   if(part.kind==='fold'){this.stroke(device,[[area[0],part.y+2],[area[2],part.y+2]],matrix,.7,0xff8f9da3,[4,4]);continue;}
   const canonicalArea=[area[0],part.canonical+area[1]-part.y,area[2],part.canonical+area[3]-part.y],cm=this.u.Matrix.concat([1,0,0,1,0,part.y-part.canonical],matrix);
   await this.clipped(device,area,matrix,async()=>{
    this.paper(device,p,canonicalArea,cm,part.canonical);
    if(part.kind==='pdf'){
     const pdfArea=intersect(area,[p.left,part.y,p.left+p.w,part.y+part.height]);
     if(nonempty(pdfArea)){this.fill(device,pdfArea,matrix);await this.pdfStrip(device,doc,index,p,part,pdfArea,matrix,unfolded);}
    }
    if(!depth)for(const e of p.excerpts){
     const ea=intersect(canonicalArea,rect(e.x,e.y,e.w,e.h));if(!nonempty(ea))continue;
     const target=this.links.target(e);
     if(e.live&&!target)throw Error('实时摘录的来源不可用，已停止导出以免遗漏内容');
     if(target){const a=target.anchor,scaleX=e.w/a.w,scaleY=e.h/a.h,em=this.u.Matrix.concat([scaleX,0,0,scaleY,e.x-a.x*scaleX,e.y-a.y*scaleY],cm),sourceClip=[a.x+(ea[0]-e.x)/scaleX,a.y+(ea[1]-e.y)/scaleY,a.x+(ea[2]-e.x)/scaleX,a.y+(ea[3]-e.y)/scaleY];await this.clipped(device,ea,cm,()=>this.page(device,target.doc,target.page,em,sourceClip,true,depth+1));}
     else await this.image(device,e,ea,cm);
    }
    for(const ink of p.inks)this.ink(device,ink,canonicalArea,cm);
    for(const t of p.texts)this.text(device,t,p,canonicalArea,cm,unfolded);
    if(part.kind==='gap'){const g=p.gaps.find(g=>g.id===part.id);if(g?.border&&g.exportBorder&&this.options.borders!==false)this.stroke(device,[[.5,part.canonical+.5],[width-.5,part.canonical+.5],[width-.5,part.canonical+part.height-.5],[.5,part.canonical+part.height-.5],[.5,part.canonical+.5]],cm,g.borderWidth,g.color);}
   });
  }
 }
 async export(id,options={}){
  const original=this.docs.find(d=>d.id===id);if(!original)throw Error('找不到导出笔记');const doc=M.clone(original);
  for(const p of doc.pages){if(options.gaps===false)for(const g of [...p.gaps])M.deleteGap(p,g);if(options.margins===false)M.margins(p,0,0,0,0);}
  const flow=doc.flow?M.flow(doc):null,count=flow?.count||doc.pages.length,first=options.current==null?0:Math.max(0,Math.min(count-1,options.current)),last=options.current==null?count:first+1,u=this.u,buffer=new u.Buffer(),writer=new u.DocumentWriter(buffer,'pdf','compress');let finalDoc,finalBuffer,closed=false;
  try{
   for(let n=first;n<last;n++){
    this.check();const p=doc.pages[n],w=flow?.width||(p.w+p.left+p.right),h=flow?.height||M.visibleHeight(p),device=writer.beginPage([0,0,w,h]);
    try{this.fill(device,[0,0,w,h],I);const slices=flow?flow.slices.filter(s=>s.sheet===n):[{page:n,from:0,to:h,factor:1,y:0}];for(const s of slices){const matrix=[s.factor,0,0,s.factor,0,s.y-s.from*s.factor];await this.page(device,doc,s.page,matrix,[0,s.from,doc.pages[s.page].w+doc.pages[s.page].left+doc.pages[s.page].right,s.to]);await tick();}}finally{writer.endPage();device.destroy();}
    this.stats.pages++;this.options.progress?.(n-first+1,last-first);await tick();
   }
   writer.close();closed=true;finalDoc=new u.PDFDocument(buffer);this.installSources(finalDoc);this.repairUnicode(finalDoc);finalDoc.subsetFonts();finalBuffer=finalDoc.saveToBuffer('garbage=deduplicate,compress');return {bytes:finalBuffer.asUint8Array().slice(),stats:this.stats};
  }finally{if(!closed){try{writer.close();}catch{}}finalBuffer?.destroy();finalDoc?.destroy();writer.destroy();buffer.destroy();for(const d of this.sources.values())d.destroy();for(const a of this.assets.values())a.destroy();for(const f of this.fonts.values())f.destroy();for(const p of this.placements)p.object.destroy();for(const l of this.layerStates)l.object.destroy();this.formsDoc.destroy();u.emptyStore();}
 }
}

