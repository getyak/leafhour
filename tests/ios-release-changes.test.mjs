import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {classifyIOSReleaseChanges} from '../scripts/ios/release-changes.mjs';
import {releaseTreeFixture} from './release-tree-fixture.mjs';

const baseSha='a'.repeat(40),headSha='b'.repeat(40),otherSha='c'.repeat(40);
// Independent literals from reviewed baseline/head proofs; future blobs stay relevant.
const pairs=[
  ['apps/ios/project.yml','6f4f1640cecae45e2ee86f692df8bdeb840ac640','026bfb94225bb058ceb725147f3678cd2df3d5a8'],
  ['apps/ios/Leafhour.xcodeproj/project.pbxproj','7020d4306d650f6d8680b77e055c213727295e03','5c0645ea7ce691dd3e98d37a4eaa48da66f66c7b'],
  ['apps/ios/Leafhour/VideoAcceptanceFixture.swift','352f1e568158996348fdef37d69746b2e46a07fd','8299124e331c20d8cce23db6150bcff0b0086839'],
  ['package.json','4fbcbe486d1a14f4b7bede2eabb6c6a6f8f0156f','4c839e5f188de5fb624c706b311beb3d5e206367'],
  ['package-lock.json','9e5bfde9d3a340f698cdb4b4eb72040bc6b48278','565661a8f076611325b63488d2c6c72d6b76dc9f'],
  ['tools/build-reader-web.mjs','119de68cc6e651fa6ca61aee5145c572eb3ff81b','ce03d42d06bf07942cfd4b6829ea1f95bd915a39'],
];
const file=(filename,extra={})=>({filename,status:'modified',sha:otherSha,...extra});
const comparison=files=>({status:'ahead',base_commit:{sha:baseSha},merge_base_commit:{sha:baseSha},files});
const metadata=async path=>({type:'file',path,sha:pairs.find(p=>p[0]===path)?.[1]??otherSha});
const classify=(files,options={})=>classifyIOSReleaseChanges({comparison:comparison(files),baseSha,headSha,readBaseFile:metadata,...options});

test('reviewed Linux hosting inputs do not rebuild the iOS binary or exempt neighboring code',async()=>{
 for(const host of ['apps/hosted/server.mjs','apps/web/Caddyfile','infra/linux/leafhour-hosted.service','infra/linux/leafhour-web.service','infra/linux/leafhour-tunnel.service','infra/linux/README.md']){
  assert.equal((await classify([file(host)])).releaseRelevant,false);
  assert.equal((await classify([file(host),file('apps/ios/Leafhour/ReaderScreen.swift')])).releaseRelevant,true);
 }
 assert.equal((await classify([file('infra/linux/future-build.sh')])).releaseRelevant,true);
 assert.equal((await classify([file('apps/hosted/future-archive.mjs')])).releaseRelevant,true);
});

test('the exact reviewed shared blobs and standalone test/QA changes need no binary',async()=>{
  const files=[];
  for(const [path,,expected] of pairs){
    // These immutable reviewed metadata fixtures do not freeze future source
    // files. Unknown/new product blobs are required to remain release-relevant.
    files.push(file(path,{sha:expected}));
  }
  for(const path of ['apps/ios/LeafhourUITests/ReadingUITests.swift','apps/ios/LeafhourAppTests/ReaderTapTests.swift',
    'apps/ios/LeafhourCore/Tests/LeafhourCoreTests/BookParserTests.swift','apps/ios/verification/GET-328/reader.png',
    'apps/ios/Config/GET328Acceptance.xcconfig','apps/ios/Config/GET328Acceptance-Info.plist',
    'apps/ios/Leafhour.xcodeproj/xcshareddata/xcschemes/LeafhourGET328CurrentAcceptance.xcscheme',
    'tests/ios-prepare-changes.test.mjs','tests/test_ios_signing.py','scripts/ios/prepare.mjs','scripts/ios/release-changes.mjs',
    'scripts/ios/get328_build_only.py','scripts/ios/build_only_budget.py','scripts/ios/verify-get328-app-traits.mjs',
    'docs/verification/2026-11-07-get-328-preparation.md']) files.push(file(path));
  const result=await classify(files);
  assert.equal(result.releaseRelevant,false);
  assert.match(result.reason,/Release|binary/);
});

