import test from 'node:test';
import assert from 'node:assert/strict';
import {releaseTreeFixture} from './release-tree-fixture.mjs';
import {verifyReleaseTree,completeReleaseTreeChanges} from '../scripts/ios/release-tree-comparison.mjs';
import {classifyIOSReleaseChanges} from '../scripts/ios/release-changes.mjs';

const fixture=releaseTreeFixture();test.after(()=>fixture.dispose());
const baseSha='a'.repeat(40),headSha='b'.repeat(40),other='c'.repeat(40);
const web=Array.from({length:301},(_,i)=>({path:`app/copy-${i}.mjs`}));
function setup(before=[],after=web) {
  const base=fixture.tree(before),head=fixture.tree(after),calls=[];
  const comparison={status:'ahead',base_commit:{sha:baseSha,commit:{tree:{sha:base.sha}}},merge_base_commit:{sha:baseSha},files:Array.from({length:300},()=>({}))};
  const input={baseSha,headSha,comparison,readBaseFile:()=>assert.fail('no equivalence baseline read expected'),
    readCommit:async id=>{calls.push(['commit',id]);return {sha:id,tree:{sha:id===baseSha?base.sha:head.sha}};},
    readTree:async id=>{calls.push(['tree',id]);return id===base.sha?base:head;}};
  return {base,head,input,calls};
}

test('full Git-generated trees classify 301 web changes and retain a bounded proof',async()=>{
  const f=setup();const decision=await classifyIOSReleaseChanges(f.input);
  assert.equal(decision.releaseRelevant,false);assert.equal(decision.comparisonProof.changedPaths,301);
  assert.equal(decision.comparisonProof.baseTree,f.base.sha);assert.equal(decision.comparisonProof.headTree,f.head.sha);
  assert.match(decision.comparisonProof.inventorySha256,/^[a-f0-9]{64}$/);assert.equal(f.calls.length,4);
});
test('the compare-only 300 file boundary remains conservative',async()=>{
  const f=setup();delete f.input.readCommit;delete f.input.readTree;
  assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,true);assert.equal(f.calls.length,0);
});
for(const path of ['apps/ios/Leafhour/Last.swift','scripts/ios/archive.sh','.github/workflows/release-ios.yml','scripts/ios/unknown.mjs'])test('a complete inventory checks the final unknown/native path: '+path,async()=>{
  const f=setup([],web.concat({path}));assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,true);
});
for(const [oldPath,newPath] of [['apps/ios/Leafhour/Old.swift','docs/Old.swift'],['docs/Old.swift','apps/ios/Leafhour/Old.swift']])test('moves check both endpoints: '+oldPath+' to '+newPath,async()=>{
  const f=setup([{path:oldPath}],[...web,{path:newPath}]);const changes=await completeReleaseTreeChanges(f.input);
  assert.ok(changes.files.some(r=>r.filename===oldPath&&r.status==='removed'));
  assert.ok(changes.files.some(r=>r.filename===newPath&&r.status==='added'));
  assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,true);
});
for(const update of [{mode:'100755'},{mode:'120000'},{mode:'160000',type:'commit'}])test('same blob identity cannot hide a mode/type change '+update.mode,async()=>{
  const f=setup([{path:'app/a.mjs'}],[...web,{path:'app/a.mjs',...update}]);
  assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,true);
});
test('Git ordering, Unicode names, executable files and empty trees verify against real Git',()=>{
  const tree=fixture.tree([{path:'app/a/a.mjs'},{path:'app/a.mjs'},{path:'app/日本語.mjs'},{path:'app/é.mjs',mode:'100755'}]);
  assert.equal(verifyReleaseTree(tree,tree.sha).size,4);const empty=fixture.tree([]);assert.equal(verifyReleaseTree(empty,empty.sha).size,0);
});
for(const tamper of ['truncated','missing-truncated','wrong-root','dropped-leaf','duplicate','orphan','bad-path','bad-sha','wrong-mode-type','unknown-mode-without-type','missing-directory','forged-subtree'])test('incomplete or malformed tree stops proof: '+tamper,async()=>{
  const f=setup();const tree=f.head;
  if(tamper==='truncated')tree.truncated=true;
  if(tamper==='missing-truncated')delete tree.truncated;
  if(tamper==='wrong-root')tree.sha=other;
  if(tamper==='dropped-leaf')tree.tree.splice(0,1);
  if(tamper==='duplicate')tree.tree.push(tree.tree[0]);
  if(tamper==='orphan')tree.tree[0].path='absent/a';
  if(tamper==='bad-path')tree.tree[0].path='app/../a';
  if(tamper==='bad-sha')tree.tree[0].sha='no';
  if(tamper==='wrong-mode-type')tree.tree[0].type='tree';
  if(tamper==='unknown-mode-without-type'){tree.tree[0].mode='777777';delete tree.tree[0].type;}
  if(tamper==='missing-directory')tree.tree=tree.tree.filter(r=>r.type!=='tree');
  if(tamper==='forged-subtree')tree.tree.find(r=>r.type==='tree').sha=other;
  await assert.rejects(()=>classifyIOSReleaseChanges(f.input),/Cannot verify complete release comparison trees/);
});
for(const tamper of ['wrong-base','wrong-merge-base','diverged','wrong-commit','wrong-base-tree','read-failure'])test('immutable source and ancestry remain required: '+tamper,async()=>{
  const f=setup();
  if(tamper==='wrong-base')f.input.comparison.base_commit.sha=other;
  if(tamper==='wrong-merge-base')f.input.comparison.merge_base_commit.sha=other;
  if(tamper==='diverged')f.input.comparison.status='diverged';
  if(tamper==='wrong-commit')f.input.readCommit=async()=>({sha:other,tree:{sha:f.head.sha}});
  if(tamper==='wrong-base-tree')f.input.comparison.base_commit.commit.tree.sha=other;
  if(tamper==='read-failure')f.input.readTree=async()=>{throw Error('read unavailable');};
  if(['wrong-base','wrong-merge-base','diverged'].includes(tamper)){
    assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,true);assert.equal(f.calls.length,0);
  }else await assert.rejects(()=>classifyIOSReleaseChanges(f.input));
});
test('file/directory replacement retains both changed leaf paths',async()=>{
  for(const [before,after] of [[[{path:'app/name'}],[{path:'app/name/child'}]],[[{path:'app/name/child'}],[{path:'app/name'}]]]){
    const f=setup(before,after);const {files}=await completeReleaseTreeChanges(f.input);assert.deepEqual(files.map(r=>r.filename).sort(),['app/name','app/name/child']);
  }
});
test('identical endpoint tree still verifies both commits and reads that tree once',async()=>{
  const f=setup(web,web);const result=await completeReleaseTreeChanges(f.input);assert.equal(result.files.length,0);
  assert.equal(f.calls.filter(r=>r[0]==='commit').length,2);assert.equal(f.calls.filter(r=>r[0]==='tree').length,1);
});

