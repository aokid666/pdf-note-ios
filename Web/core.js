/* SPDX-License-Identifier: GPL-2.0-or-later */
// Coordinates and file keys follow Android 0.4. Layout is a projection, never a destructive split.
export const clone = value => JSON.parse(JSON.stringify(value));
export const id = () => globalThis.crypto.randomUUID();
export const page = (w,h) => ({w,h,left:0,right:0,top:0,bottom:0,paper:1,paperColor:0xffd2dfe4,spacing:18,paperWidth:.45,gaps:[],folds:[],inks:[],texts:[],anchors:[],excerpts:[]});
export function height(p) {return p.top+p.h+p.bottom+p.gaps.reduce((n,g)=>n+g.height,0);}
export function gapStart(p,g) {let y=p.top+g.at;for(const other of p.gaps){if(other.id===g.id)break;y+=other.height;}return y;}
export function rawY(p,y) {return p.top+y+p.gaps.filter(g=>g.at<=y).reduce((n,g)=>n+g.height,0);}
export function parts(p,unfolded=false) {
 const base=[];let c=0,r=0;const add=(kind,raw,h,key='')=>{if(h>0){base.push({kind,raw,canonical:c,y:c,height:h,id:key});c+=h;}};
 add('paper',0,p.top);for(const g of p.gaps){add('pdf',r,g.at-r);add('gap',0,g.height,g.id);r=g.at;}add('pdf',r,p.h-r);add('paper',0,p.bottom);
 if(unfolded)return base;
 const hidden=[...p.folds.filter(f=>f.closed),...p.gaps.filter(g=>g.collapsed).map(g=>({id:g.id,start:gapStart(p,g),end:gapStart(p,g)+g.height}))].sort((a,b)=>a.start-b.start);
 let y=0;const out=[],drawn=new Set();for(const b of base){let at=b.canonical,end=at+b.height;for(const f of hidden){if(f.end<=at||f.start>=end)continue;const cut=Math.max(at,f.start);if(cut>at){out.push({...b,canonical:at,raw:b.raw+at-b.canonical,y,height:cut-at});y+=cut-at;}if(!drawn.has(f.id)){out.push({kind:'fold',canonical:f.start,raw:0,y,height:4,id:f.id});y+=4;drawn.add(f.id);}at=Math.max(at,Math.min(end,f.end));if(at>=end)break;}if(at<end){out.push({...b,canonical:at,raw:b.raw+at-b.canonical,y,height:end-at});y+=end-at;}}
 return out;
}
export const visibleHeight=p=>parts(p).reduce((n,s)=>n+s.height,0);
export const partAt=(p,y)=>parts(p).find(s=>y>=s.y&&y<=s.y+s.height);
export function canonical(p,y){const s=partAt(p,y);return s?s.canonical+(s.kind==='fold'?0:y-s.y):Math.max(0,Math.min(y,height(p)));}
export function visible(p,y){const s=parts(p).find(s=>y>=s.canonical&&y<=s.canonical+(s.kind==='fold'?0:s.height));return s?s.y+y-s.canonical:-1;}
// Text positions come from PDFKit, in the original PDF's top-left coordinate system.
export function visibleText(p,characters){return characters.map(c=>({...c,x:c.x+p.left,y:rawY(p,c.y)})).filter(c=>{const y=visible(p,c.y),bottom=visible(p,c.y+c.h-.01);return y>=0&&bottom>=0&&Math.abs(bottom-y-c.h)<1;});}
export function textInRect(p,characters,r){const tap=r.w<4&&r.h<4;return visibleText(p,characters).filter(c=>{const y=visible(p,c.y);return tap?r.x>=c.x&&r.x<=c.x+c.w&&r.y>=y&&r.y<=y+c.h:c.x<r.x+r.w&&c.x+c.w>r.x&&y<r.y+r.h&&y+c.h>r.y;});}
export function textMatches(p,characters,query){const chars=visibleText(p,characters),text=chars.map(c=>c.text).join(''),out=[];let at=0;while(query&&(at=text.toLocaleLowerCase().indexOf(query.toLocaleLowerCase(),at))>=0){let offset=0;const boxes=chars.filter(c=>{const hit=offset<at+query.length&&offset+c.text.length>at;offset+=c.text.length;return hit;});if(boxes.length)out.push({text:text.slice(Math.max(0,at-12),at+query.length+24),boxes});at+=query.length;}return out;}
function mapObjects(p,fn){for(const ink of p.inks)for(const pt of ink.points)pt[1]=fn(pt[1]);for(const t of p.texts)t.y=fn(t.y);for(const e of p.excerpts)e.y=fn(e.y);for(const a of p.anchors){const bottom=fn(a.y+a.h);a.y=fn(a.y);a.h=Math.max(1,bottom-a.y);}for(const f of p.folds){const a=fn(f.start),b=fn(f.end);f.start=Math.min(a,b);f.end=Math.max(a,b);}}
export function insertGap(p,raw,h){const g={id:id(),at:Math.max(0,Math.min(p.h,raw)),height:Math.max(12,Math.min(5000,h)),collapsed:false,border:true,exportBorder:true,color:0xff8297a0,borderWidth:.7};const at=rawY(p,g.at);mapObjects(p,y=>y>=at?y+g.height:y);p.gaps.push(g);p.gaps.sort((a,b)=>a.at-b.at);return g;}
export function placeGap(p,g,raw,h){const start=gapStart(p,g),end=start+g.height,old=g.height;p.gaps=p.gaps.filter(x=>x.id!==g.id);g.at=Math.max(0,Math.min(p.h,raw));g.height=Math.max(12,Math.min(5000,h));const at=rawY(p,g.at);mapObjects(p,y=>{if(y>=start&&y<end)return at+y-start;const base=y>=end?y-old:y;return base>=at?base+g.height:base;});p.gaps.push(g);p.gaps.sort((a,b)=>a.at-b.at);}
export function deleteGap(p,g){const start=gapStart(p,g),end=start+g.height;p.inks=p.inks.filter(i=>!i.points.some(pt=>pt[1]>=start&&pt[1]<end));p.texts=p.texts.filter(t=>t.y<start||t.y>=end);p.excerpts=p.excerpts.filter(e=>e.y>=end||e.y+e.h<=start);p.anchors=p.anchors.filter(a=>a.y>=end||a.y+a.h<=start);p.folds=p.folds.filter(f=>f.start>=end||f.end<=start);p.gaps=p.gaps.filter(x=>x.id!==g.id);mapObjects(p,y=>y>=end?y-g.height:y);}
export function margins(p,l,r,t,b){const dx=l-p.left,dy=t-p.top;mapObjects(p,y=>y+dy);for(const i of p.inks)for(const pt of i.points)pt[0]+=dx;for(const a of [...p.texts,...p.anchors,...p.excerpts])a.x+=dx;Object.assign(p,{left:l,right:r,top:t,bottom:b});}
export function fold(p,a,b){const start=Math.min(a,b),end=Math.max(a,b);if(end-start<8)throw Error('请选择更高的折叠区域');if(p.folds.some(f=>start<f.end&&end>f.start))throw Error('不能与已有折叠区域重叠');const f={id:id(),start,end,closed:true};p.folds.push(f);return f;}
export function flow(doc){const width=doc.landscape?841.8898:595.2756,h=doc.landscape?595.2756:841.8898,slices=[];let sheet=0,used=0;doc.pages.forEach((p,index)=>{const factor=Math.min(width/(p.left+p.w+p.right),h/p.h);let at=0,total=visibleHeight(p);while(at<total-.0001){if(h-used<.0001){sheet++;used=0;}const take=Math.min(total-at,(h-used)/factor);slices.push({page:index,sheet,from:at,to:at+take,y:used,factor});at+=take;used+=take*factor;}});return {width,height:h,count:sheet+1,slices};}
export function validate(doc){if(doc.format!=='pdf-note-tablet'||![1,2].includes(doc.version)||!Array.isArray(doc.pages)||!doc.pages.length||doc.pages.length>5000)throw Error('不支持的笔记格式');const uuid=/^[a-f0-9-]{36}$/i;if(!uuid.test(doc.id))throw Error('无效文档标识');for(const p of doc.pages){for(const k of ['w','h'])if(!Number.isFinite(p[k])||p[k]<=0||p[k]>20000)throw Error('无效页面尺寸');for(const k of ['left','right','top','bottom'])p[k]=Number.isFinite(Number(p[k]))&&Number(p[k])>=0?Number(p[k]):0;for(const k of ['gaps','folds','inks','texts','anchors','excerpts']){if(p[k]!=null&&!Array.isArray(p[k]))throw Error('无效页面对象列表');p[k]=clone(p[k]||[]);}const classify=o=>Array.isArray(o.points)?'inks':Number.isFinite(o.at)&&Number.isFinite(o.height)?'gaps':Number.isFinite(o.start)&&Number.isFinite(o.end)?'folds':typeof o.text==='string'?'texts':typeof o.group==='string'?(typeof o.id==='string'?'excerpts':'anchors'):typeof o.source==='string'&&typeof o.id==='string'?'group':null;for(const k of ['gaps','folds','inks','texts','anchors','excerpts']){const keep=[];for(const o of p[k]){const kind=classify(o);if(kind==='group')continue;if(kind&&kind!==k){if(!p[kind].some(other=>(o.id&&other.id===o.id)||(!o.id&&other.group===o.group)))p[kind].push(clone(o));}else keep.push(o);}p[k]=keep;}for(const ink of p.inks){if(!Array.isArray(ink.points))throw Error('笔迹数据损坏');ink.points=ink.points.filter(pt=>Array.isArray(pt)&&Number.isFinite(pt[0])&&Number.isFinite(pt[1]));}p.inks=p.inks.filter(ink=>ink.points.length);}return doc;}
export class History {
 constructor(docs){this.docs=docs;this.undo=[];this.redo=[];}
 edit(owner,target,index,fn){const before=clone(target.pages[index]);try{fn(target.pages[index]);this.undo.push({owner:owner.id,target:target.id,index,before,after:clone(target.pages[index])});if(this.undo.length>60)this.undo.shift();this.redo=[];}catch(e){target.pages[index]=before;throw e;}}
 step(owner,forward=false){const source=forward?this.redo:this.undo,dest=forward?this.undo:this.redo;const n=source.findLastIndex(e=>e.owner===owner.id);if(n<0)return false;const [e]=source.splice(n,1);this.docs.find(d=>d.id===e.target).pages[e.index]=clone(forward?e.after:e.before);dest.push(e);return true;}
}
export class Links {
 constructor(docs,groups){this.docs=docs;this.groups=groups;}
 source(group){const g=this.groups.find(g=>g.id===group),doc=this.docs.find(d=>d.id===g?.source),p=doc?.pages[g.page],anchor=p?.anchors.find(a=>a.group===group);return anchor?{doc,page:g.page,p,anchor}:null;}
 endpoints(group){return this.docs.flatMap(doc=>doc.pages.flatMap((p,page)=>p.excerpts.filter(e=>e.group===group).map(excerpt=>({doc,page,excerpt}))));}
 target(e){if(!e.live)return null;const source=this.source(e.group);return source?{...source,excerpt:e,x:x=>source.anchor.x+(x-e.x)*source.anchor.w/e.w,y:y=>source.anchor.y+(y-e.y)*source.anchor.h/e.h}:null;}
}

