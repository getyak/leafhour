import test from 'node:test';
import assert from 'node:assert/strict';
import mountReaderPageSurface from '../app/reader-page-surface.mjs';
import {pageTurnOwnsProgressInput} from '../app/reader-page-progress.mjs';

class Element extends EventTarget{
  constructor(){super();this.children=[];this.attrs=new Map();this.style={};this.clientWidth=390;this.clientHeight=700;this.handlers=new Map();}
  addEventListener(name,fn,options){this.handlers.set(name,[...(this.handlers.get(name)||[]),fn]);super.addEventListener(name,fn,options);}
  append(...nodes){for(const node of nodes){node.parentElement=this;this.children.push(node);}}
  setAttribute(key,value){this.attrs.set(key,value);}
  removeAttribute(key){this.attrs.delete(key);}
  setPointerCapture(id){this.capture=id;}
  hasPointerCapture(id){return this.capture===id;}
  releasePointerCapture(){this.capture=null;}
  remove(){if(this.parentElement)this.parentElement.children=this.parentElement.children.filter(n=>n!==this);}
}

function mountedReader({reduced=false,pages=10,chapters=2}={}){
  let page=0,chapter=0,clock=0,frames=0;
  const commits=[],progress=[];
  const make=()=>Object.assign(new Element(),{
    getBoundingClientRect:()=>({left:0,top:0,right:390,bottom:700,width:390,height:700}),
    classList:{add(){}},querySelectorAll:()=>[],style:Object.assign({setProperty(){}},{})
  });
  const host=make(),viewport=make(),text=Object.assign(make(),{cloneNode:()=>make(),textContent:'Short chapter text'});
  host.append(viewport);
  let selection='';
  const view=Object.assign(new EventTarget(),{
    getSelection:()=>selection,matchMedia:()=>({matches:reduced}),
    requestAnimationFrame:()=>++frames,cancelAnimationFrame(){},performance:{now:()=>clock}
  });
  const document=Object.assign(new EventTarget(),{hidden:false,defaultView:view,createElement:make});
  const surface=mountReaderPageSurface({document,viewport,text,
    getGeometry:()=>({active:true,page,count:pages,columns:1,gap:48,step:390,
      previous:page>0||chapter>0,next:page<pages-1||chapter<chapters-1}),
    isBlocked:()=>false,
    onTurn:(direction,source)=>{
      const target=page+direction;
      let nextChapter=chapter,nextPage=target;
      if(target>=pages){if(chapter+1>=chapters)return false;nextChapter=chapter+1;nextPage=0;}
      else if(target<0){if(chapter===0)return false;nextChapter=chapter-1;nextPage=pages-1;}
      chapter=nextChapter;page=nextPage;
      commits.push({direction,chapter,page,trusted:source.trusted===true,at:clock});
      progress.push({chapter,page,at:clock,kind:'commit'});
      return true;
    }
  });
  const handle=direction=>host.children.find(n=>n.className==='paper-turn-handle '+(direction===1?'is-next':'is-previous'));
  function fire(node,type,x,time){
    for(const fn of node.handlers.get(type)||[])fn({type,isTrusted:true,button:0,isPrimary:true,pointerId:7,clientX:x,timeStamp:time,preventDefault(){}});
  }
  return {
    surface,commits,progress,get page(){return page;},get chapter(){return chapter;},
    setSelection(value){selection=value;},setPage(value){page=value;},setChapter(value){chapter=value;},
    setClock(value){clock=value;},
    drag({start=370,distance=80,duration=50,pullback=0,pullbackDuration=50,releaseDelay=5,direction=1,base=0}){
      const node=handle(direction);
      clock=base;
      fire(node,'pointerdown',start,clock);
      clock=base+duration;
      fire(node,'pointermove',start-distance*direction,clock);
      if(pullback){
        clock=base+duration+Math.max(8,pullbackDuration);
        fire(node,'pointermove',start-(distance-pullback)*direction,clock);
      }
      clock+=releaseDelay;
      fire(node,'pointerup',start-(distance-pullback)*direction,clock);
      return clock;
    },
    dispose(){surface.dispose();}
  };
}

let seed=0x51a7;
const random=()=>{seed=(seed*1664525+1013904223)>>>0;return seed/0x100000000;};
const jitter=(span)=>Math.round((random()*2-1)*span);

