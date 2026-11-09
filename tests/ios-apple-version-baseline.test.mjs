import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {compareAppleVersions,verifyAppleVersionBaseline,recoverAppleVersionBaseline} from '../scripts/ios/apple-version-baseline.mjs';
import {trustedReceipt} from '../scripts/ios/release-policy.mjs';
import {verifyReceiptProvenance} from '../scripts/ios/receipt-provenance.mjs';

const identity={appId:'123',bundleId:'example.verified'},sha='a'.repeat(40),later='d'.repeat(40);
const zip=(name,value)=>execFileSync('python3',['-c','import sys,io,zipfile; b=io.BytesIO(); z=zipfile.ZipFile(b,"w"); z.writestr(sys.argv[1],sys.stdin.buffer.read()); z.close(); sys.stdout.buffer.write(b.getvalue())',name],{input:JSON.stringify(value),maxBuffer:65536});
function fixture({version='0.3.1',buildNumber='123',originalId=100,observationId=101,artifactOffset=0}={}) {
  const original={id:originalId,head_sha:sha,head_branch:'main',head_repository:{full_name:'getyak/leafhour'},path:'.github/workflows/release-ios.yml',event:'workflow_run',status:'completed',conclusion:'failure'};
  const ci={...original,id:originalId-1,path:'.github/workflows/ci.yml',event:'push',conclusion:'success'};
  const observationRun={...original,id:observationId,head_sha:later,event:'workflow_dispatch',conclusion:'success'};
  const plan={repository:'getyak/leafhour',...identity,commitSha:sha,version,buildNumber,runId:String(originalId),ciRunId:String(ci.id)};
  const apple={...identity,version,buildNumber,buildId:'build-'+buildNumber,uploadId:'upload-'+buildNumber,uploadState:'COMPLETE',processingState:'VALID'};
  const originalBytes=zip('release-plan.json',plan),observationBytes=zip('apple-validation.json',apple);
  const artifact=(id,name,run,bytes)=>({id:id+artifactOffset,name,expired:false,size_in_bytes:bytes.length,digest:'sha256:'+createHash('sha256').update(bytes).digest('hex'),workflow_run:{id:run.id,head_branch:'main',head_sha:run.head_sha}});
  const originalArtifact=artifact(500,'ios-release-plan',original,originalBytes),observationArtifact=artifact(501,'ios-processing-observation',observationRun,observationBytes);
  const runs=new Map([original,ci,observationRun].map(r=>[String(r.id),r]));
  const args={originalArtifact,originalBytes,observationArtifact,observationBytes,identity,proof:{getRun:async id=>runs.get(String(id))}};
  return {original,ci,observationRun,plan,apple,args,runs};
}
test('runner-loss recovery yields a version fact with two independently bound artifact edges, never a receipt',async()=>{
  const f=fixture(),baseline=await verifyAppleVersionBaseline(f.args);
  assert.equal(baseline.kind,'verified-apple-version');assert.equal(baseline.version,'0.3.1');
  assert.equal(baseline.original.runId,'100');assert.equal(baseline.original.artifactDigest,f.args.originalArtifact.digest);
  assert.equal(baseline.observation.runId,'101');assert.equal(baseline.observation.artifactDigest,f.args.observationArtifact.digest);
  assert.equal(baseline.ipaSha256,undefined);assert.equal(baseline.commitSha,undefined);
  assert.equal(trustedReceipt({...f.args.observationArtifact,name:'ios-testflight-receipt'},baseline,identity),false);
  assert.equal(await verifyReceiptProvenance({...f.args.observationArtifact,name:'ios-testflight-receipt'},baseline,identity,f.args.proof),false);
  const forgedFull={schemaVersion:2,...f.plan,ipaSha256:'b'.repeat(64),apple:f.apple};
  assert.equal(await verifyReceiptProvenance({...f.args.originalArtifact,name:'ios-testflight-receipt'},forgedFull,identity,f.args.proof),false);
});
test('original and observation ZIP corruption or unexpected entries cannot supply version facts',async()=>{
  for(const side of ['original','observation']) {
    const f=fixture();
    await assert.rejects(verifyAppleVersionBaseline({...f.args,[side+'Bytes']:Buffer.concat([f.args[side+'Bytes'],Buffer.from('tamper')])}),/digest/);
    const bytes=zip('Leafhour.ipa',{}),artifact={...f.args[side+'Artifact'],digest:'sha256:'+createHash('sha256').update(bytes).digest('hex')};
    await assert.rejects(verifyAppleVersionBaseline({...f.args,[side+'Bytes']:bytes,[side+'Artifact']:artifact}));
  }
});
test('foreign, expired, unbounded and mismatched artifact containers fail closed',async()=>{
  for(const side of ['original','observation'])for(const patch of [{expired:true},{size_in_bytes:65537},{name:'ios-testflight-receipt'},{workflow_run:{id:999,head_sha:sha,head_branch:'main'}},{workflow_run:{id:side==='original'?100:101,head_sha:sha,head_branch:'feature'}}]) {
    const f=fixture();await assert.rejects(verifyAppleVersionBaseline({...f.args,[side+'Artifact']:{...f.args[side+'Artifact'],...patch}}));
  }
});
test('a pending/successful original, failed reconciliation, foreign source or failed source CI is rejected',async()=>{
  for(const [id,patch] of [[100,{status:'in_progress'}],[100,{conclusion:'success'}],[100,{path:'.github/workflows/other.yml'}],[100,{head_repository:{full_name:'foreign/repo'}}],[99,{conclusion:'failure'}],[99,{head_sha:later}],[101,{conclusion:'failure'}],[101,{event:'workflow_run'}],[101,{head_branch:'feature'}],[101,{head_repository:{full_name:'foreign/repo'}}]]) {
    const f=fixture();Object.assign(f.runs.get(String(id)),patch);await assert.rejects(verifyAppleVersionBaseline(f.args));
  }
});
test('identity, tuple, invalid Apple states and absent exact build IDs never establish a baseline',async()=>{
  for(const patch of [{appId:'456'},{bundleId:'foreign.app'},{version:'0.3.2'},{buildNumber:'124'},{uploadState:'PROCESSING'},{processingState:'INVALID'},{buildId:null},{uploadId:''},{version:'03.1.0'},{buildNumber:'0123'}]) {
    const f=fixture(),bytes=zip('apple-validation.json',{...f.apple,...patch});
    await assert.rejects(verifyAppleVersionBaseline({...f.args,observationBytes:bytes,observationArtifact:{...f.args.observationArtifact,digest:'sha256:'+createHash('sha256').update(bytes).digest('hex')}}));
  }
});
function recovery(fixtures,afterVersion='0.3.0') {
  const runs=new Map(),artifacts=new Map(),archives=new Map();
  for(const f of fixtures) {
    for(const [id,run]of f.runs)runs.set(id,run);
    artifacts.set(f.original.id,[f.args.originalArtifact]);artifacts.set(f.observationRun.id,[f.args.observationArtifact]);
    archives.set(f.args.originalArtifact.id,f.args.originalBytes);archives.set(f.args.observationArtifact.id,f.args.observationBytes);
  }
  return {successfulRuns:fixtures.map(f=>f.observationRun),getOriginalRuns:async()=>fixtures.map(f=>f.original),getArtifacts:async id=>artifacts.get(id)||[],getArchive:async a=>archives.get(a.id),identity,proof:{getRun:async id=>runs.get(String(id))},afterVersion};
}
test('semantic order wins over a late reconciliation of an older version',async()=>{
  const newer=fixture(),lateOld=fixture({version:'0.3.0',buildNumber:'122',originalId:200,observationId:999,artifactOffset:100});
  const args=recovery([lateOld,newer]);
  assert.equal((await recoverAppleVersionBaseline(args)).version,'0.3.1');
  assert.equal(await recoverAppleVersionBaseline({...args,afterVersion:'0.3.2'}),undefined);
  assert.equal(compareAppleVersions('0.10.0','0.9.99'),1);
});
test('missing and ambiguous original plans cannot be associated with a legacy observation',async()=>{
  const f=fixture(),args=recovery([f]);
  await assert.rejects(recoverAppleVersionBaseline({...args,getOriginalRuns:async()=>[]}),/unambiguous/);
  const other=fixture({originalId:200,observationId:201,artifactOffset:100});
  await assert.rejects(recoverAppleVersionBaseline(recovery([f,other])),/unambiguous/);
  await assert.rejects(recoverAppleVersionBaseline({...args,getArtifacts:async id=>id===101?[f.args.observationArtifact,f.args.observationArtifact]:[f.args.originalArtifact]}),/Ambiguous/);
});
test('reconciliations with conflicting Apple IDs for the same original tuple are rejected',async()=>{
  const f=fixture(),args=recovery([f]),run={...f.observationRun,id:102};
  const bytes=zip('apple-validation.json',{...f.apple,buildId:'conflicting-build'});
  const artifact={...f.args.observationArtifact,id:502,digest:'sha256:'+createHash('sha256').update(bytes).digest('hex'),workflow_run:{id:102,head_branch:'main',head_sha:later}};
  await assert.rejects(recoverAppleVersionBaseline({...args,successfulRuns:[f.observationRun,run],
    getArtifacts:async id=>id===102?[artifact]:args.getArtifacts(id),
    getArchive:async a=>a.id===502?bytes:args.getArchive(a),
    proof:{getRun:async id=>String(id)==='102'?run:args.proof.getRun(id)}}),/Conflicting/);
});