test('a product input mixed with any number of tests still requires a binary',async t=>{
  for(const path of ['apps/ios/Leafhour/ReaderScreen.swift','apps/ios/LeafhourCore/Sources/LeafhourCore/Models.swift',
    'apps/ios/ListeningShared/ListeningStatus.swift','apps/ios/ListeningWidget/Info.plist',
    'apps/ios/Config/Release.xcconfig','apps/ios/Leafhour/Info.plist',
    'apps/ios/Leafhour/Assets.xcassets/AppIcon.appiconset/Contents.json',
    'apps/ios/Vendor/ZIPFoundation/Sources/ZIPFoundation/Archive.swift','apps/ios/LeafhourCore/Package.swift',
    'apps/ios/release.json','apps/ios/Config/FutureConfiguration.xcconfig',
    'scripts/ios/archive.sh','.github/workflows/release-ios.yml','.github/workflows/refresh-ios-signing.yml']){
    await t.test(path,async()=>assert.equal((await classify([file('apps/ios/LeafhourUITests/Test.swift'),file(path)])).releaseRelevant,true));
  }
});

test('host copy-ledger edits do not require a binary or exempt adjacent build inputs',async()=>{
  assert.equal((await classify([file('scripts/copy-ledger.mjs')])).releaseRelevant,false);
  for(const path of ['scripts/copy-runtime.mjs','scripts/ios/archive.sh','apps/ios/Leafhour/ReaderScreen.swift']) {
    assert.equal((await classify([file('scripts/copy-ledger.mjs'),file(path)])).releaseRelevant,true,path);
  }
  assert.equal((await classify([file('scripts/copy-ledger.mjs',{status:'renamed',previous_filename:'scripts/ios/archive.sh'})])).releaseRelevant,true);
});

test('host copy lint data does not require a binary or exempt its runtime and build neighbors',async()=>{
  for(const path of ['tools/copy-lint-debt.json','tools/copy-lint-allowances.json']) {
    assert.equal((await classify([file(path)])).releaseRelevant,false,path);
    for(const neighbor of ['tools/copy-lint-runtime.json','tools/copy-lint.mjs','tools/copy-tooling/package-lock.json',
      '.github/workflows/release-ios.yml','scripts/ios/archive.sh','apps/ios/Leafhour/ReaderScreen.swift']) {
      assert.equal((await classify([file(path),file(neighbor)])).releaseRelevant,true,neighbor);
      assert.equal((await classify([file(path,{status:'renamed',previous_filename:neighbor})])).releaseRelevant,true,neighbor+' rename');
    }
  }
});

test('the host CI area selector is not an archive input or a directory-wide CI exemption',async()=>{
  assert.equal((await classify([file('tools/ci-resource-plan.mjs')])).releaseRelevant,false);
  for(const path of ['tools/ci-resource-gate.mjs','.github/workflows/ci.yml','.github/workflows/release-ios.yml',
    'package-lock.json','scripts/ios/archive.sh','apps/ios/project.yml']) {
    assert.equal((await classify([file('tools/ci-resource-plan.mjs'),file(path)])).releaseRelevant,true,path);
    assert.equal((await classify([file('tools/ci-resource-plan.mjs',{status:'renamed',previous_filename:path})])).releaseRelevant,true,path+' rename');
  }
});

test('public software export inventory and local home preview do not create a new native archive',async()=>{
 for(const host of ['release-files.json','tools/preview-homepage.mjs','tools/check-public-build.mjs']){
  assert.equal((await classify([file(host)])).releaseRelevant,false,host);
  for(const native of ['apps/ios/Leafhour/ReaderScreen.swift','apps/ios/release.json','scripts/ios/archive.sh','.github/workflows/release-ios.yml','package-lock.json']){
   assert.equal((await classify([file(host),file(native)])).releaseRelevant,true,native);
   assert.equal((await classify([file(host,{status:'renamed',previous_filename:native})])).releaseRelevant,true,native+' rename');
  }
 }
});

test('renames cannot hide a native input behind a test filename or the reverse',async t=>{
  for(const [from,to] of [
    ['apps/ios/Leafhour/ReaderScreen.swift','apps/ios/LeafhourUITests/ReaderScreen.swift'],
    ['apps/ios/LeafhourUITests/ReaderScreen.swift','apps/ios/Leafhour/ReaderScreen.swift'],
    ['apps/ios/project.yml','apps/ios/Config/GET328Acceptance.xcconfig'],
    ['scripts/ios/archive.sh','scripts/ios/prepare.mjs'],
  ])await t.test(from+' -> '+to,async()=>assert.equal((await classify([file(to,{status:'renamed',previous_filename:from})])).releaseRelevant,true));
});