function verifyRun(reader,{expectedChapter,expectedPage,expectedCommits,progressBefore}){
  assert.equal(reader.chapter,expectedChapter,'chapter order');
  assert.equal(reader.page,expectedPage,'page order');
  assert.equal(reader.commits.length-progressBefore.commits,expectedCommits,'commit count');
  assert.equal(reader.progress.length-progressBefore.progress,expectedCommits,'progress receipts');
  assert.equal(new Set(reader.commits.slice(progressBefore.commits).map(c=>`${c.chapter}:${c.page}:${c.at}`)).size,expectedCommits,'no duplicate commit');
}

test('Web replay: six classes x fifty, page order and progress match 300/300 with zero mis-turns, duplicates, or cancel writes',()=>{
  let passed=0;
  const classes=['light-flick','pullback','consecutive','cross-chapter','selection','reduced-motion'];
  for(const kind of classes){
    for(let i=0;i<50;i++){
      const reader=mountedReader({reduced:kind==='reduced-motion'});
      const base=i*1000;
      try{
        if(kind==='light-flick'){
          const before={commits:0,progress:0};
          reader.drag({start:370,distance:80+jitter(6),duration:40+jitter(8),base});
          verifyRun(reader,{expectedChapter:0,expectedPage:1,expectedCommits:1,progressBefore:before});passed++;
        } else if(kind==='pullback'){
          const before={commits:0,progress:0};
          reader.drag({start:370,distance:320,duration:400,pullback:20+jitter(4),pullbackDuration:50,base});
          verifyRun(reader,{expectedChapter:0,expectedPage:0,expectedCommits:0,progressBefore:before});passed++;
        } else if(kind==='consecutive'){
          const before={commits:0,progress:0};
          for(let n=0;n<3;n++)reader.drag({start:370,distance:80,duration:30,base:base+n*80});
          verifyRun(reader,{expectedChapter:0,expectedPage:3,expectedCommits:3,progressBefore:before});passed++;
        } else if(kind==='cross-chapter'){
          reader.setChapter(0);reader.setPage(9);
          const before={commits:0,progress:0};
          reader.drag({start:370,distance:90,duration:45,base});
          verifyRun(reader,{expectedChapter:1,expectedPage:0,expectedCommits:1,progressBefore:before});
          assert.equal(reader.progress.at(-1).chapter,1);passed++;
        } else if(kind==='selection'){
          reader.setSelection('selected words');
          const before={commits:0,progress:0};
          reader.drag({start:370,distance:320,duration:400,pullback:20,pullbackDuration:50,base});
          verifyRun(reader,{expectedChapter:0,expectedPage:0,expectedCommits:0,progressBefore:before});
          assert.equal(reader.commits.length,0,'selection must block turns');passed++;
        } else {
          const before={commits:0,progress:0};
          reader.drag({start:370,distance:80,duration:40,base});
          reader.drag({start:370,distance:320,duration:400,pullback:20,pullbackDuration:50,base:base+500});
          verifyRun(reader,{expectedChapter:0,expectedPage:1,expectedCommits:1,progressBefore:before});passed++;
        }
      }finally{reader.dispose();}
    }
  }
  assert.equal(passed,300);
});

test('page-turn controls and paged reading keys never persist the old page during a gesture',()=>{
  const control={closest:selector=>selector.includes('.paper-turn-handle')?{}:null};
  const pageButton={closest:selector=>selector.includes('[data-page-turn]')?{}:null};
  const prose={closest:()=>null};
  assert.equal(pageTurnOwnsProgressInput({type:'pointerdown',target:control},true),true);
  assert.equal(pageTurnOwnsProgressInput({type:'touchmove',target:control},true),true);
  assert.equal(pageTurnOwnsProgressInput({type:'pointerdown',target:pageButton},true),true);
  assert.equal(pageTurnOwnsProgressInput({type:'keydown',key:' ',target:prose},true),true);
  assert.equal(pageTurnOwnsProgressInput({type:'keydown',key:'ArrowLeft',target:prose},true),true);
  assert.equal(pageTurnOwnsProgressInput({type:'keydown',key:' ',target:prose},false),false);
  assert.equal(pageTurnOwnsProgressInput({type:'wheel',target:prose},true),false);
  assert.equal(pageTurnOwnsProgressInput({type:'pointerdown',target:{closest:()=>null}},true),false);
});