test('full-tree comparisons retain exact reviewed pair and baseline permission checks',async()=>{
 const path='apps/ios/project.yml',old='6f4f1640cecae45e2ee86f692df8bdeb840ac640',next='026bfb94225bb058ceb725147f3678cd2df3d5a8';
 for(const variant of ['exact','different-baseline','denied','mode-change','removed']){
  const f=setup([{path,sha:old}],web.concat(variant==='removed'?[]:[{path,sha:next,...(variant==='mode-change'?{mode:'100755'}:{})}]));let reads=0;
  f.input.readBaseFile=async p=>{reads++;assert.equal(p,path);if(variant==='denied')throw Error('permission denied');return {path,type:'file',sha:variant==='different-baseline'?other:old};};
  if(variant==='denied')await assert.rejects(()=>classifyIOSReleaseChanges(f.input),/Cannot verify Release-equivalent baseline/);
  else assert.equal((await classifyIOSReleaseChanges(f.input)).releaseRelevant,variant!=='exact');
  assert.equal(reads,['mode-change','removed'].includes(variant)?0:1);
 }
});
test('resource boundaries and invalid encoded paths fail before proof',()=>{
 const f=setup();assert.throws(()=>verifyReleaseTree({...f.head,tree:Array(100001).fill(null)},f.head.sha));
 assert.throws(()=>verifyReleaseTree({...f.head,tree:[{...f.head.tree[0],padding:'x'.repeat(7*1024*1024)}]},f.head.sha));
 for(const path of ['/absolute','app//a','app/./a','app/../a','app/a\\b','app/a\n','app/\u0000a','app/\ud800']){
  assert.throws(()=>verifyReleaseTree({...f.head,tree:[{...f.head.tree[0],path}]},f.head.sha));
 }
});