test('each shared-file exemption requires both exact reviewed blobs, status, path and file type',async t=>{
  for(const [path,before,after] of pairs){
    const known=file(path,{sha:after});
    await t.test(path+' unknown head',async()=>assert.equal((await classify([file(path)])).releaseRelevant,true));
    await t.test(path+' unknown baseline',async()=>assert.equal((await classify([known],{readBaseFile:async()=>({type:'file',path,sha:otherSha})})).releaseRelevant,true));
    for(const status of ['added','removed','renamed'])await t.test(path+' '+status,async()=>assert.equal((await classify([file(path,{sha:after,status,previous_filename:status==='renamed'?'docs/renamed':undefined})])).releaseRelevant,true));
    for(const change of [{type:'dir'},{path:'another/path'},{sha:null}])await t.test(path+' wrong '+Object.keys(change)[0],async()=>assert.equal((await classify([known],{readBaseFile:async()=>({type:'file',path,sha:before,...change})})).releaseRelevant,true));
  }
});

test('a real Release-code append to the DEBUG fixture cannot inherit its old exemption',async()=>{
  const path='apps/ios/Leafhour/VideoAcceptanceFixture.swift';
  const bytes=Buffer.concat([await readFile(new URL('../'+path,import.meta.url)),Buffer.from('\nenum ReleaseBehaviorChanged { static let enabled = true }\n')]);
  const sha=createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex');
  assert.equal((await classify([file(path,{sha})])).releaseRelevant,true);
});

test('the retired observer-free blob and lookalike host scripts are not new exemptions',async()=>{
  const path='apps/ios/Leafhour/VideoAcceptanceFixture.swift';
  assert.equal((await classify([file(path,{sha:'d37c67f3ccfff4ab4ea6cc52d978b9f0e081fbd7'})])).releaseRelevant,true);
  assert.equal((await classify([file(path,{sha:pairs[2][2]})],{
    readBaseFile:async()=>({type:'file',path,sha:'d37c67f3ccfff4ab4ea6cc52d978b9f0e081fbd7'}),
  })).releaseRelevant,true);
  assert.equal((await classify([file('scripts/ios/verify-get328-app-traits-future.mjs')])).releaseRelevant,true);
});

test('incomplete or non-receipt comparisons cannot establish Release equivalence',async t=>{
  for(const [name,value] of [
    ['missing comparison',null],['missing files',{}],['300 files',comparison(Array.from({length:300},(_,i)=>file(`docs/${i}.md`)))],
    ['diverged',{...comparison([]),status:'diverged'}],['wrong base',{...comparison([]),base_commit:{sha:otherSha}}],
    ['wrong merge base',{...comparison([]),merge_base_commit:{sha:otherSha}}],
    ['missing merge base',{...comparison([]),merge_base_commit:undefined}],
    ['unknown status',{...comparison([]),status:'future-status'}],
  ])await t.test(name,async()=>assert.equal((await classify([],{comparison:value})).releaseRelevant,true));
});

test('malformed change metadata cannot make an automatic release disappear',async t=>{
  for(const entry of [null,{},file('apps/ios/../LeafhourUITests/Test.swift'),file('/apps/ios/LeafhourUITests/Test.swift'),
    file('apps/ios/LeafhourUITests/Test.swift',{status:'future-status'}),file('apps/ios/LeafhourUITests/Test.swift',{sha:'bad'})]){
    await t.test(JSON.stringify(entry),async()=>assert.equal((await classify([entry])).releaseRelevant,true));
  }
});

test('a failed baseline permission read stops preparation instead of authorizing an unnecessary archive',async()=>{
  await assert.rejects(classify([file(pairs[0][0],{sha:pairs[0][2]})],{readBaseFile:async()=>{throw Object.assign(Error('PRIVATE_PROVIDER_ERROR'),{status:403});}}),/Release|baseline|equivalence/);
});

test('complete Git trees keep the exact server dependency proof conservative on mode and type',async t=>{
  const fixture=releaseTreeFixture();t.after(()=>fixture.dispose());
  const web=Array.from({length:301},(_,i)=>({path:`app/review-copy-${i}.mjs`}));
  for(const [path,before,after] of pairs.filter(([path])=>path==='package.json'||path==='package-lock.json')){
    for(const update of [{},{mode:'100755'},{mode:'120000'},{mode:'160000',type:'commit'}]){
      const base=fixture.tree([{path,sha:before}]),head=fixture.tree([...web,{path,sha:after,...update}]);
      const result=await classifyIOSReleaseChanges({baseSha,headSha,
        comparison:{status:'ahead',base_commit:{sha:baseSha,commit:{tree:{sha:base.sha}}},merge_base_commit:{sha:baseSha},files:Array.from({length:300},()=>({}))},
        readBaseFile:async value=>{assert.equal(value,path);return {path,type:'file',sha:before};},
        readCommit:async sha=>({sha,tree:{sha:sha===baseSha?base.sha:head.sha}}),
        readTree:async sha=>sha===base.sha?base:head,
      });
      assert.equal(result.releaseRelevant,!!update.mode,path+' '+(update.mode||'ordinary file'));
    }
  }
});
