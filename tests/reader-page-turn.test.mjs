import test from 'node:test';
import assert from 'node:assert/strict';
import * as page from '../app/reader-page-turn.mjs';

function fixture(reducedMotion=false){
  assert.equal(typeof page.createPageTurn,'function');
  let sequence=0,time=0;const pending=new Map(),paints=[];
  const turn=page.createPageTurn({requestFrame:fn=>{pending.set(++sequence,fn);return sequence;},cancelFrame:id=>pending.delete(id),onPaint:value=>paints.push({...value}),reducedMotion:()=>reducedMotion});
  const step=()=>{time+=16;const rows=[...pending.values()];pending.clear();for(const fn of rows)fn(time);};
  const settle=()=>{for(let i=0;i<300&&pending.size;i++)step();assert.equal(pending.size,0,'a leaf must settle rather than animate indefinitely');};
  return {turn,pending,paints,step,settle};
}

test('the 390px 320px drag with a 20px pullback in the last 50ms cancels',()=>{
  assert.equal(page.shouldCommitPageTurn({distance:300,width:390,velocity:-400,ended:true}),false);
  assert.equal(page.shouldCommitPageTurn({distance:300,width:390,velocity:-181,ended:true}),false);
  assert.equal(page.shouldCommitPageTurn({distance:300,width:390,velocity:-180,ended:true}),false);
  assert.equal(page.shouldCommitPageTurn({distance:300,width:390,velocity:-179,ended:true}),true);
});

test('a deliberate long drag, a light flick, and an ended gesture commit once',()=>{
  assert.equal(page.shouldCommitPageTurn({distance:320,width:390,velocity:800,ended:true}),true);
  assert.equal(page.shouldCommitPageTurn({distance:80,width:390,velocity:1600,ended:true}),true);
  assert.equal(page.shouldCommitPageTurn({distance:80,width:390,velocity:100,ended:true}),false);
  assert.equal(page.shouldCommitPageTurn({distance:15,width:390,velocity:900,ended:true}),false);
  assert.equal(page.shouldCommitPageTurn({distance:300,width:390,velocity:400,ended:false}),false);
  assert.equal(page.shouldCommitPageTurn({distance:NaN,width:390,velocity:0,ended:true}),false);
});

test('the distance threshold scales with the page and never drops below 40px',()=>{
  assert.equal(page.pageTurnCommitDistance(100),40);
  assert.ok(Math.abs(page.pageTurnCommitDistance(390)-109.2)<1e-9);
  assert.equal(page.pageTurnCommitDistance(NaN),40);
});

test('a settled visual leaf reaches its target and retires its frame',()=>{
  const f=fixture();f.turn.grab(1);f.turn.drag(.4,0);f.turn.settle(1);f.step();
  assert.ok(f.paints.at(-1).progress>0&&f.paints.at(-1).progress<1);
  f.settle();assert.equal(f.paints.at(-1).progress,0);assert.equal(f.paints.at(-1).active,false);
  assert.equal(f.turn.active,false);
});

test('a returned leaf settles at rest without changing direction',()=>{
  const f=fixture();f.turn.grab(-1);f.turn.drag(.7,0);f.turn.settle(0);f.settle();
  assert.equal(f.paints.at(-1).active,false);assert.equal(f.turn.active,false);
});

test('grabbing resets progress and adopts the requested direction',()=>{
  const f=fixture();f.turn.grab(1);f.turn.drag(.6,0);
  const grabbed=f.turn.grab(-1);assert.equal(grabbed.progress,0);assert.equal(grabbed.direction,-1);assert.equal(grabbed.active,true);
  f.turn.drag(.25,-2);assert.equal(f.paints.at(-1).progress,.25);assert.equal(f.paints.at(-1).direction,-1);
});

test('stale frames cannot revive a cancelled or replaced animation',()=>{
  const f=fixture();f.turn.grab(1);f.turn.settle(1);const old=[...f.pending.values()][0];
  f.turn.cancel();const count=f.paints.length;old(10000);assert.equal(f.paints.length,count);assert.equal(f.pending.size,0);
});

test('layout invalidation and disposal discard pending work',()=>{
  const f=fixture();f.turn.grab(1);f.turn.settle(0);const old=[...f.pending.values()][0];f.turn.cancel();old(1000);assert.equal(f.pending.size,0);
  f.turn.grab(-1);f.turn.settle(1);const pending=[...f.pending.values()][0];f.turn.dispose();pending(2000);assert.equal(f.pending.size,0);assert.equal(f.turn.active,false);
});

test('reduced motion settles without scheduling or drawing a leaf',()=>{
  const f=fixture(true);f.turn.grab(1);f.turn.settle(1);assert.equal(f.paints.at(-1).active,false);assert.equal(f.pending.size,0);
});

test('a soft leaf stays flat at rest and its bent strips meet without seams',()=>{
  const flat=page.leafSegments(0,100,4,1);assert.deepEqual(flat.map(s=>Math.round(s.x)),[0,25,50,75]);
  assert.ok(flat.every(s=>s.z===0&&s.angle===0&&s.width===25));
  const bent=page.leafSegments(.5,100,4,1);assert.ok(new Set(bent.map(s=>s.angle)).size>1,'a bent leaf is not one rigid rotating panel');
  for(let i=0;i<bent.length-1;i++){
    const a=bent[i],b=bent[i+1],radians=a.angle*Math.PI/180;
    assert.ok(Math.abs(a.x+Math.cos(radians)*a.width-b.x)<1e-8);
    assert.ok(Math.abs(a.z-Math.sin(radians)*a.width-b.z)<1e-8);
  }
  const reversed=page.leafSegments(.5,100,4,-1);assert.equal(Math.sign(reversed[0].angle),-Math.sign(bent[0].angle));
  assert.deepEqual(page.leafSegments(.5,0,4,1),[]);
});

test('the grabbed paper edge follows pixel distance rather than rotating away from the pointer',()=>{
  for(const distance of [0,25,50,100,150,200]){
    const progress=page.leafDragProgress(distance,100),parts=page.leafSegments(progress,100,4,1),last=parts.at(-1);
    const edge=last.x+Math.cos(last.angle*Math.PI/180)*last.width;
    assert.ok(Math.abs(edge-(100-distance))<.1,'the free edge must keep its original grab offset');
  }
});

test('zero progress during a live drag stays active until settled',()=>{
  const f=fixture();f.turn.grab(1);f.turn.drag(.4,0);f.turn.drag(0,0);assert.equal(f.paints.at(-1).active,true);
  f.turn.drag(.5,0);f.turn.settle(1);f.settle();assert.equal(f.paints.at(-1).active,false);
});

test('a giant single paragraph is rejected even when its element count is small',()=>{
  assert.equal(page.withinPaperSnapshotBudget(1,230000),false);
  assert.equal(page.withinPaperSnapshotBudget(3000,500),false);
  assert.equal(page.withinPaperSnapshotBudget(30,5000),true);
});
